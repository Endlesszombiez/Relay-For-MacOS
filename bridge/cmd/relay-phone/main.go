// relay-phone runs for one pairing, with credentials passed only through anonymous pipes.
package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"relay.local/bridge/internal/tunnel"
)

type event struct {
	Contact   string `json:"contact,omitempty"`
	Alias     string `json:"alias,omitempty"`
	Pairing   string `json:"pairing,omitempty"`
	Photo     []byte `json:"photo,omitempty"`
	SMS       bool   `json:"sms,omitempty"`
	Token     string `json:"token,omitempty"`
	Kind      string `json:"kind"`
	QR        string `json:"qr,omitempty"`
	ID        string `json:"id,omitempty"`
	Thread    string `json:"thread,omitempty"`
	Title     string `json:"title,omitempty"`
	Sender    string `json:"sender,omitempty"`
	Text      string `json:"text,omitempty"`
	Timestamp int64  `json:"timestamp,omitempty"`
}

func localAddress() net.IP {
	interfaces, _ := net.Interfaces()
	for _, iface := range interfaces {
		if !strings.HasPrefix(iface.Name, "en") || iface.Flags&net.FlagUp == 0 {
			continue
		}
		addresses, _ := iface.Addrs()
		for _, a := range addresses {
			ip, _, err := net.ParseCIDR(a.String())
			if err == nil && ip.To4() != nil && ip.IsPrivate() {
				return ip.To4()
			}
		}
	}
	return nil
}

func main() {
	out := json.NewEncoder(os.Stdout)
	mode := ""
	if len(os.Args) > 1 {
		mode = os.Args[1]
	}
	var p *pairing
	ctx, cancel := context.WithCancel(context.Background())
	if mode == "--remember" || mode == "--remember-server" || mode == "--resume" {
		p = &pairing{}
	} else {
		timer := time.AfterFunc(8*time.Hour, cancel)
		defer timer.Stop()
	}
	defer cancel()
	lines := bufio.NewScanner(os.Stdin)
	var listener net.Listener
	var err error
	if mode == "--resume" {
		if !lines.Scan() {
			return
		}
		p, err = decodePairing(lines.Bytes())
		if err != nil {
			return
		}
	}
	if mode == "--server" || mode == "--remember-server" || (p != nil && p.Address != "") {
		var cfg struct{ Address, Secret string }
		if mode == "--resume" {
			cfg.Address, cfg.Secret = p.Address, p.Secret
		} else if !lines.Scan() || json.Unmarshal(lines.Bytes(), &cfg) != nil {
			return
		}
		if mode == "--resume" {
			listener, err = tunnel.Resume(ctx, cfg.Address, cfg.Secret, p.Room)
		} else {
			listener, err = tunnel.New(ctx, cfg.Address, cfg.Secret)
			if err == nil && p != nil {
				p.Address, p.Secret, p.Room = cfg.Address, cfg.Secret, listener.(*tunnel.Listener).Room()
			}
		}
		if err != nil {
			kind := "server_unreachable"
			var dns *net.DNSError
			var certificate *tls.CertificateVerificationError
			switch {
			case errors.As(err, &dns):
				kind = "server_dns"
			case errors.As(err, &certificate):
				kind = "server_certificate"
			case errors.Is(err, tunnel.ErrUpgrade):
				kind = "server_upgrade"
			case errors.Is(err, tunnel.ErrGreeting):
				kind = "server_greeting"
			case errors.Is(err, tunnel.ErrAuthentication):
				kind = "server_auth"
			}
			_ = out.Encode(event{Kind: kind})
			return
		}
	} else {
		var address *net.TCPAddr
		if mode == "--resume" {
			address, _ = net.ResolveTCPAddr("tcp4", p.Local)
		} else {
			ip := localAddress()
			if ip == nil {
				_ = out.Encode(event{Kind: "no_network"})
				return
			}
			address = &net.TCPAddr{IP: ip}
		}
		listener, err = net.ListenTCP("tcp4", address)
		if err == nil && p != nil {
			p.Local = listener.Addr().String()
		}
		if err != nil {
			_ = out.Encode(event{Kind: "failed"})
			return
		}
	}
	if servePair(ctx, listener, out, lines, p) != nil {
		_ = out.Encode(event{Kind: "failed"})
	}
}

// Each authenticated phone channel gets a fresh ID and its own queue.
// A command racing with disconnect cannot cross to the next connection.
func (r *receiver) readCommands(lines *bufio.Scanner, cancel context.CancelFunc) {
	defer cancel()
	for lines.Scan() {
		if strings.HasPrefix(lines.Text(), "filter:") {
			select {
			case r.decisions <- lines.Text():
			case <-r.ctx.Done():
				return
			}
		} else if strings.HasPrefix(lines.Text(), "{") {
			var q request
			if json.Unmarshal(lines.Bytes(), &q) != nil {
				return
			}
			r.Lock()
			jobs := r.jobs
			id := r.channel
			r.Unlock()
			if jobs != nil && q.Channel == id {
				select {
				case jobs <- q:
					continue
				case <-r.ctx.Done():
					return
				case <-time.After(2 * time.Second):
				}
			}
			r.emit(event{Kind: "result", ID: q.ID, Text: "offline"})
		} else {
			select {
			case r.receipts <- lines.Text():
			case <-r.ctx.Done():
				return
			}
		}
	}
}

type receiver struct {
	controlLock sync.Mutex
	jobs        chan request
	channel     string
	sync.Mutex
	paired      bool
	saved       *pairing
	invite, key [32]byte
	expires     time.Time
	output      *json.Encoder
	ctx         context.Context
	receipts    chan string
	decisions   chan string
	filterLock  sync.Mutex
	filterID    uint64
	testLock    sync.Mutex
	testNumber  uint64
}

func servePair(parent context.Context, listener net.Listener, output *json.Encoder, lines *bufio.Scanner, p *pairing) error {
	defer listener.Close()
	ctx, cancel := context.WithCancel(parent)
	var workers sync.WaitGroup
	defer workers.Wait()
	defer cancel()
	config, pin, err := certificates(p)
	if err != nil {
		return err
	}
	r := &receiver{ctx: ctx, receipts: make(chan string, 8), decisions: make(chan string, 8), output: output, expires: time.Now().Add(5 * time.Minute), saved: p}
	if p != nil && p.Seed != [32]byte{} {
		r.key = p.Seed
		r.paired = true
		if err = output.Encode(event{Kind: "resumed"}); err != nil {
			return err
		}
	} else {
		rand.Read(r.invite[:])
		rand.Read(r.key[:])
		version := 1
		endpoint := listener.Addr().String()
		if remote, ok := listener.(*tunnel.Listener); ok {
			version = 2
			endpoint = remote.Invite()
		}
		if p != nil {
			version += 2
		}
		qr := fmt.Sprintf("relay%d|%s|%x|%x", version, endpoint, pin, r.invite)
		if err = output.Encode(event{Kind: "invite", QR: qr}); err != nil {
			return err
		}
	}
	go r.readCommands(lines, cancel)
	timer := time.AfterFunc(time.Until(r.expires), func() {
		r.Lock()
		defer r.Unlock()
		if !r.paired {
			cancel()
		}
	})
	defer timer.Stop()
	context.AfterFunc(ctx, func() { listener.Close() })
	slots := make(chan struct{}, 8)
	for {
		c, err := listener.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		select {
		case slots <- struct{}{}:
			workers.Add(1)
			go func() {
				defer workers.Done()
				defer func() { <-slots }()
				defer c.Close()
				stop := context.AfterFunc(ctx, func() { c.Close() })
				defer stop()
				_ = c.SetDeadline(time.Now().Add(6 * time.Second))
				conn := tls.Server(c, config)
				defer conn.Close()
				r.handle(conn)
			}()
		default:
			c.Close()
		}
	}
}

// A connection carries one operation or a bidirectional control stream. Only a valid invitation can receive the
// session credential. No remote client can choose the event type sent to Swift.
func (r *receiver) handle(c io.ReadWriter) {
	var header [33]byte
	if _, err := io.ReadFull(c, header[:1]); err != nil {
		return
	}
	if header[0] == 'P' || r.saved == nil {
		if _, err := io.ReadFull(c, header[1:]); err != nil {
			return
		}
	} else if !r.authenticate(c, header[0]) {
		return
	}
	if header[0] == 'P' {
		r.Lock()
		defer r.Unlock()
		if r.paired || time.Now().After(r.expires) || subtle.ConstantTimeCompare(r.invite[:], header[1:]) != 1 {
			return
		}
		r.paired = true
		clear(r.invite[:])
		if _, err := c.Write(r.key[:]); err == nil {
			e := event{Kind: "paired"}
			if r.saved != nil {
				r.saved.Seed = r.key
				data, err := json.Marshal(r.saved)
				if err != nil {
					return
				}
				e.Pairing = base64.StdEncoding.EncodeToString(data)
			}
			_ = r.output.Encode(e)
		}
		return
	}
	r.Lock()
	valid := r.paired && (r.saved != nil || subtle.ConstantTimeCompare(r.key[:], header[1:]) == 1)
	r.Unlock()
	if !valid {
		return
	}
	var e event
	if header[0] == 'B' {
		if !r.allowPreview(c, &e) {
			return
		}
		if _, err := io.ReadFull(c, header[:1]); err != nil || (header[0] != 'M' && header[0] != 'R') {
			return
		}
	}
	switch header[0] {
	case 'T':
		r.test(c)
		return
	case 'C':
		if conn, ok := c.(net.Conn); ok {
			if r.saved != nil {
				timer := time.AfterFunc(8*time.Hour, func() { conn.Close() })
				defer timer.Stop()
			}
			r.control(conn)
		}
		return
	case 'R', 'M':
		if header[0] == 'R' {
			var token [36]byte
			if _, err := io.ReadFull(c, token[:]); err != nil || !uuid.Match(token[:]) {
				return
			}
			e.Token = string(token[:])
		}
		e.Kind = "preview"
		var ids [64]byte
		if _, err := io.ReadFull(c, ids[:]); err != nil {
			return
		}
		thread, stamp := e.Thread, e.Timestamp
		e.Thread = hex.EncodeToString(ids[:32])
		e.ID = hex.EncodeToString(ids[32:])
		if binary.Read(c, binary.BigEndian, &e.Timestamp) != nil || e.Timestamp <= 0 || e.Timestamp > time.Now().Add(24*time.Hour).UnixMilli() {
			return
		}
		if thread != "" && (thread != e.Thread || stamp != e.Timestamp) {
			return
		}
		for _, field := range []struct {
			dest  *string
			limit int
		}{{&e.Title, 512}, {&e.Sender, 512}, {&e.Text, 4096}} {
			var size uint16
			if binary.Read(c, binary.BigEndian, &size) != nil || int(size) > field.limit {
				return
			}
			buf := make([]byte, size)
			if _, err := io.ReadFull(c, buf); err != nil || !utf8.Valid(buf) {
				return
			}
			*field.dest = string(buf)
		}
		if r.saved != nil {
			var n uint16
			if binary.Read(c, binary.BigEndian, &n) != nil || n > 12288 {
				return
			}
			e.Photo = make([]byte, n)
			if _, err := io.ReadFull(c, e.Photo); err != nil {
				return
			}
		}
		if strings.TrimSpace(e.Text) == "" || strings.TrimSpace(e.Title) == "" {
			return
		}
	default:
		return
	}
	r.Lock()
	defer r.Unlock()
	if r.output.Encode(e) == nil {
		_, _ = c.Write([]byte{1})
	}
}

// Wait for the Swift inbox to accept this test. A timeout or a late receipt
// must not confirm a different test. Preview deliveries use a separate lock.
func (r *receiver) test(c io.Writer) {
	if !r.testLock.TryLock() {
		return
	}
	defer r.testLock.Unlock()
	r.testNumber++
	id := strconv.FormatUint(r.testNumber, 10)
	r.Lock()
	err := r.output.Encode(event{Kind: "test", ID: id})
	r.Unlock()
	if err != nil {
		return
	}
	timer := time.NewTimer(3 * time.Second)
	defer timer.Stop()
	for {
		select {
		case receipt, ok := <-r.receipts:
			if !ok {
				return
			}
			if receipt == id {
				_, _ = c.Write([]byte{1})
				return
			}
		case <-timer.C:
			return
		case <-r.ctx.Done():
			return
		}
	}
}

// Preview submissions are serialized on Android. Match the Swift decision to
// this request, independently of connection test receipts and outbound jobs.
func (r *receiver) allowPreview(c io.ReadWriter, e *event) bool {
	if !r.filterLock.TryLock() {
		return false
	}
	defer r.filterLock.Unlock()
	var ids [96]byte
	if _, err := io.ReadFull(c, ids[:]); err != nil {
		return false
	}
	if binary.Read(c, binary.BigEndian, &e.Timestamp) != nil || e.Timestamp <= 0 {
		return false
	}
	e.Kind = "filter"
	e.Thread = hex.EncodeToString(ids[:32])
	e.Alias = hex.EncodeToString(ids[32:64])
	if [32]byte(ids[64:]) != [32]byte{} {
		e.Contact = hex.EncodeToString(ids[64:])
	}
	r.filterID++
	e.ID = strconv.FormatUint(r.filterID, 10)
	r.emit(*e)
	timeout := time.NewTimer(3 * time.Second)
	defer timeout.Stop()
	for {
		select {
		case decision := <-r.decisions:
			switch decision {
			case "filter:" + e.ID + ":allow":
				_, err := c.Write([]byte{1})
				return err == nil
			case "filter:" + e.ID + ":deny":
				_, _ = c.Write([]byte{0})
				return false
			}
		case <-timeout.C:
			return false
		case <-r.ctx.Done():
			return false
		}
	}
}
