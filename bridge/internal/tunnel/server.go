package tunnel

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"io"
	"net"
	"sync"
	"time"
)

// The broker has no dial path and no message queue. One waiting Mac per
// room, a bounded number of sockets, and no logging of connection data.
type broker struct {
	secret  Key
	mu      sync.Mutex
	waiting map[Key]chan net.Conn
}

func Serve(ctx context.Context, l net.Listener, key Key) error {
	b := &broker{secret: key, waiting: make(map[Key]chan net.Conn)}
	stop := context.AfterFunc(ctx, func() { l.Close() })
	defer stop()
	slots := make(chan struct{}, 128)
	for {
		c, err := l.Accept()
		if err != nil {
			return err
		}
		select {
		case slots <- struct{}{}:
			go func() {
				defer func() { <-slots }()
				if !b.handle(ctx, c) {
					c.Close()
				}
			}()
		default:
			c.Close()
		}
	}
}

func (b *broker) handle(ctx context.Context, c net.Conn) bool {
	c.SetDeadline(time.Now().Add(6 * time.Second))
	var nonce, room, proof Key
	rand.Read(nonce[:])
	if _, err := c.Write(nonce[:]); err != nil {
		return false
	}
	var role [1]byte
	for _, part := range [][]byte{role[:], room[:], proof[:]} {
		if _, err := io.ReadFull(c, part); err != nil {
			return false
		}
	}
	secret := b.secret
	switch role[0] {
	case 'P':
		secret = mac(secret, 'K', room[:])
	case 'M':
	default:
		return false
	}
	expected := mac(secret, role[0], room[:], nonce[:])
	if !hmac.Equal(proof[:], expected[:]) {
		return false
	}
	if role[0] == 'P' {
		// Allow a short race with the Mac replenishing its waiting socket.
		timer := time.NewTimer(3 * time.Second)
		defer timer.Stop()
		for {
			b.mu.Lock()
			waiter := b.waiting[room]
			b.mu.Unlock()
			select {
			case waiter <- c:
				return true // ownership passes to the Mac worker
			case <-ctx.Done():
				return false
			case <-timer.C:
				return false
			case <-time.After(40 * time.Millisecond):
			}
		}
	}
	waiter := make(chan net.Conn)
	b.mu.Lock()
	b.waiting[room] = waiter
	b.mu.Unlock()
	remove := func() {
		b.mu.Lock()
		if b.waiting[room] == waiter {
			delete(b.waiting, room)
		}
		b.mu.Unlock()
	}
	defer remove()
	ack := mac(secret, 'A', room[:], nonce[:])
	if _, err := c.Write(ack[:]); err != nil {
		return false
	}
	select {
	case <-ctx.Done():
		return false
	case <-time.After(45 * time.Second):
		c.SetWriteDeadline(time.Now().Add(time.Second))
		c.Write([]byte{0})
	case peer := <-waiter:
		remove()
		defer peer.Close()
		c.SetDeadline(time.Now().Add(6 * time.Second))
		if _, err := c.Write([]byte{1}); err != nil {
			return false
		}
		if _, err := peer.Write([]byte{1}); err != nil {
			return false
		}
		done := make(chan struct{}, 2)
		pump := func(dst, src net.Conn) {
			var buf [16384]byte
			for {
				src.SetReadDeadline(time.Now().Add(75 * time.Second))
				n, err := src.Read(buf[:])
				if n > 0 {
					dst.SetWriteDeadline(time.Now().Add(10 * time.Second))
					if _, e := dst.Write(buf[:n]); e != nil {
						break
					}
				}
				if err != nil {
					break
				}
			}
			done <- struct{}{}
		}
		go pump(c, peer)
		go pump(peer, c)
		select {
		case <-done:
		case <-ctx.Done():
		}
	}
	return false
}
