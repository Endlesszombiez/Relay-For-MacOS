# Phase 2 · Can Relay become a native Google Messages client?

15 December 2026 · Galaxy S24 FE · One Mac, one phone, one personal account

**Recommendation** — Keep the current Galaxy connection for daily use. The strongest candidate for an independent Mac client is still `mautrix-gmessages/pkg/libgm`. It has code for inbox history, live updates and sending. **The first unsolved step is authorizing a new Google Messages device from Relay without importing a Google account session.** The current library expects that session before it can ask the phone to approve an emoji. I found no documented Google API that gives an independent app those permissions for a personal Messages account.

If running a second desktop app is acceptable, **Beeper Desktop's local API** is a concrete alternative worth testing first for sending from existing chats. Beeper handles Google login, Relay would request access to Beeper. That changes the trust model and brings limited history. Neither route has been tested against this Galaxy. No Google sign-in, device pairing, message access or send took place in this investigation.

## Where the previous attempt stopped

| Connection | What success establishes | What Relay receives |
| --- | --- | --- |
| Chrome Guest → Messages for web | Google paired that browser. Seeing conversations there was expected. | [The launcher](../bridge/cmd/relay-guest/main.go) opens a disposable browser profile with no callback, debugging channel or message pipe. Only launch and exit status return. There was no import step to retry. |
| Galaxy Companion → Relay, directly or through Docker | The phone and Mac authenticated to each other. | Notification previews, short-lived reply actions, optional drafts and SMS. The server forwards encrypted traffic. It has no Google identity. |
| Future native Google client → Messages service | Would require its own authorized session, phone approval, active connection and inbox query. | No live adapter exists. [The probe](../bridge/internal/probe/inventory.go) executes against test fixtures. The current Mac app has no Google sign-in or history fetch. |

A successful phone test, a working Cloudflare tunnel and even an active Chrome conversation cannot establish the third connection. Changing the server, copying its key or rescanning a Relay QR would leave the same gap.

## Routes evaluated

| Approach | What it can realistically do | Decision for Relay |
| --- | --- | --- |
| [Google Messages for web](https://support.google.com/messages/answer/7611075?hl=en) | Supported personal pairing with the same account and phone emoji approval. Google describes recent cached conversations and a single active computer. | Keep as the reference for comparing a trial and as the supported way to use full web controls now. A separate website remains separate from SwiftUI. |
| Direct [libgm](https://github.com/mautrix/gmessages/tree/3c3a87849d0a1bebc415493927be0314ec7e245b) | Unofficial native protocol client. Can request older pages and send without an Android notification action, given a valid session. | Best fit for a standalone native app if authentication can be resolved. Requires ongoing protocol maintenance. |
| [Beeper Desktop API](https://developers.beeper.com/desktop-api/) | Local chat and message API, plus a documented [Google Messages connection](https://help.beeper.com/en_US/chat-networks/google-messages-getting-started-guide). | Practical optional integration. Requires a Beeper account, running app, permission review and a separate copy of chats. No evidence of an RCS-only guarantee. |
| Google OAuth or business RCS | I found no personal Messages read/send scope in [Google's published scope list](https://developers.google.com/identity/protocols/oauth2/scopes). [Business RCS](https://developers.google.com/business-communications/rcs-business-messaging/guides/build/messages/send) addresses users from an agent. | A standard Google sign-in establishes identity. It provides no demonstrated access to this phone's inbox. Business agents use another identity. |
| Expand Galaxy permissions | [Telephony](https://developer.android.com/reference/android/provider/Telephony) documents SMS/MMS. [RCS archiving](https://developer.android.com/work/dpc/rcs-messages-archival) targets managed devices. [RemoteInput](https://developer.android.com/reference/android/app/RemoteInput) depends on an available notification action. | These leave gaps in personal RCS history or initiating an arbitrary chat. Keep Google Messages as the default phone app. |
| [Android 17 alternative transport](https://developer.android.com/reference/android/service/messaging/AlternativeMessageTransportService) | The framework can ask a participating default SMS app to upgrade an outgoing SMS/MMS to another transport. The app may decline. | Worth a separate device check if the phone supports API 37. No documented mechanism here to force an RCS-only submission, confirm Google Messages participation on this device or fetch history. Do not test by sending an SMS. |
| Browser extension | [Chrome activeTab](https://developer.chrome.com/docs/extensions/develop/concepts/activeTab?hl=en) allows temporary page access after a user gesture. | A separate, explicitly requested import of visible content might be possible. It would miss unloaded history and depend on changing page markup. It is outside the native design. |

### What makes Beeper worth a closer look

Beeper's [Google Messages guide, questions 8 and 15](https://help.beeper.com/en_US/chat-networks/google-messages-getting-started-guide) describes an initial import of **25 recent chats with up to 50 messages each** and 50 messages in older chats when a new message arrives. It also describes SMS fallback. Those numbers describe Beeper's product behavior. They do not establish the maximum history available through libgm or even the exact counts on this phone.

The [Desktop API](https://developers.beeper.com/desktop-api/) reads Beeper's local index. The backing network connection may use a separate service. Check where Google Messages credentials and history would live, whether on-device Google Messages is offered for this installation, and whether access can be restricted to the intended account. A local endpoint alone cannot answer those questions. Prefer an isolated test setup containing only the intended account. Stop if the available permissions or account hosting are unacceptable.

A minimal experiment would use [interactive OAuth with PKCE](https://developers.beeper.com/desktop-api/auth/) on the Mac, verify read-only permission and query one page of that account's chats. Keep tokens out of Docker, diagnostics and chat. Record counts and oldest available date buckets, revoke the grant and verify denial. Only after a separate send decision, investigate [starting a direct chat](https://developers.beeper.com/desktop-api-reference/typescript/resources/chats/) and [pending IDs for sends](https://developers.beeper.com/desktop-api-reference/php/resources/messages/methods/send/). Generic API methods still need Google Messages-specific capability checks. A pending ID does not establish delivery. No Beeper integration was installed or enabled.

## Direct libgm investigation

The Go module registry returned `v0.2611.0` as the latest release at review time, matching [Relay's pin](../bridge/go.mod). The observations below apply to that version. The [upstream change log](https://github.com/mautrix/gmessages/blob/v0.2611.0/CHANGELOG.md) explains why older tutorials disagree with the code.

### 1. Login and revocation

- **QR is a dead end for Google login.** Upstream disabled it in v26.05. The [connector](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/connector/login.go#L83-L105) still contains legacy QR code but omits it from the offered flows. Relay's own QR continues to pair its two apps.
- **Emoji is the second step.** [Upstream authentication](https://docs.mau.fi/bridges/go/gmessages/authentication.html) and the [login implementation](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/connector/login.go#L234-L369) depend on Google account cookies. The v26.10 emoji-only repair path reuses existing credentials. It cannot bootstrap a clean Mac. Do not request browser profile exports, copied cookies or raw network captures.
- **A misleading success condition is reproducible offline.** [HasCookies](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/client.go#L113-L126) returns true when the registration ID is unset, and also for a registered ID with an empty non-nil cookie map. The synthetic registered case with a nil map gets ErrNoCookies. [Tests](../bridge/internal/probe/inventory_test.go) cover all three. Gate any future network call on explicit consent and an independently verified login method.
- [StartGaiaPairing](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/pair_google.go#L377-L457) discovers devices, may prefer the most recently seen phone and opens a polling connection before returning an emoji. Stop on multiple possible devices, a missing previous phone ID, timeout or unexpected prompt. A new registration needs a fresh identity check. Never silently merge into the previous inbox.
- [Connect and postConnect](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/client.go#L282-L349) can refresh credentials, start polling, acknowledge events and set the active session. [Recovery](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/longpoll.go) can reactivate it. Even a listing trial can interrupt the web client or receive unsolicited message bodies. Transport acknowledgements and explicit MarkRead are separate. Check phone unread state before and after.
- [Disconnect and Unpair](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/pair.go#L171-L200) are separate operations. [UnpairGaia](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/pair_google.go#L580) sends without waiting for remote confirmation. Verify removal of the specific test computer on the phone. Keep the trial memory-only. Durable login would require atomic Keychain updates for rotating credentials, pairing identity and encryption material, plus a separate local erase option. Disable raw library logs, which can contain identifiers.

### 2. How to measure history without losing conversations

[The methods](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/methods.go) use a different envelope for the first conversation list request. Preserve one client during pagination. The [schema](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/gmproto/client.proto#L96-L155) distinguishes inbox from archive and a structured cursor from opaque bytes. Treat opaque-only continuation as unresolved until its meaning is verified. Do not invent an offset. Fetching older messages uses a separate cursor per conversation.

The [upstream backfill implementation](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/connector/backfill.go#L85-L150) reads message timestamps in **microseconds**, constructs cursor timestamps in **milliseconds**, reverses pages and treats totals as approximate. Preserve raw precision and the item ID. Test two distinct IDs in the same millisecond, an overlapping anchor, repeated cursor, empty page with continuation, missing media and a live event arriving during pagination. Halt on no progress and surface a gap. An exhausted cursor means the service returned no further page in this run.

Use one Swift writer and verify what the inbox actually reads after relaunch. [OpenMessage issue 172](https://github.com/MaxGhenis/openmessage/issues/172) illustrates how a backfill can succeed against a different store. Compare counts at fetch, filter, commit and display. Scope IDs by account and phone, handle changed conversation IDs explicitly and keep notification hashes distinct from Google IDs. Never join by title or matching text. Filter blocked senders before writing, indexing, caching media or notifying. Local delete must continue to suppress old backfill without calling upstream DeleteConversation. Mute must suppress catch-up banners too.

For each owner-selected one-to-one RCS, group RCS, SMS, MMS and archived sample, record only the following locally. Compare against Google Messages on the Galaxy, including a known old item and a known sent item. Count inaccessible attachments separately. Repeat after reconnect and a cold start.

| Sample | Oldest month on phone / in Relay | Known sent and received items found | Gaps / duplicates | Media available / requested | Stop reason |
| --- | --- | --- | --- | --- | --- |
| Anonymous case A | Pending | Pending | Pending | Pending | Pending |

### 3. Sending from Relay without an active notification

[The connector's send path](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/connector/handlematrix.go#L181-L230) supplies conversation, participant, SIM and temporary transaction IDs. ForceRCS is conditional on the chat type, send mode and preference. The [message schema](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/gmproto/conversations.proto) includes protocol transitions and failures when a recipient loses RCS. [Google's RCS guidance](https://support.google.com/messages/answer/9487020?hl=en) also describes possible SMS/MMS fallback. A prior RCS message, an encrypted connection to the server or a successful method return cannot prove the next message's route.

1. Start with an existing one-to-one chat and an explicitly approved test recipient. Confirm current membership, sending SIM, self identity and transport. If RCS-only is required and fallback cannot be excluded, stop before sending.
2. Send once with a fresh transaction ID. Reconcile the local bubble, acknowledgement and remote echo by IDs. Test echo-before-ack, lost acknowledgement, reconnect and duplicate echo offline first. Keep unknown outcomes visible and never auto-resend. Verify the actual route and single occurrence on the phone.
3. Treat a new number as a separate trial. GetOrCreateConversation may mutate remote state. Exclude it from lookup and history experiments. Groups need their own membership and recipient checks. Do not silently substitute the companion SMS path on failure.
4. Use one live source for Mac notifications. Never move an old banner reply to a new conversation, account or transport. Keep the companion available as a separately selected fallback.

## Next decision and stop conditions

**For a standalone Relay, the next step is a login feasibility test with no user data.** Require a documented authorization flow for a fresh client, an explicit account and phone choice, known credential scope and a verifiable revoke action. No such path was established in the sources above. Until one is available, keep direct pairing disabled. If an extra desktop dependency is acceptable, evaluate the Beeper option separately before writing a second sync engine.

Once a path passes those checks and the owner approves a live trial, request **one inbox page of at most ten conversations**. Permit only aggregate RCS, SMS, unknown and continuation counts to leave the helper. No raw errors, names, IDs, snippets, cursors, media, typing, read markers, contact enumeration, chat creation or sending. Stop on authentication failure, browser contention, ambiguous device selection, changed unread state or failed revocation. Confirm cleanup and browser recovery before measuring history. Approval for reading a page does not authorize sending.

### Reproduce the offline evidence

From the repository root after installing the pinned toolchain and downloading dependencies, run

```sh
export PATH="$PWD/.build/tools/go/bin:$PATH"
cd bridge
go mod verify
GOPROXY=off go test -mod=readonly -count=1 -race -v ./internal/probe
go list -deps ./cmd/... | grep 'mautrix-gmessages'  # expect no matches
```

The [compile check](../bridge/internal/probe/libgm_test.go) covers pairing, listing, history, chat creation and type, send, typing, read, reactions, media and unpair. Synthetic tests check credential preconditions, redaction, cancellation, page bounds and both cursor representations. These checks establish API shape and local behavior only. The packaged helpers have no libgm dependency.

Before distributing a linked adapter, review [AGPLv3](https://github.com/mautrix/gmessages/blob/v0.2611.0/LICENSE), the [named exceptions](https://github.com/mautrix/gmessages/blob/v0.2611.0/LICENSE.exceptions) for Beeper and Element, corresponding source, dependency notices and applicable service terms. The existing [feasibility review](feasibility.md) and [project plan](../RELAY_PLAN.md) describe the original scope.
