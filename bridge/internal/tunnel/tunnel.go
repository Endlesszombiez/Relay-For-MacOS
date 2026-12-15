// Package tunnel pairs two outbound TCP connections. Only the endpoints
// terminate the inner, QR-pinned TLS session.
package tunnel

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"regexp"
	"sync"
	"time"
)

type Key [32]byte

func ParseKey(s string) (Key, error) {
	b, err := hex.DecodeString(s)
	if err != nil || len(b) != 32 {
		return Key{}, errors.New("expected a 32-byte hex key")
	}
	return Key(b), nil
}

func mac(key Key, label byte, data ...[]byte) Key {
	h := hmac.New(sha256.New, key[:])
	h.Write([]byte{label})
	for _, part := range data {
		h.Write(part)
	}
	return Key(h.Sum(nil))
}

// A QR grants access only to the phone side of a single random room.
type Listener struct {
	ctx          context.Context
	cancel       context.CancelFunc
	address      string
	master, room Key
	first        net.Conn
	mu           sync.Mutex
}

func New(ctx context.Context, address, secret string) (*Listener, error) {
	key, err := ParseKey(secret)
	if err != nil || !regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9.-]{0,150}:[1-9][0-9]{0,4}$`).MatchString(address) {
		return nil, errors.New("invalid server settings")
	}
	ctx, cancel := context.WithCancel(ctx)
	l := &Listener{ctx: ctx, cancel: cancel, address: address, master: key}
	rand.Read(l.room[:])
	l.first, err = l.register()
	if err != nil {
		cancel()
		return nil, err
	}
	return l, nil
}

func (l *Listener) Invite() string {
	return fmt.Sprintf("%s|%x|%x", l.address, l.room, mac(l.master, 'K', l.room[:]))
}
func (l *Listener) Addr() net.Addr { return &net.TCPAddr{} }
func (l *Listener) Close() error {
	l.cancel()
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.first != nil {
		l.first.Close()
		l.first = nil
	}
	return nil
}

// Separate reachability from authentication. A TCP proxy can accept the
// connection without ever forwarding the server's opening challenge.
var (
	ErrGreeting       = errors.New("missing relay challenge")
	ErrAuthentication = errors.New("relay authentication not confirmed")
)

func (l *Listener) register() (net.Conn, error) {
	c, err := (&net.Dialer{Timeout: 5 * time.Second}).DialContext(l.ctx, "tcp", l.address)
	if err != nil {
		return nil, err
	}
	c.SetDeadline(time.Now().Add(6 * time.Second))
	var nonce, ack Key
	if _, err = io.ReadFull(c, nonce[:]); err != nil {
		c.Close()
		return nil, ErrGreeting
	}
	proof := mac(l.master, 'M', l.room[:], nonce[:])
	if _, err = c.Write(append(append([]byte{'M'}, l.room[:]...), proof[:]...)); err == nil {
		_, err = io.ReadFull(c, ack[:])
	}
	expected := mac(l.master, 'A', l.room[:], nonce[:])
	if err != nil || !hmac.Equal(ack[:], expected[:]) {
		c.Close()
		return nil, ErrAuthentication
	}
	return c, nil
}

func (l *Listener) Accept() (net.Conn, error) {
	l.mu.Lock()
	c := l.first
	l.first = nil
	l.mu.Unlock()
	for l.ctx.Err() == nil {
		if c == nil {
			c, _ = l.register()
		}
		if c != nil {
			stop := context.AfterFunc(l.ctx, func() { c.Close() })
			c.SetReadDeadline(time.Now().Add(55 * time.Second))
			var b [1]byte
			_, err := io.ReadFull(c, b[:])
			if !stop() {
				return nil, net.ErrClosed
			}
			if err == nil && b[0] == 1 {
				c.SetDeadline(time.Time{})
				return c, nil
			}
			c.Close()
			c = nil
			if err == nil && b[0] == 0 {
				continue
			}
		}
		select {
		case <-time.After(time.Second):
		case <-l.ctx.Done():
		}
	}
	if c != nil {
		c.Close()
	}
	return nil, net.ErrClosed
}
