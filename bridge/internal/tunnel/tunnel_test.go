package tunnel

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"io"
	"net"
	"testing"
	"time"
)

func TestScopedAccessAndReconnect(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	server, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	var root Key
	rand.Read(root[:])
	go Serve(ctx, server, root)
	address := server.Addr().String()
	l, err := New(ctx, address, hex.EncodeToString(root[:]))
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	access := mac(root, 'K', l.room[:])
	if rogue, err := New(ctx, address, hex.EncodeToString(access[:])); err == nil {
		rogue.Close()
		t.Fatal("phone key authorized Mac")
	}
	accepted := make(chan net.Conn)
	go func() {
		defer close(accepted)
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			select {
			case accepted <- c:
			case <-ctx.Done():
				c.Close()
				return
			}
		}
	}()
	dial := func(room Key, replay *Key) (net.Conn, Key) {
		t.Helper()
		c, err := net.DialTimeout("tcp", address, time.Second)
		if err != nil {
			t.Fatal(err)
		}
		c.SetDeadline(time.Now().Add(3 * time.Second))
		var nonce Key
		if _, err := io.ReadFull(c, nonce[:]); err != nil {
			t.Fatal(err)
		}
		proof := mac(access, 'P', room[:], nonce[:])
		if replay != nil {
			proof = *replay
		}
		if _, err := c.Write(append(append([]byte{'P'}, room[:]...), proof[:]...)); err != nil {
			t.Fatal(err)
		}
		return c, proof
	}
	reject := func(c net.Conn) {
		t.Helper()
		defer c.Close()
		var b [1]byte
		if _, err := io.ReadFull(c, b[:]); err != io.EOF {
			t.Fatalf("expected rejection, got %v", err)
		}
	}
	other, _ := dial(Key{}, nil)
	reject(other)
	for range 2 {
		c, proof := dial(l.room, nil)
		var ready [1]byte
		if _, err := io.ReadFull(c, ready[:]); err != nil || ready[0] != 1 {
			t.Fatal("missing connection acknowledgement")
		}
		peer := <-accepted
		if peer == nil {
			t.Fatal("listener stopped")
		}
		peer.SetDeadline(time.Now().Add(time.Second))
		if _, err := peer.Write([]byte("synthetic")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 9)
		if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "synthetic" {
			t.Fatal("stream mismatch")
		}
		c.Close()
		peer.Close()
		replay, _ := dial(l.room, &proof)
		reject(replay)
	}
}
