// Type-check the candidate APIs without creating a live connection.
package probe

import (
	"context"
	"io"

	"go.mau.fi/mautrix-gmessages/pkg/libgm"
	"go.mau.fi/mautrix-gmessages/pkg/libgm/gmproto"
)

type candidate interface {
	StartGaiaPairing(context.Context, context.Context) (string, *libgm.PairingSession, error)
	FinishGaiaPairing(context.Context, *libgm.PairingSession) (string, error)
	Connect(context.Context) error
	ListConversations(context.Context, *gmproto.ListConversationsRequest) (*gmproto.ListConversationsResponse, error)
	FetchMessages(context.Context, string, int64, *gmproto.Cursor) (*gmproto.ListMessagesResponse, error)
	GetOrCreateConversation(context.Context, *gmproto.GetOrCreateConversationRequest) (*gmproto.GetOrCreateConversationResponse, error)
	GetConversationType(context.Context, string) (*gmproto.GetConversationTypeResponse, error)
	SetTyping(context.Context, string, *gmproto.SIMPayload) error
	MarkRead(context.Context, string, string) error
	SendReaction(context.Context, *gmproto.SendReactionRequest) (*gmproto.SendReactionResponse, error)
	SendMessage(context.Context, *gmproto.SendMessageRequest) (*gmproto.SendMessageResponse, error)
	DownloadMedia(context.Context, string, []byte) (io.ReadCloser, error)
	UploadMedia(context.Context, []byte, string, string) (*gmproto.MediaContent, error)
	Disconnect()
	Unpair(context.Context) error
}

var _ candidate = (*libgm.Client)(nil)
