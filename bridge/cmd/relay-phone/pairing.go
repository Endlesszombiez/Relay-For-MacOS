package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"math/big"
	"net"
	"sync"
	"time"

	"relay.local/bridge/internal/tunnel"
)

// The Mac stores this record in Keychain. Never persist a QR, message or
// notification action. Local pairings resume only at the original LAN address.
type pairing struct {
	Local, Address, Secret string
	Room                   tunnel.Key
	Private                []byte
	Seed                   [32]byte
}

func decodePairing(line []byte) (*pairing, error) {
	data, err := base64.StdEncoding.DecodeString(string(line))
	var p pairing
	if err != nil || json.Unmarshal(data, &p) != nil || p.Seed == [32]byte{} {
		return nil, errors.New("invalid pairing")
	}
	if _, err = x509.ParseECPrivateKey(p.Private); err != nil {
		return nil, err
	}
	if p.Local != "" {
		a, err := net.ResolveTCPAddr("tcp4", p.Local)
		if err != nil || !a.IP.IsPrivate() || a.Port == 0 || p.Address != "" {
			return nil, errors.New("invalid local address")
		}
	} else if p.Room == (tunnel.Key{}) || p.Address == "" {
		return nil, errors.New("missing room")
	}
	return &p, nil
}

// Renew the short-lived leaf without changing the public key pinned by QR.
func certificates(p *pairing) (*tls.Config, [32]byte, error) {
	var private *ecdsa.PrivateKey
	var err error
	if p != nil && p.Private != nil {
		private, err = x509.ParseECPrivateKey(p.Private)
	} else {
		private, err = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err == nil && p != nil {
			p.Private, err = x509.MarshalECPrivateKey(private)
		}
	}
	if err != nil {
		return nil, [32]byte{}, err
	}
	var mu sync.Mutex
	var current *tls.Certificate
	var refresh time.Time
	get := func(_ *tls.ClientHelloInfo) (*tls.Certificate, error) {
		mu.Lock()
		defer mu.Unlock()
		now := time.Now()
		if current != nil && (p == nil || now.Before(refresh)) {
			return current, nil
		}
		serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
		if err != nil {
			return nil, err
		}
		template := &x509.Certificate{Subject: pkix.Name{CommonName: "Relay"}, SerialNumber: serial,
			NotBefore: now.Add(-time.Hour), NotAfter: now.Add(9 * time.Hour),
			KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
		der, err := x509.CreateCertificate(rand.Reader, template, template, &private.PublicKey, private)
		if err != nil {
			return nil, err
		}
		refresh = now.Add(8 * time.Hour)
		current = &tls.Certificate{Certificate: [][]byte{der}, PrivateKey: private}
		return current, nil
	}
	cert, err := get(nil)
	if err != nil {
		return nil, [32]byte{}, err
	}
	pinned := cert.Certificate[0]
	if p != nil {
		pinned, err = x509.MarshalPKIXPublicKey(&private.PublicKey)
	}
	return &tls.Config{MinVersion: tls.VersionTLS13, SessionTicketsDisabled: true, GetCertificate: get}, sha256.Sum256(pinned), err
}

// Bind each operation to a fresh nonce inside the pinned TLS stream. The
// pairing secret is distributed only once, on consumption of the invitation.
func (r *receiver) authenticate(c io.ReadWriter, op byte) bool {
	r.Lock()
	paired, key := r.paired, r.key
	r.Unlock()
	if !paired {
		return false
	}
	var nonce, proof [32]byte
	rand.Read(nonce[:])
	if _, err := c.Write(nonce[:]); err != nil {
		return false
	}
	if _, err := io.ReadFull(c, proof[:]); err != nil {
		return false
	}
	m := hmac.New(sha256.New, key[:])
	m.Write([]byte{op})
	m.Write(nonce[:])
	return hmac.Equal(proof[:], m.Sum(nil))
}
