package protocol

import (
	"bytes"
	"encoding/json"
	"io"
	"strings"
	"testing"
	"time"
)

type frame struct {
	response
	Event           string
	Generation, Seq int
}

const hello = `{"v":1,"op":"handshake","id":"hi","generation":7}`

func exchange(t *testing.T, lines ...string) []frame {
	t.Helper()
	var out bytes.Buffer
	if err := Serve(strings.NewReader(strings.Join(lines, "\n")+"\n"), &out); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(out.String(), "CANARY") {
		t.Fatal("echoed untrusted content")
	}
	var frames []frame
	for _, line := range bytes.Split(bytes.TrimSpace(out.Bytes()), []byte{'\n'}) {
		var f frame
		if err := json.Unmarshal(line, &f); err != nil {
			t.Fatal(err)
		}
		if len(line) > MaxFrame || f.V != 1 {
			t.Fatal("bad frame")
		}
		frames = append(frames, f)
	}
	return frames
}

func TestHandshakeAndBounds(t *testing.T) {
	got := exchange(t, "CANARY", `{"v":2,"id":"v2","op":"handshake"}`,
		`{"v":1,"id":"list","op":"threads.list"}`, hello,
		`{"v":1,"id":"a","op":"history.page","thread":"CANARY"}`,
		`{"v":1,"id":"b","op":"send.real","text":"CANARY"}`,
		`{"v":1,"id":"c","op":"reply.simulate","thread":"trail","text":"CANARY`+strings.Repeat("a", 4096)+`"}`,
		strings.Repeat("x", MaxFrame+1), hello)
	want := []string{"invalid_frame", "incompatible_version", "handshake_required", "", "unknown_page", "unsupported_operation", "invalid_reply", "invalid_frame"}
	if len(got) != len(want) {
		t.Fatal(len(got))
	}
	for i, f := range got {
		if f.Error != want[i] || f.OK != (want[i] == "") {
			t.Errorf("frame %d: %v", i, f.Error)
		}
	}
}

func TestOrderingAndPagination(t *testing.T) {
	frames := exchange(t, hello, `{"v":1,"op":"threads.list","id":"1"}`,
		`{"v":1,"op":"history.page","id":"2","thread":"trail"}`,
		`{"v":1,"op":"history.page","id":"3","thread":"trail","cursor":"older"}`,
		`{"v":1,"op":"reply.simulate","id":"4","thread":"trail","text":"hello"}`)
	if len(frames) != 7 || len(frames[1].Threads) != 6 {
		t.Fatal("unexpected frame or thread count")
	}
	live, first, older, echo, reply := frames[2], frames[3], frames[4], frames[5], frames[6]
	if live.Generation != 7 || live.Seq != 1 || echo.Seq != 2 || echo.Generation != 7 || live.Event != "message" {
		t.Fatal("event sequencing")
	}
	if first.Next != "older" || older.Next != "" || len(first.Items) != 5 || len(older.Items) != 6 ||
		older.Items[5] != first.Items[0] || *live.Message != first.Items[4] {
		t.Fatal("page overlap")
	}
	if reply.ID != "4" || *echo.Message != *reply.Message || reply.Message.ID != "local-4" {
		t.Fatal("reply identity")
	}
}

func TestParentClose(t *testing.T) {
	r, w := io.Pipe()
	done := make(chan error, 1)
	go func() { done <- Serve(r, io.Discard) }()
	w.Close()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("helper failed to exit on EOF")
	}
}
