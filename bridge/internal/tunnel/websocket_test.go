package tunnel

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// Private HTTP origin. The Java integration test adds a verified WSS edge.
func stage(t *testing.T) (context.Context, string, Key) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 12*time.Second)
	if address := os.Getenv("RELAY_WS_STAGE"); address != "" {
		t.Cleanup(cancel)
		if address != "ws://127.0.0.1:8180/relay" {
			t.Fatal("CI staging must use loopback")
		}
		key, err := ParseKey(os.Getenv("RELAY_KEY"))
		if err != nil {
			t.Fatal(err)
		}
		return ctx, address, key
	}
	var key Key
	rand.Read(key[:])
	origin := httptest.NewServer(NewBroker(key).WebSocketHandler(ctx))
	t.Cleanup(func() { cancel(); origin.Close() })
	return ctx, "ws" + strings.TrimPrefix(origin.URL, "http") + "/relay", key
}

func upgrade(t *testing.T, ctx context.Context, url string) (*websocket.Conn, Key) {
	t.Helper()
	c, resp, err := websocket.Dial(ctx, url, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.CloseNow() })
	if resp.StatusCode != http.StatusSwitchingProtocols {
		t.Fatal("expected HTTP 101")
	}
	kind, data, err := c.Read(ctx)
	if err != nil || kind != websocket.MessageBinary || len(data) != 32 {
		t.Fatalf("expected binary 32-byte greeting, got %d bytes, %v", len(data), err)
	}
	return c, Key(data)
}

func response(key Key, role byte, room, challenge Key) []byte {
	proof := mac(key, role, room[:], challenge[:])
	return append(append([]byte{role}, room[:]...), proof[:]...)
}

func TestUpgradeAndBinaryStream(t *testing.T) {
	ctx, url, key := stage(t)
	var room Key
	rand.Read(room[:])
	macWS, nonce := upgrade(t, ctx, url)
	// Split one auth request across messages, and also across continuation frames.
	auth := response(key, 'M', room, nonce)
	if err := macWS.Write(ctx, websocket.MessageBinary, auth[:3]); err != nil {
		t.Fatal(err)
	}
	writer, err := macWS.Writer(ctx, websocket.MessageBinary)
	if err != nil {
		t.Fatal(err)
	}
	for _, part := range [][]byte{auth[3:11], auth[11:]} {
		if _, err := writer.Write(part); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	client := binaryStream(ctx, macWS)
	var ack Key
	expected := mac(key, 'A', room[:], nonce[:])
	if _, err = io.ReadFull(client, ack[:]); err != nil || !hmac.Equal(ack[:], expected[:]) {
		t.Fatal("Mac did not authenticate")
	}

	// A wrong proof cannot claim the room or inject a payload for the Mac.
	bad, other := upgrade(t, ctx, url)
	if other == nonce {
		t.Fatal("challenge repeated")
	}
	fake := response(mac(key, 'K', room[:]), 'P', room, nonce) // stale challenge
	if err = bad.Write(ctx, websocket.MessageBinary, append(fake, []byte("forged")...)); err != nil {
		t.Fatal(err)
	}
	if _, _, err = bad.Read(ctx); err == nil || ctx.Err() != nil {
		t.Fatalf("invalid phone was not rejected: %v", err)
	}

	phoneWS, pnonce := upgrade(t, ctx, url)
	// Coalesce a complete phone proof and two synthetic records into one
	// message. They must stay in the stream until the proof has been checked.
	access := mac(key, 'K', room[:])
	header := response(access, 'P', room, pnonce)
	if err = phoneWS.Write(ctx, websocket.MessageBinary, append(header, []byte("firstsecond")...)); err != nil {
		t.Fatal(err)
	}
	handset := binaryStream(ctx, phoneWS)
	for _, side := range []net.Conn{handset, client} {
		var ready [1]byte
		if _, err = io.ReadFull(side, ready[:]); err != nil || ready[0] != 1 {
			t.Fatal("match failed")
		}
	}
	for _, want := range []string{"first", "second"} {
		got := make([]byte, len(want))
		if _, err = io.ReadFull(client, got); err != nil || string(got) != want {
			t.Fatal("invalid or injected record")
		}
	}
	for _, part := range []string{"re", "ply"} {
		if _, err = client.Write([]byte(part)); err != nil {
			t.Fatal(err)
		}
	}
	var got [5]byte
	if _, err = io.ReadFull(handset, got[:]); err != nil || string(got[:]) != "reply" {
		t.Fatal("split reply lost")
	}
}

func TestWebSocketRejectsInvalidTraffic(t *testing.T) {
	ctx, url, _ := stage(t)
	for _, path := range []string{"/wrong", "/relay?target=elsewhere", "/relay/"} {
		_, res, err := websocket.Dial(ctx, strings.TrimSuffix(url, "/relay")+path, nil)
		if err == nil || res == nil || res.StatusCode != 404 {
			t.Fatal("unexpected endpoint accepted")
		}
	}
	for _, tc := range []struct {
		kind websocket.MessageType
		data []byte
	}{
		{websocket.MessageText, []byte("not binary")},
		{websocket.MessageBinary, append([]byte{'M'}, make([]byte, 64)...)},
	} {
		c, _ := upgrade(t, ctx, url)
		if err := c.Write(ctx, tc.kind, tc.data); err != nil {
			t.Fatal(err)
		}
		if _, _, err := c.Read(ctx); err == nil || ctx.Err() != nil {
			t.Fatalf("invalid request was not closed: %v", err)
		}
	}
}

func TestWebSocketDropAndBackoff(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	var key Key
	rand.Read(key[:])
	b := NewBroker(key)
	handler := b.WebSocketHandler(ctx)
	sockets := make(chan net.Conn, 4)
	edge := httptest.NewUnstartedServer(handler)
	edge.Config.ConnState = func(c net.Conn, s http.ConnState) {
		if s == http.StateHijacked {
			sockets <- c
		}
	}
	edge.StartTLS()
	defer edge.Close()
	url := "wss://" + edge.Listener.Addr().String() + "/relay"
	old := http.DefaultTransport
	http.DefaultTransport = edge.Client().Transport
	defer func() { http.DefaultTransport = old }()
	listener, err := New(ctx, url, hex.EncodeToString(key[:]))
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	original := <-sockets
	accepted := make(chan net.Conn, 1)
	go func() { c, _ := listener.Accept(); accepted <- c }()
	start := time.Now()
	original.Close() // abrupt disconnect, no WebSocket close frame
	select {
	case <-sockets:
		if time.Since(start) < 900*time.Millisecond {
			t.Fatal("hot reconnect loop")
		}
	case <-ctx.Done():
		t.Fatal("Mac did not reconnect")
	}
	handset, nonce := upgrade(t, ctx, url)
	proof := response(mac(key, 'K', listener.room[:]), 'P', listener.room, nonce)
	if err = handset.Write(ctx, websocket.MessageBinary, proof); err != nil {
		t.Fatal(err)
	}
	c := <-accepted
	if c == nil {
		t.Fatal("replacement failed")
	}
	defer c.Close()
	if _, err = c.Write([]byte("new connection")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 15)
	if _, err = io.ReadFull(binaryStream(ctx, handset), buf); err != nil || string(buf) != "\x01new connection" {
		t.Fatal("unexpected data after recovery")
	}
}

func TestWebSocketURLPolicy(t *testing.T) {
	if !validEndpoint("wss://messages.thecolony.cloud/relay") {
		t.Fatal("default WSS endpoint invalid")
	}
	for _, addr := range []string{"ws://host/relay", "wss://user@host/relay", "wss://host:65536/relay", "wss://host/relay?url=dest", "https://host/relay"} {
		if validEndpoint(addr) {
			t.Fatalf("accepted %q", addr)
		}
	}
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://127.0.0.1/relay", http.StatusFound)
	}))
	defer server.Close()
	old := http.DefaultTransport
	http.DefaultTransport = server.Client().Transport
	defer func() { http.DefaultTransport = old }()
	if _, err := dialWebSocket(ctx, "wss://"+server.Listener.Addr().String()+"/relay"); !errors.Is(err, ErrUpgrade) {
		t.Fatal("redirect not rejected")
	}
}

func TestBinaryStreamLimit(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	result := make(chan error, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			result <- err
			return
		}
		defer ws.CloseNow()
		_, err = io.Copy(io.Discard, binaryStream(ctx, ws))
		result <- err
	}))
	defer server.Close()
	c, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(server.URL, "http"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	if err = c.Write(ctx, websocket.MessageBinary, make([]byte, maxMessage+1)); err != nil {
		t.Fatal(err)
	}
	if _, _, err = c.Read(ctx); websocket.CloseStatus(err) != websocket.StatusMessageTooBig {
		t.Fatalf("missing size limit: %v", err)
	}
	if err := <-result; !errors.Is(err, websocket.ErrMessageTooBig) {
		t.Fatalf("wrong read error: %v", err)
	}
}
