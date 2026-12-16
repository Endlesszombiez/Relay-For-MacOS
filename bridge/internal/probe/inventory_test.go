package probe

import (
	"context"
	"encoding/json"
	"errors"
	"testing"

	"go.mau.fi/mautrix-gmessages/pkg/libgm"
	"go.mau.fi/mautrix-gmessages/pkg/libgm/gmproto"
)

var _ inventorySource = (*libgm.Client)(nil)

type fakeInventory struct {
	calls int
	page  *gmproto.ListConversationsResponse
	err   error
}

func (f *fakeInventory) ListConversations(_ context.Context, req *gmproto.ListConversationsRequest) (*gmproto.ListConversationsResponse, error) {
	f.calls++
	if req.Folder != gmproto.ListConversationsRequest_INBOX || req.Count != 10 || req.Cursor != nil {
		return nil, errors.New("unexpected request")
	}
	return f.page, f.err
}

func TestNoAccountSession(t *testing.T) {
	// A synthetic Google registration with no cookies must fail before any
	// network access. Deliberately give this client no HTTP transport.
	client := &libgm.Client{AuthData: &libgm.AuthData{DestRegID: [16]byte{1}}}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	emoji, session, err := client.StartGaiaPairing(ctx, ctx)
	if !errors.Is(err, libgm.ErrNoCookies) || emoji != "" || session != nil {
		t.Fatal("reassess upstream pairing preconditions")
	}
}

func TestInventoryOnlyReturnsAggregateMetadata(t *testing.T) {
	source := &fakeInventory{page: &gmproto.ListConversationsResponse{
		CursorBytes: []byte("CANARY"),
		Conversations: []*gmproto.Conversation{
			{Type: gmproto.ConversationType_RCS, Name: "CANARY", ConversationID: "CANARY", LatestMessage: &gmproto.LatestMessage{DisplayContent: "CANARY"}},
			{Type: gmproto.ConversationType_SMS, OtherParticipants: []string{"CANARY"}},
			{Type: gmproto.ConversationType(101)},
		},
	}}
	result, err := firstPage(t.Context(), source)
	if err != nil || source.calls != 1 {
		t.Fatal("expected exactly one inbox page")
	}
	data, err := json.Marshal(result)
	if err != nil || string(data) != `{"rcs":1,"sms":1,"unknown":1,"hasCursor":true}` {
		t.Fatal("unexpected report fields")
	}
}

func TestInventoryRejectsBadPagesAndRedactsErrors(t *testing.T) {
	for _, source := range []*fakeInventory{
		{}, {err: errors.New("CANARY")}, {page: &gmproto.ListConversationsResponse{Conversations: make([]*gmproto.Conversation, 11)}},
		{page: &gmproto.ListConversationsResponse{Conversations: []*gmproto.Conversation{nil}}},
	} {
		result, err := firstPage(t.Context(), source)
		if err != errInventory || result != (summary{}) {
			t.Fatal("untrusted response escaped")
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	source := &fakeInventory{}
	if _, err := firstPage(ctx, source); !errors.Is(err, context.Canceled) || source.calls != 0 {
		t.Fatal("cancelled request was dispatched")
	}
}

// A change in either upstream shortcut warrants revisiting the login design.
// This predicate is not evidence that a session is authorized.
func TestHasCookiesDoesNotProveLogin(t *testing.T) {
	for _, auth := range []*libgm.AuthData{
		{},
		{DestRegID: [16]byte{1}, Cookies: map[string]string{}},
	} {
		if !auth.HasCookies() {
			t.Fatal("upstream session preconditions changed, review before pairing")
		}
	}
}

func TestInventoryRecognizesTypedCursorWithoutExposingIt(t *testing.T) {
	source := &fakeInventory{page: &gmproto.ListConversationsResponse{
		Cursor: &gmproto.Cursor{LastItemID: "CANARY"},
	}}
	result, err := firstPage(t.Context(), source)
	if err != nil || source.calls != 1 || result != (summary{HasCursor: true}) {
		t.Fatal("expected one page and only a continuation hint")
	}
}
