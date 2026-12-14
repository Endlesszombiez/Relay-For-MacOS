package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	"relay.local/bridge/internal/tunnel"
)

func TestExpiredOrUnauthenticated(t *testing.T) {
	var output bytes.Buffer
	r := receiver{output: json.NewEncoder(&output), expires: time.Now().Add(-time.Minute)}
	for _, op := range []byte{'P', 'T', 'M'} {
		b := bytes.NewBuffer(append([]byte{op}, make([]byte, 32)...))
		r.handle(b)
		if b.Len() != 0 || output.Len() != 0 || r.paired {
			t.Fatal("invalid request succeeded")
		}
	}
	r.paired = true
	r.key[0] = 9
	for _, input := range [][]byte{append([]byte{'T'}, make([]byte, 32)...), append([]byte{'M'}, r.key[:]...), append([]byte{'X'}, r.key[:]...)} {
		b := bytes.NewBuffer(input)
		r.handle(b)
		if b.Len() != 0 || output.Len() != 0 {
			t.Fatal("invalid event emitted")
		}
	}
}

func TestJavaCompanion(t *testing.T) {
	classes := os.Getenv("RELAY_JAVA_TEST")
	if classes == "" {
		t.Skip("use scripts/android test for the cross-language test")
	}
	for _, mode := range []string{"local", "broker", "docker"} {
		if mode == "docker" && os.Getenv("RELAY_DOCKER_TEST") == "" {
			continue
		}
		t.Run(mode, func(t *testing.T) { checkTransport(t, classes, mode) })
	}
}

func checkTransport(t *testing.T, classes, mode string) {
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	defer cancel()
	var listener net.Listener
	var err error
	if mode == "local" {
		listener, err = net.Listen("tcp4", "127.0.0.1:0")
	} else {
		address := os.Getenv("RELAY_DOCKER_TEST")
		secret := os.Getenv("RELAY_TEST_SECRET")
		if mode == "broker" {
			server, e := net.Listen("tcp4", "127.0.0.1:0")
			if e != nil {
				t.Fatal(e)
			}
			address = server.Addr().String()
			secret = strings.Repeat("ab", 32)
			key, _ := tunnel.ParseKey(secret)
			go tunnel.Serve(ctx, server, key)
		}
		if bad, e := tunnel.New(ctx, address, strings.Repeat("00", 32)); e == nil {
			bad.Close()
			t.Fatal("bad key accepted")
		}
		listener, err = tunnel.New(ctx, address, secret)
	}
	if err != nil {
		t.Fatal(err)
	}
	input, control := io.Pipe()
	defer control.Close()
	defer input.Close()
	jobs := json.NewEncoder(control)
	reader, writer := io.Pipe()
	defer reader.Close()
	done := make(chan error, 1)
	go func() { done <- serve(ctx, listener, json.NewEncoder(writer), bufio.NewScanner(input)); writer.Close() }()
	decoder := json.NewDecoder(reader)
	next := func(kind string) event {
		t.Helper()
		var e event
		if err := decoder.Decode(&e); err != nil || e.Kind != kind {
			t.Fatalf("missing %s", kind)
		}
		return e
	}
	invitation := next("invite")
	cmd := exec.CommandContext(ctx, "java", "-cp", classes, "local.relay.companion.TransportCheck")
	cmd.Stdin = strings.NewReader(invitation.QR + "\n")
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	next("paired")
	first := next("test")
	io.WriteString(control, first.ID+"\n")
	a, b, c, long := next("preview"), next("preview"), next("preview"), next("preview")
	if !uuid.MatchString(a.Token) || a.ID != b.ID || a.ID == c.ID || a.Thread != c.Thread || a.Text != "Hello 🌎" || a.Sender != "You" ||
		len(long.Text) != 4093 || strings.Contains(long.Text, "�") {
		t.Fatal("preview identity, limit or Unicode mismatch")
	}
	second := next("test")
	if first.ID == "" || first.ID == second.ID {
		t.Fatal("expected a fresh test ID")
	}
	io.WriteString(control, second.ID+"\n")
	online := next("online")
	push := func(route, target, want string, delta time.Duration) {
		t.Helper()
		q := request{ID: "22222222-2222-2222-2222-222222222222", Route: route, Target: target, Text: "Hello 🌎", Expires: time.Now().Add(delta).UnixMilli()}
		q.Channel = online.ID
		if err := jobs.Encode(q); err != nil {
			t.Fatal(err)
		}
		if got := next("result"); got.ID != q.ID || got.Text != want {
			t.Fatalf("%s: unexpected result %s", route, got.Text)
		}
	}
	if online.SMS {
		t.Fatal("unexpected SMS")
	}
	push("sms", "+12025550123", "rejected", time.Second)
	push("draft", "+12025550123", "rejected", -time.Second)
	push("draft", "1;2", "rejected", time.Second)
	push("draft", "+12025550123", "accepted", 10*time.Second)
	// One-shot JVM handler closes here. Verify the next socket can take over.
	next("offline")
	previous := online.ID
	online = next("online")
	if err := jobs.Encode(request{Channel: previous, ID: "stale"}); err != nil {
		t.Fatal(err)
	}
	if stale := next("result"); stale.Text != "offline" || stale.ID != "stale" {
		t.Fatal("stale command crossed reconnect")
	}
	if !online.SMS {
		t.Fatal("missing SMS")
	}
	push("sms", "+12025550123", "accepted", 10*time.Second)
	push("reply", a.Token, "expired", 10*time.Second)
	next("offline")
	if err := cmd.Wait(); err != nil {
		t.Fatal(err)
	}
	cancel()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func TestRequiresMatchingMacReceipt(t *testing.T) {
	for _, confirm := range []bool{false, true} {
		receipts := make(chan string, 2)
		receipts <- "old"
		if confirm {
			receipts <- "1"
		}
		close(receipts)
		var output bytes.Buffer
		r := receiver{ctx: t.Context(), receipts: receipts, output: json.NewEncoder(&output), paired: true}
		b := bytes.NewBuffer(append([]byte{'T'}, r.key[:]...))
		r.handle(b)
		if output.String() != "{\"kind\":\"test\",\"id\":\"1\"}\n" {
			t.Fatal("missing test event")
		}
		if confirm && !bytes.Equal(b.Bytes(), []byte{1}) || !confirm && b.Len() != 0 {
			t.Fatal("receipt mismatch")
		}
	}
}
