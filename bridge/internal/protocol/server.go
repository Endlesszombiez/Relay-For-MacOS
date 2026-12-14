// Package protocol serves Relay v1 on a single private pipe pair.
package protocol

import (
	"bufio"
	"encoding/json"
	"io"
	"strings"
	"time"
	"unicode/utf8"

	"relay.local/bridge/internal/demo"
)

const MaxFrame = 64 * 1024 // excludes LF

type request struct {
	V          int    `json:"v"`
	ID         string `json:"id"`
	Op         string `json:"op"`
	Generation int    `json:"generation"`
	Thread     string `json:"thread"`
	Cursor     string `json:"cursor"`
	Text       string `json:"text"`
}

type response struct {
	V            int           `json:"v"`
	ID           string        `json:"id,omitempty"`
	OK           bool          `json:"ok"`
	Error        string        `json:"error,omitempty"`
	Capabilities []string      `json:"capabilities,omitempty"`
	Threads      []demo.Thread `json:"threads,omitempty"`
	*demo.Page
	Message *demo.Message `json:"message,omitempty"`
}

type update struct {
	V          int           `json:"v"`
	Message    *demo.Message `json:"message"`
	Event      string        `json:"event,omitempty"`
	Generation int           `json:"generation,omitempty"`
	Seq        int           `json:"seq,omitempty"`
}

type session struct {
	inbox           *demo.Inbox
	generation, seq int
}

func (s *session) handle(r request) (resp response, event *update) {
	resp = response{V: 1, ID: r.ID}
	switch {
	case r.ID == "" || len(r.ID) > 80:
		resp.ID = ""
		resp.Error = "invalid_request"
	case r.V != 1:
		resp.Error = "incompatible_version"
	case r.Op == "handshake" && s.generation == 0 && r.Generation > 0:
		s.generation = r.Generation
		resp.Capabilities = []string{"synthetic", "threads.list", "history.page", "reply.simulate"}
	case s.generation == 0:
		resp.Error = "handshake_required"
	case r.Op == "threads.list":
		resp.Threads = s.inbox.Threads
	case r.Op == "history.page":
		page, ok := s.inbox.History(r.Thread, r.Cursor)
		if !ok {
			resp.Error = "unknown_page"
			break
		}
		resp.Page = &page
		// Reproduce a live update racing the initial history import.
		if r.Thread == "trail" && r.Cursor == "" {
			event = s.update(&page.Items[len(page.Items)-1])
		}
	case r.Op == "reply.simulate":
		page, ok := s.inbox.History(r.Thread, "")
		if !ok || strings.TrimSpace(r.Text) == "" || len(r.Text) > 4096 {
			resp.Error = "invalid_reply"
			break
		}
		resp.Message = &demo.Message{ID: "local-" + r.ID, Thread: r.Thread, Sender: "You", Outgoing: true, Text: r.Text,
			SentAtMs: max(time.Now().UnixMilli(), page.Items[len(page.Items)-1].SentAtMs+1), Order: s.seq + 1}
		event = s.update(resp.Message)
	default:
		resp.Error = "unsupported_operation"
	}
	resp.OK = resp.Error == ""
	return
}

func (s *session) update(m *demo.Message) *update {
	s.seq++
	return &update{V: 1, Event: "message", Generation: s.generation, Seq: s.seq, Message: m}
}

// EOF cancels the whole session. Each operation is a bounded in-memory lookup.
func Serve(input io.Reader, output io.Writer) error {
	reader := bufio.NewReaderSize(input, MaxFrame+1)
	encoder := json.NewEncoder(output)
	s := session{inbox: demo.New()}
	for {
		line, err := reader.ReadSlice('\n')
		if err == io.EOF && len(line) == 0 {
			return nil
		}
		if err != nil || len(line) > MaxFrame+1 {
			return encoder.Encode(response{V: 1, Error: "invalid_frame"})
		}
		var r request
		if !utf8.Valid(line) || json.Unmarshal(line, &r) != nil {
			if err := encoder.Encode(response{V: 1, Error: "invalid_frame"}); err != nil {
				return err
			}
			continue
		}
		resp, event := s.handle(r)
		if event != nil {
			if err := encoder.Encode(event); err != nil {
				return err
			}
		}
		if err := encoder.Encode(resp); err != nil {
			return err
		}
	}
}
