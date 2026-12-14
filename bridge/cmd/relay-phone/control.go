package main

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"io"
	"net"
	"regexp"
	"strings"
	"time"
)

type request struct {
	Channel string `json:"channel"`
	ID      string `json:"id"`
	Route   string `json:"route"`
	Target  string `json:"target"`
	Text    string `json:"text"`
	Expires int64  `json:"expires"`
}

var number = regexp.MustCompile(`^\+?[0-9]{7,15}$`)
var uuid = regexp.MustCompile(`^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$`)

func (q request) valid(sms bool) bool {
	remaining := time.Until(time.UnixMilli(q.Expires))
	if remaining <= 0 || remaining > 30*time.Second || !uuid.MatchString(q.ID) || len(q.Text) > 4096 || strings.TrimSpace(q.Text) == "" {
		return false
	}
	switch q.Route {
	case "reply":
		return uuid.MatchString(q.Target)
	case "draft":
		return number.MatchString(q.Target)
	case "sms":
		return sms && number.MatchString(q.Target)
	}
	return false
}

func (r *receiver) emit(e event) {
	r.Lock()
	defer r.Unlock()
	_ = r.output.Encode(e)
}

// One outstanding command, one result, no replay across a broken stream.
func (r *receiver) control(c net.Conn) {
	if !r.controlLock.TryLock() {
		return
	}
	defer r.controlLock.Unlock()
	var flag [1]byte
	if _, err := io.ReadFull(c, flag[:]); err != nil || flag[0] > 1 {
		return
	}
	sms := flag[0] == 1
	// Detect a closed phone socket while idle as well as during a send.
	c.SetDeadline(time.Time{})
	responses := make(chan byte)
	finished := make(chan struct{})
	defer close(finished)
	go func() {
		defer close(responses)
		var b [1]byte
		for {
			if _, err := io.ReadFull(c, b[:]); err != nil {
				return
			}
			select {
			case responses <- b[0]:
			case <-finished:
				return
			}
		}
	}()
	jobs := make(chan request)
	var nonce [16]byte
	rand.Read(nonce[:])
	r.Lock()
	r.channel = hex.EncodeToString(nonce[:])
	r.jobs = jobs
	_ = r.output.Encode(event{Kind: "online", ID: r.channel, SMS: sms})
	r.Unlock()
	defer func() {
		r.Lock()
		r.jobs = nil
		_ = r.output.Encode(event{Kind: "offline"})
		r.Unlock()
	}()
	for {
		select {
		case <-responses:
			return
		case <-r.ctx.Done():
			return
		case <-time.After(12 * time.Second):
			c.SetDeadline(time.Now().Add(8 * time.Second))
			if _, err := c.Write([]byte{0}); err != nil {
				return
			}
			if b, ok := <-responses; !ok || b != 0 {
				return
			}
			c.SetDeadline(time.Time{})
		case q := <-jobs:
			if !q.valid(sms) {
				r.emit(event{Kind: "result", ID: q.ID, Text: "rejected"})
				continue
			}
			c.SetDeadline(time.UnixMilli(q.Expires))
			result, err := dispatch(c, q, responses)
			c.SetDeadline(time.Time{})
			r.emit(event{Kind: "result", ID: q.ID, Text: result})
			if err != nil {
				return
			}
		}
	}
}

func dispatch(c io.Writer, q request, responses <-chan byte) (string, error) {
	frame := binary.BigEndian.AppendUint64([]byte{q.Route[0]}, uint64(q.Expires))
	for _, s := range []string{q.Target, q.Text} {
		frame = binary.BigEndian.AppendUint16(frame, uint16(len(s)))
		frame = append(frame, s...)
	}
	if _, err := c.Write(frame); err != nil {
		return "unknown", err
	}
	b, ok := <-responses
	if !ok {
		return "unknown", io.EOF
	}
	switch b {
	case 0:
		return "rejected", nil
	case 1:
		return "accepted", nil
	case 2:
		return "expired", nil
	case 3:
		return "busy", nil
	default:
		return "unknown", nil
	}
}
