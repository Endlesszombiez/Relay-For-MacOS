// Package probe explores the candidate API offline. Neither shipped helper imports it.
package probe

import (
	"context"
	"errors"

	"go.mau.fi/mautrix-gmessages/pkg/libgm/gmproto"
)

// Only grant this experiment the ability to ask for a conversation list.
type inventorySource interface {
	ListConversations(context.Context, *gmproto.ListConversationsRequest) (*gmproto.ListConversationsResponse, error)
}

type summary struct {
	RCS       int  `json:"rcs"`
	SMS       int  `json:"sms"`
	Unknown   int  `json:"unknown"`
	HasCursor bool `json:"hasCursor"`
}

var errInventory = errors.New("inventory_unavailable")

// A list response may contain snippets, names and participant identifiers.
// Project onto counts only. Never return the protobuf, a cursor or a raw error.
func firstPage(ctx context.Context, source inventorySource) (summary, error) {
	if err := ctx.Err(); err != nil {
		return summary{}, err
	}
	const limit = 10
	page, err := source.ListConversations(ctx, &gmproto.ListConversationsRequest{
		Folder: gmproto.ListConversationsRequest_INBOX, Count: limit,
	})
	if ctx.Err() != nil {
		return summary{}, ctx.Err()
	}
	if err != nil || page == nil || len(page.Conversations) > limit {
		return summary{}, errInventory
	}
	result := summary{HasCursor: page.Cursor != nil || len(page.CursorBytes) > 0}
	for _, thread := range page.Conversations {
		if thread == nil {
			return summary{}, errInventory
		}
		switch thread.Type {
		case gmproto.ConversationType_RCS:
			result.RCS++
		case gmproto.ConversationType_SMS:
			result.SMS++
		default:
			result.Unknown++
		}
	}
	return result, nil
}
