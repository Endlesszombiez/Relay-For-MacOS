package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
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
	for _, op := range []byte{'P', 'T', 'M', 'C', 'R'} {
		b := bytes.NewBuffer(append([]byte{op}, make([]byte, 32)...))
		r.handle(b)
		if b.Len() != 0 || output.Len() != 0 || r.paired {
			t.Fatal("invalid request succeeded")
		}
	}
	r.paired = true
	r.key[0] = 9
	for _, input := range [][]byte{append([]byte{'C'}, make([]byte, 32)...), append([]byte{'T'}, make([]byte, 32)...), append([]byte{'M'}, r.key[:]...), append([]byte{'X'}, r.key[:]...)} {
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
	for _, mode := range []string{"local", "broker", "wss", "remembered", "docker"} {
		if mode == "docker" && os.Getenv("RELAY_DOCKER_TEST") == "" {
			continue
		}
		t.Run(mode, func(t *testing.T) { checkTransport(t, classes, mode) })
	}
}

func checkTransport(t *testing.T, classes, mode string) {
	remember := mode == "remembered"
	if remember {
		mode = "wss"
	}
	ctx, cancel := context.WithTimeout(t.Context(), 90*time.Second)
	defer cancel()
	var listener net.Listener
	var stageCertificate string
	var err error
	if mode == "local" {
		listener, err = net.Listen("tcp4", "127.0.0.1:0")
	} else {
		address := os.Getenv("RELAY_DOCKER_TEST")
		secret := os.Getenv("RELAY_TEST_SECRET")
		if mode == "wss" {
			// Stand in for the private HTTP origin and HTTPS edge. Only this
			// test trusts the ephemeral loopback certificate on either client.
			originURL := os.Getenv("RELAY_TEST_ORIGIN")
			if originURL == "" {
				secret = strings.Repeat("ab", 32)
				key, _ := tunnel.ParseKey(secret)
				origin := httptest.NewServer(tunnel.NewBroker(key).WebSocketHandler(ctx))
				defer origin.Close()
				originURL = origin.URL
			}
			target, e := url.Parse(originURL)
			if e != nil || target.Scheme != "http" || target.Hostname() != "127.0.0.1" || target.Port() == "" {
				t.Fatal("expected a loopback staging origin")
			}
			edge := httptest.NewTLSServer(httputil.NewSingleHostReverseProxy(target))
			defer edge.Close()
			address = "wss://" + edge.Listener.Addr().String() + "/relay"
			stageCertificate = base64.StdEncoding.EncodeToString(edge.Certificate().Raw)
			if bad, e := tunnel.New(ctx, address, secret); e == nil {
				bad.Close()
				t.Fatal("untrusted edge accepted")
			}
			old := http.DefaultTransport
			http.DefaultTransport = edge.Client().Transport
			defer func() { http.DefaultTransport = old }()
		}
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
	var settings *pairing
	if remember {
		remote := listener.(*tunnel.Listener)
		settings = &pairing{Address: strings.Split(remote.Invite(), "|")[0], Secret: strings.Repeat("ab", 32), Room: remote.Room()}
		if os.Getenv("RELAY_TEST_ORIGIN") != "" {
			settings.Secret = os.Getenv("RELAY_TEST_SECRET")
		}
	}
	start := func(l net.Listener, w *io.PipeWriter, in *io.PipeReader, p *pairing) {
		go func() { done <- servePair(ctx, l, json.NewEncoder(w), bufio.NewScanner(in), p); w.Close() }()
	}
	start(listener, writer, input, settings)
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
	send, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	defer send.Close()
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	io.WriteString(send, invitation.QR+"\n"+stageCertificate+"\n")
	paired := next("paired")
	if remember {
		control.Close()
		if err := <-done; err != nil {
			t.Fatal(err)
		}
		record, err := decodePairing([]byte(paired.Pairing))
		if err != nil || record.Room != settings.Room || record.Seed != settings.Seed {
			t.Fatal("pairing record lost")
		}
		nextListener, err := tunnel.Resume(ctx, record.Address, record.Secret, record.Room)
		if err != nil {
			t.Fatal(err)
		}
		input, control = io.Pipe()
		defer input.Close()
		defer control.Close()
		jobs = json.NewEncoder(control)
		reader, writer = io.Pipe()
		defer reader.Close()
		decoder = json.NewDecoder(reader)
		start(nextListener, writer, input, record)
		next("resumed")
		io.WriteString(send, "restart\n")
	} else if paired.Pairing != "" {
		t.Fatal("saved temporary key")
	}
	first := next("test")
	io.WriteString(control, first.ID+"\n")
	denied := next("filter")
	if denied.Text != "" || denied.Sender != "" || denied.Title != "" || denied.Token != "" || denied.Contact != fmt.Sprintf("%x", sha256.Sum256([]byte("+12025550123"))) || denied.Alias != fmt.Sprintf("%x", sha256.Sum256([]byte("hidden"))) {
		t.Fatal("filter exposed content or wrong identifier")
	}
	io.WriteString(control, "filter:"+denied.ID+":deny\n")
	preview := func() event {
		filter := next("filter")
		io.WriteString(control, "filter:"+denied.ID+":deny\nfilter:"+filter.ID+":allow\n")
		return next("preview")
	}
	a, b, c, long := preview(), preview(), preview(), preview()
	if !uuid.MatchString(a.Token) || a.ID != b.ID || a.ID == c.ID || a.Thread != c.Thread || a.Text != "Hello 🌎" || a.Sender != "You" ||
		len(long.Text) != 4093 || strings.Contains(long.Text, "�") {
		t.Fatal("preview identity, limit or Unicode mismatch")
	}
	if remember && !bytes.Equal(a.Photo, []byte{8, 9, 10}) {
		t.Fatal("missing contact image")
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
	if mode == "wss" {
		push("draft", "+12025550123", "unknown", 10*time.Second)
		next("offline")
		oldID := online.ID
		online = next("online")
		if online.ID == oldID {
			t.Fatal("reused failed channel")
		}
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
	if mode == "wss" && os.Getenv("RELAY_TEST_KEEPALIVE") == "1" {
		// Exercise two application heartbeats plus the WebSocket ping/pong
		// deadline before submitting the next synthetic command.
		time.Sleep(30 * time.Second)
	}
	if !online.SMS {
		t.Fatal("missing SMS")
	}
	push("sms", "+12025550123", "accepted", 10*time.Second)
	if remember {
		push("reply", a.Token, "accepted", 10*time.Second)
	} else {
		push("reply", a.Token, "expired", 10*time.Second)
	}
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
