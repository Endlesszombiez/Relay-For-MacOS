package tunnel

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"errors"
	"io"
	"log/slog"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

// The broker has no dial path or message queue. Log only per-process socket
// numbers and fixed status values. Never log addresses, room IDs or wire data.
type Broker struct {
	slots   chan struct{}
	next    atomic.Uint64
	secret  Key
	mu      sync.Mutex
	waiting map[Key]chan phone
}

type phone struct {
	net.Conn
	id uint64
}

func NewBroker(key Key) *Broker {
	return &Broker{secret: key, waiting: make(map[Key]chan phone), slots: make(chan struct{}, 128)}
}

func Serve(ctx context.Context, l net.Listener, key Key) error {
	return NewBroker(key).ServeTCP(ctx, l)
}

func (b *Broker) ServeTCP(ctx context.Context, l net.Listener) error {
	stop := context.AfterFunc(ctx, func() { l.Close() })
	defer stop()
	for {
		c, err := l.Accept()
		if err != nil {
			return err
		}
		select {
		case b.slots <- struct{}{}:
			go func() {
				defer func() { <-b.slots }()
				b.process(ctx, c, "tcp")
			}()
		default:
			slog.Warn("rejected", "reason", "capacity")
			c.Close()
		}
	}
}

func (b *Broker) process(ctx context.Context, c net.Conn, transport string) {
	id := b.next.Add(1)
	if !b.handle(ctx, c, id, slog.Default().With("id", id, "transport", transport)) {
		c.Close()
	}
}

func reason(err error) string {
	var network net.Error
	switch {
	case errors.As(err, &network) && network.Timeout():
		return "timeout"
	case errors.Is(err, io.EOF), errors.Is(err, io.ErrUnexpectedEOF), errors.Is(err, net.ErrClosed):
		return "closed"
	default:
		return "io_error"
	}
}

func (b *Broker) handle(ctx context.Context, c net.Conn, id uint64, log *slog.Logger) bool {
	// A container health check reads the challenge on loopback and closes.
	// Log external sockets immediately, even if the client never sends a byte.
	addr, _ := c.RemoteAddr().(*net.TCPAddr)
	_, ws := c.(*originStream)
	local := !ws && addr != nil && addr.IP.IsLoopback()
	if !local {
		log.Info("connected")
	}
	c.SetDeadline(time.Now().Add(6 * time.Second))
	var nonce, room, proof Key
	rand.Read(nonce[:])
	if _, err := c.Write(nonce[:]); err != nil {
		log.Warn("handshake_failed", "stage", "challenge", "reason", reason(err))
		return false
	}
	var role [1]byte
	_, err := io.ReadFull(c, role[:])
	if local {
		if errors.Is(err, io.EOF) {
			return false
		}
		log.Info("connected")
	}
	if err != nil {
		log.Warn("handshake_failed", "stage", "role", "reason", reason(err))
		return false
	}
	switch role[0] {
	case 'P':
		log = log.With("role", "phone")
	case 'M':
		log = log.With("role", "mac")
	default:
		log.Warn("handshake_failed", "reason", "unexpected_protocol")
		return false
	}
	for _, part := range [][]byte{room[:], proof[:]} {
		if _, err := io.ReadFull(c, part); err != nil {
			log.Warn("handshake_failed", "stage", "proof", "reason", reason(err))
			return false
		}
	}
	secret := b.secret
	if role[0] == 'P' {
		secret = mac(secret, 'K', room[:])
	}
	expected := mac(secret, role[0], room[:], nonce[:])
	if !hmac.Equal(proof[:], expected[:]) {
		log.Warn("auth_failed", "reason", "invalid_proof")
		return false
	}
	log.Info("authenticated")
	if role[0] == 'P' {
		// Allow a short race with the Mac replenishing its waiting socket.
		timer := time.NewTimer(3 * time.Second)
		defer timer.Stop()
		for {
			b.mu.Lock()
			waiter := b.waiting[room]
			b.mu.Unlock()
			select {
			case waiter <- phone{c, id}:
				return true // ownership passes to the Mac worker
			case <-ctx.Done():
				return false
			case <-timer.C:
				log.Warn("match_failed", "reason", "no_waiting_mac")
				return false
			case <-time.After(40 * time.Millisecond):
			}
		}
	}
	waiter := make(chan phone)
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
		log.Warn("handshake_failed", "stage", "ack", "reason", reason(err))
		return false
	}
	log.Info("waiting_for_phone")
	var dropped <-chan struct{}
	if stream, ok := c.(*originStream); ok {
		dropped = stream.done
	}
	select {
	case <-dropped:
		return false
	case <-ctx.Done():
		return false
	case <-time.After(45 * time.Second):
		c.SetWriteDeadline(time.Now().Add(time.Second))
		if _, err := c.Write([]byte{0}); err != nil {
			log.Warn("refresh_failed", "reason", reason(err))
		}
	case peer := <-waiter:
		remove()
		defer peer.Close()
		log = log.With("phone_id", peer.id)
		c.SetDeadline(time.Now().Add(6 * time.Second))
		if _, err := c.Write([]byte{1}); err != nil {
			log.Warn("match_failed", "stage", "mac_ready", "reason", reason(err))
			return false
		}
		if _, err := peer.Write([]byte{1}); err != nil {
			log.Warn("match_failed", "stage", "phone_ready", "reason", reason(err))
			return false
		}
		log.Info("tunnel_open")
		done := make(chan error, 2)
		go func() { done <- pump(c, peer) }()
		go func() { done <- pump(peer, c) }()
		select {
		case err := <-done:
			if errors.Is(err, io.EOF) {
				log.Info("tunnel_closed")
			} else {
				log.Warn("tunnel_closed", "reason", reason(err))
			}
		case <-ctx.Done():
		}
	}
	return false
}

func pump(dst, src net.Conn) error {
	var buf [16384]byte
	for {
		src.SetReadDeadline(time.Now().Add(75 * time.Second))
		n, err := src.Read(buf[:])
		if n > 0 {
			dst.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if _, e := dst.Write(buf[:n]); e != nil {
				return e
			}
		}
		if err != nil {
			return err
		}
	}
}
