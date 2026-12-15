// relay-phone runs only during an owner-started, in-memory notification session.
package main

import (
	"bufio"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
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
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Hour)
	defer cancel()
	lines := bufio.NewScanner(os.Stdin)
	var listener net.Listener
	var err error
	if len(os.Args) == 2 && os.Args[1] == "--server" {
		var cfg struct{ Address, Secret string }
		if !lines.Scan() || json.Unmarshal(lines.Bytes(), &cfg) != nil {
			return
		}
		listener, err = tunnel.New(ctx, cfg.Address, cfg.Secret)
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
		ip := localAddress()
		if ip == nil {
			_ = out.Encode(event{Kind: "no_network"})
			return
		}
		listener, err = net.ListenTCP("tcp4", &net.TCPAddr{IP: ip})
		if err != nil {
			_ = out.Encode(event{Kind: "failed"})
			return
		}
	}
	if serve(ctx, listener, out, lines) != nil {
		_ = out.Encode(event{Kind: "failed"})
	}
}

// Each authenticated phone channel gets a fresh ID and its own queue.
// A command racing with disconnect cannot cross to the next connection.
func (r *receiver) readCommands(lines *bufio.Scanner, cancel context.CancelFunc) {
	defer cancel()
	for lines.Scan() {
		if strings.HasPrefix(lines.Text(), "{") {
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
	invite, key [32]byte
	expires     time.Time
	output      *json.Encoder
	ctx         context.Context
	receipts    chan string
	testLock    sync.Mutex
	testNumber  uint64
}

func serve(parent context.Context, listener net.Listener, output *json.Encoder, lines *bufio.Scanner) error {
	defer listener.Close()
	ctx, cancel := context.WithCancel(parent)
	var workers sync.WaitGroup
	defer workers.Wait()
	defer cancel()
	private, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	now := time.Now()
	template := &x509.Certificate{Subject: pkix.Name{CommonName: "Relay"}, SerialNumber: big.NewInt(1), NotBefore: now.Add(-time.Hour), NotAfter: now.Add(9 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &private.PublicKey, private)
	if err != nil {
		return err
	}
	config := &tls.Config{MinVersion: tls.VersionTLS13, SessionTicketsDisabled: true,
		Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: private}}}
	r := &receiver{ctx: ctx, receipts: make(chan string, 8), output: output, expires: now.Add(5 * time.Minute)}
	rand.Read(r.invite[:])
	rand.Read(r.key[:])
	qr := fmt.Sprintf("relay1|%s|%x|%x", listener.Addr(), sha256.Sum256(der), r.invite)
	if remote, ok := listener.(*tunnel.Listener); ok {
		qr = fmt.Sprintf("relay2|%s|%x|%x", remote.Invite(), sha256.Sum256(der), r.invite)
	}
	if err = output.Encode(event{Kind: "invite", QR: qr}); err != nil {
		return err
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
	if _, err := io.ReadFull(c, header[:]); err != nil {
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
			_ = r.output.Encode(event{Kind: "paired"})
		}
		return
	}
	r.Lock()
	valid := r.paired && subtle.ConstantTimeCompare(r.key[:], header[1:]) == 1
	r.Unlock()
	if !valid {
		return
	}
	var e event
	switch header[0] {
	case 'T':
		r.test(c)
		return
	case 'C':
		if conn, ok := c.(net.Conn); ok {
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
		e.Thread = hex.EncodeToString(ids[:32])
		e.ID = hex.EncodeToString(ids[32:])
		if binary.Read(c, binary.BigEndian, &e.Timestamp) != nil || e.Timestamp <= 0 || e.Timestamp > time.Now().Add(24*time.Hour).UnixMilli() {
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
