package main

import (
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
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	defer cancel()
	reader, writer := io.Pipe()
	defer reader.Close()
	receipts := make(chan string, 1)
	done := make(chan error, 1)
	go func() { done <- serve(ctx, listener, json.NewEncoder(writer), receipts); writer.Close() }()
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
	receipts <- first.ID
	a, b, c, long := next("preview"), next("preview"), next("preview"), next("preview")
	if a.ID != b.ID || a.ID == c.ID || a.Thread != c.Thread || a.Text != "Hello 🌎" || a.Sender != "You" ||
		len(long.Text) != 4093 || strings.Contains(long.Text, "�") {
		t.Fatal("preview identity, limit or Unicode mismatch")
	}
	second := next("test")
	if first.ID == "" || first.ID == second.ID {
		t.Fatal("expected a fresh test ID")
	}
	receipts <- second.ID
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
