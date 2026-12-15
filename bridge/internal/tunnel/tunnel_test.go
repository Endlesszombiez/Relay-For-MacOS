package tunnel

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io"
	"log/slog"
	"net"
	"strings"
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
	} else if !errors.Is(err, ErrAuthentication) {
		t.Fatal("expected authentication error")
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

// Exercise the real handshake and inspect logs only after the socket closes.
func TestConnectionDiagnostics(t *testing.T) {
	for _, tc := range []struct {
		name    string
		request []byte
		want    []string
	}{
		{"health", nil, nil},
		{"other protocol", []byte("G"), []string{"msg=connected", "msg=handshake_failed", "reason=unexpected_protocol"}},
		{"partial", []byte("Mprivate"), []string{"msg=connected", "msg=handshake_failed", "role=mac", "stage=proof", "reason=closed"}},
		{"bad key", append([]byte{'M'}, bytes.Repeat([]byte{'x'}, 64)...), []string{"msg=connected", "msg=auth_failed", "role=mac", "reason=invalid_proof"}},
		{"bad phone", append([]byte{'P'}, bytes.Repeat([]byte{'x'}, 64)...), []string{"msg=connected", "msg=auth_failed", "role=phone"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			listener, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			c, err := net.DialTimeout("tcp", listener.Addr().String(), time.Second)
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			server, err := listener.Accept()
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			var output bytes.Buffer
			b := broker{}
			rand.Read(b.secret[:])
			logger := slog.New(slog.NewTextHandler(&output, nil)).With("id", 7)
			done := make(chan bool, 1)
			go func() { done <- b.handle(t.Context(), server, 7, logger) }()
			c.SetDeadline(time.Now().Add(time.Second))
			var nonce Key
			if _, err = io.ReadFull(c, nonce[:]); err != nil {
				t.Fatal(err)
			}
			if len(tc.request) > 0 {
				if _, err = c.Write(tc.request); err != nil {
					t.Fatal(err)
				}
			}
			c.Close()
			if <-done {
				t.Fatal("unexpected match")
			}
			got := output.String()
			if tc.want == nil && got != "" {
				t.Fatal("health check logged as user activity")
			}
			for _, field := range tc.want {
				if !strings.Contains(got, field) || !strings.Contains(got, "id=7") {
					t.Errorf("missing %s in log", field)
				}
			}
			for _, private := range []string{"127.0.0.1", "private", "xxxxxxxx", strings.Repeat("78", 32), hex.EncodeToString(nonce[:]), hex.EncodeToString(b.secret[:])} {
				if strings.Contains(got, private) {
					t.Fatal("private data in connection log")
				}
			}
		})
	}
}

func TestMissingGreeting(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		if c, err := listener.Accept(); err == nil {
			c.Close()
		}
	}()
	_, err = New(t.Context(), listener.Addr().String(), strings.Repeat("ab", 32))
	if !errors.Is(err, ErrGreeting) {
		t.Fatal("missing challenge reported as authentication failure")
	}
}
