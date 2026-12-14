# Relay for macOS

**Implementation plan and repository handoff** · 14 December 2026 · Draft for personal use

Relay is a native Mac client for the owner's Google Messages conversations on a Samsung Galaxy S24 FE with RCS enabled. Keep Google Messages on the phone, use the existing phone number, and make the Mac feel like a first-class place to read, search, and reply. The owner wants to use it privately first and eventually publish it as a free open-source project. The owner never intends to sell it.

**The first question to answer is how much of the phone's history we can reliably retrieve.** A beautiful inbox with missing conversations would fail the main goal. Prove pairing, history coverage, and two-way delivery before investing in the complete interface.

## Start here in a new repository thread

The following brief can be pasted into a new thread with this file attached or committed at the repository root.

> Read RELAY_PLAN.md in full and use it as the product brief. Inspect the repository, its instructions, and the available Mac toolchain. Preserve existing work. Implement milestone 0 and the offline portion of milestone 1. Deliver a runnable native macOS app with a synthetic inbox, a working Swift-to-Go connection, automated tests, and a short assessment of the pinned Google Messages library. Exercise history pagination, duplicates, and disconnect recovery using fake data. Document exact build and test commands and what still needs a physical phone. Keep the work local and private. Do not access browser profiles, sign in, read personal messages, send real texts, change phone settings, or publish anything. When the offline checks pass, report the results and the smallest next live test for the owner. Carry forward the assumptions and decision points in this plan.

**Scope of the first handoff.** The brief authorizes offline development when used in the repo thread. Live pairing, real sends, destructive actions, and publication are separate decisions. Use an existing repo if provided. A planning document alone is no instruction to create a public project.

### Decisions and assumptions

| Item | Status | Consequence |
| --- | --- | --- |
| Personal use first, free open source later | Owner decision | One Mac, one phone, one account. No billing, ads, or hosted Relay service. |
| Samsung Galaxy S24 FE with RCS | Owner confirmed | Use this physical device for acceptance testing. An emulator cannot establish carrier or account behavior. |
| Google Messages is the active SMS app | Likely from current browser use. Verify before pairing. | On the Galaxy, check Settings → Apps → Choose default apps → SMS app. Confirm Google Messages shows RCS connected. Do not switch defaults automatically. |
| Complete conversation history | Product goal, unverified | Include sent and received SMS, MMS, individual and group RCS, and available media. Measure coverage separately for each. |
| Relay | Working name | Use a configurable display name and development bundle ID. Check naming conflicts before publication. |
| Mac hardware, macOS, Xcode, Go | Unknown until repo inspection | Target the owner's Mac first. Record the deployment target and reasons in the README. Avoid imposing an OS upgrade for cosmetic features. |
| AGPL-3.0 | Proposed release license | Review dependency licenses and the owner's interpretation of resale before publishing. See section 9. |

## 1. Define success from the owner's perspective

1. I can open Relay without a browser tab, pair my phone, and see existing threads in a familiar order.
2. I can find an old text while my phone is offline. A missing attachment or gap in history is visible.
3. I can send a reply in an existing RCS group and see it once on each device. I can tell when delivery is uncertain.
4. I can close the main window, receive a Mac notification, and reply without reopening the full inbox.
5. When my Mac wakes, messages catch up without duplicate alerts or a flood of old notifications.
6. I can disconnect the Mac and separately erase Relay's local copy without deleting anything on my phone.

### Product boundaries

- **In scope for personal daily use** are live SMS and RCS, MMS and media where supported, existing groups, search, drafts, new one-to-one conversations, notifications, Dock badge, menu bar controls, and reliable reconnection.
- **After core reliability** come reactions, receipt and typing details, contact photos, global compose shortcut, Quick Look, Share Sheet, and optional launch at login. Feature availability must follow the active conversation's capabilities.
- **Deferred** are multiple accounts, other messaging services, AI tools, automation access, Spotlight indexing of message bodies, automatic clipboard access, cloud backup, and remote deletion. Keep the first version's access to personal information small.
- **Outside the design** are iMessage injection, replacing Google Messages on Android, rooting the phone, operating a hosted relay, or promising that a powered-off phone can send messages.

### Constraints that shape the design

Google documents browser pairing, encrypted caching of recent threads, and one active computer at a time. The Mac may compete with an already open web session. Test this explicitly and tell the owner how to return to the browser. A linked client depends on connectivity and can require pairing again. [Google Messages device pairing](https://support.google.com/messages/answer/7611075?hl=en)

The proposed library implements an unofficial client protocol. Google can change authentication, pagination, identifiers, and message behavior. The existence of a library method proves neither permission to use a service nor fidelity on a particular account. Review current service terms before distribution. Android's standard [Telephony provider](https://developer.android.com/reference/android/provider/Telephony) documents SMS and MMS. Google's [enterprise RCS archival workflow](https://developer.android.com/work/dpc/rcs-messages-archival) depends on managed-device controls. A custom Android companion cannot be assumed to recover personal RCS history.

## 2. Architecture

### Recommendation

Build a SwiftUI application with AppKit where it improves macOS behavior, backed by a small bundled Go executable that adapts [mautrix-gmessages/libgm](https://pkg.go.dev/go.mau.fi/mautrix-gmessages/pkg/libgm). Use the library directly if the pairing trial succeeds. Study [OpenMessage](https://github.com/MaxGhenis/openmessage) for working patterns and failure cases. Avoid starting from its entire multi-service stack. This app needs one account, one message store, and one native UI.

```text
Samsung Galaxy S24 FE running Google Messages
                      ↕
       Google Messages paired-device service
                      ↕
      Bundled Go helper using pinned libgm
                      ↕  private stdin/stdout pipes
       Swift sync coordinator and store
            ↙                    ↘
 Keychain + encrypted data      SwiftUI and AppKit
                                  ↕
                      Notifications and Dock
```

**One process owns the database.** Swift owns all durable app data and commits changes through one serialized writer. The Go child handles the protocol, keeps only necessary session state in memory, and reports refreshed state to Swift for protected persistence. No second history store, local HTTP listener, Matrix server, browser extension, or external Relay account is required by this design.

| Component | Responsibilities | Reliability rule |
| --- | --- | --- |
| Native app | Window lifecycle, navigation, composer, settings, notifications, consent | UI observes committed state. Never block the main thread on I/O. |
| Sync coordinator | Connection state, retries, history jobs, event reconciliation, outbox | One active worker per account. Ignore events from retired sessions. |
| Go helper | Translate library requests, responses, errors, and events into a small versioned contract | Protocol types stay inside the helper. Exit on parent pipe closure. |
| Local store | Threads, participants, messages, media metadata, drafts, search, checkpoints | Commit each page and its next cursor in one transaction. |
| Credential and media storage | Keys, session updates, encrypted content, removal | Fail closed if protected storage cannot be unlocked. |
| Fake transport | Deterministic samples and fault injection | Runs offline in automated tests and previews. No real identifiers. |

### Suggested repository layout

Adapt this to the existing project. Use one reproducible build entry point to compile the helper, embed it as a signed nested executable when signing is enabled, and build the Mac app.

```text
RELAY_PLAN.md
README.md
macos/
  Relay.xcodeproj/
  Relay/                 App lifecycle, views, and system integrations
  RelayCore/             Models, coordinator, commands, and store
  RelayTests/
bridge/
  go.mod
  go.sum
  cmd/relay-bridge/
  internal/              Transport, libgm adapter, fake source, and contract
protocol/                Versioned schemas and synthetic examples
fixtures/                Synthetic cross-language scenarios
scripts/                 Build, test, and packaging helpers
docs/                    Decisions, device checklist, privacy, and recovery
```

### Swift and Go contract

Use newline-delimited JSON over dedicated child-process pipes for control messages. Keep diagnostics on stderr and redact them at the source. Start with one protocol version, a maximum frame size, request deadlines, cancellation, and a capability handshake. Reject incompatible versions with an actionable app error. Run both pipe readers continuously to prevent a blocked helper.

- Each request has a unique ID. Each response echoes that ID and returns a result or a stable error code. Asynchronous events carry a session generation and sequence number. The sequence is local to the helper process.
- Proposed operations include handshake, connect, list conversations, fetch history page, subscribe to changes, send text, fetch media, disconnect, and revoke pairing. Expose later operations only after verifying the pinned library supports them.
- Represent external IDs and cursors as opaque strings. Normalize timestamps to UTC with explicit units at the adapter boundary. Preserve source ordering when timestamps tie.
- Keep large attachments out of control frames. Use bounded, cancellable streaming with a separate inherited pipe or approved private file descriptor. Enforce size limits and validate media types.
- The fake and production adapters implement the same contract. No debug endpoint or production flag may enable arbitrary protocol calls from other apps.

Example using synthetic data only

```json
{"v":1,"id":"req-7","op":"history.page","thread":"demo-group","limit":50,"cursor":null}
{"v":1,"id":"req-7","ok":true,"items":[{"id":"demo-42","text":"Meet at six?","sentAtMs":1700000000000}],"next":"demo-page-2"}
{"v":1,"event":"connection.changed","generation":1,"seq":8,"state":"phone_unreachable"}
```

## 3. Pairing and privacy

### Prove authentication before building the full client

1. Pin the exact upstream module revision and inspect its license, minimum Go version, authentication inputs, session rotation, and logout behavior. Verify that the adapter can compile in isolation. The [package reference](https://pkg.go.dev/go.mau.fi/mautrix-gmessages/pkg/libgm) lists Gaia pairing, connection, conversation listing, history fetching, sending, and media methods. Check actual signatures against the pin.
2. Compare Google's current account and emoji flow with [the upstream bridge's authentication requirements](https://docs.mau.fi/bridges/go/gmessages/authentication.html). Account session material can carry privileges beyond the messaging app. A normal browser OAuth callback cannot be presumed to grant the session the library expects.
3. Prefer an owner-driven Google sign-in in an isolated, supported context. Explicitly document which credentials the helper needs, how they arrive, how long they live, and how they can be revoked. Relay must never collect the Google password. Do not promise QR pairing.
4. **Stop the live trial** if the only available method requires harvesting an existing browser profile, exporting broad credentials into a terminal, bypassing browser protections, or handing secrets to an agent. Document the exact limitation and continue with fake data. Treat any different trust model as a separate owner decision.
5. Once a viable path exists and the owner elects to test, show the expected effect on existing web sessions, allow cancellation, and have the owner approve pairing on the phone. Begin with only thread metadata. Disable sending, read markers, typing signals and conversation creation during the history trial. Verify whether the upstream connection itself causes visible changes.
6. Test relaunch, expired credentials, explicit local disconnect, and revocation from the phone. Provide a direct route back to Google Messages → account menu → Device pairing. Never remove unrelated pairings.

### Local protection required before persisting real data

- Keep session keys and the database key in [macOS Keychain](https://developer.apple.com/documentation/security/keychains). If session material exceeds a practical Keychain item size, encrypt it with a separate Keychain-protected key. Persist rotated sessions atomically. Never use app preferences, shell arguments, or repository files for credentials.
- Evaluate a supported encrypted SQLite build such as [SQLCipher](https://www.zetetic.net/sqlcipher/sqlcipher-apple/) with full-text search. Confirm dependency terms, build reproducibility, WAL protection, search support, and failure with an incorrect key. Stock SQLite alone does not encrypt content. Until this passes, use synthetic data on disk and keep any live experiment in memory.
- Use a private per-account Application Support directory with restrictive permissions. Encrypt downloaded media separately and cover previews, drafts, temporary files, full-text indexes, journals, and diagnostic exports in the privacy review. Do not send data to analytics or remote crash reporting.
- Default to generic notification text. Make sender and message previews opt-in. Keep contacts access optional, requested only when enabling local matching. Do not upload the Mac address book.
- Log only allowlisted event categories, timings, counts, and error codes. Exclude payloads, URLs containing tokens, phone numbers, names, message IDs, keys, and raw library errors. Verify redaction using synthetic canary strings.
- Offer distinct controls for local disconnect, remote unpair, and erase local history. Explain what each does before execution. A failed remote revoke must remain visible. Erase removes local data and keys without issuing phone deletions. Explain that independent backups may retain earlier copies.
- Document residual exposure while the Mac is unlocked, including notification history, exported attachments, and privileged local software. Do not claim that a decrypted local copy inherits RCS end-to-end encryption.

## 4. Message history and delivery

### Storage model

Use stable local primary keys, with account-scoped external identities and a versioned migration path. Include the account scope even though the first version supports one paired account. This prevents a later pairing from showing the wrong history.

| Entity | Minimum data and invariants |
| --- | --- |
| Account | Local ID, transport identity reference, generation, last successful sync. Credentials live separately. |
| Conversation | Local ID, account, type, title, last activity, archived flag, unread state, supported actions. Track remote ID aliases separately. |
| Participant and membership | Source ID, display name, address where available, membership, self flag. Keep Mac contact matches separate. |
| Message | Conversation, server ID when known, client ID when local, sender, direction, SMS/MMS/RCS/unknown, source timestamp, ordering key, text, reply reference, revision, delivery state. |
| Attachment | Message, opaque media reference, content type, byte size if known, encrypted file reference, retrieval state, last error. |
| Reaction and receipt | Message, actor where known, value or state, source time. Missing information means unknown. |
| Draft and outbox | Conversation, body and attachment references, durable client-generated send ID, attempts, state, last error. |
| Checkpoint | Account, job type, conversation if relevant, opaque cursor, oldest and newest observed boundaries, last committed page, coverage status. |
| Search index | Text and thread references inside the same protected database. Maintain on insert, edit, delete, and rebuild. |

### Initial import and ongoing sync

1. Resolve the paired identity before opening a stored account. If identity cannot be matched safely after a re-pair, isolate the new session and keep earlier history separate.
2. Start live event capture where supported, then load recent threads first. Where ordering cannot be guaranteed, rescan a small overlapping window after the initial fetch. Prioritize the thread the owner opens.
3. Walk every available thread-list page, including archived threads where exposed. Fetch older message pages per thread with bounded concurrency. Start with one history worker. Pause or retry on throttling. Never create empty phone conversations to discover history.
4. Commit normalized messages, media references, search updates, and checkpoint together. Detect repeated cursors, empty pages with a continuation, stale pages, and history changing mid-fetch. Surface an incomplete state instead of looping.
5. Use upstream identifiers scoped to the account and conversation when appropriate. Resolve conflicts using verified aliases or stable protocol evidence. Matching text, timestamps, contact names, or group membership alone can merge distinct messages. Quarantine ambiguous mappings for review.
6. Reconcile live events, history pages, updated receipts, reactions, and local send echoes through the same writer. Preserve two genuinely identical messages. Apply edits and deletion markers only when supported and identifiable. A missing page is insufficient evidence for deletion.
7. Download media on demand by default. Offer a separate, resumable operation to save available media for offline use. Show disk estimates where possible and distinguish unavailable, pending, failed, and saved attachments. Cached text can be complete for the observed range while media remains partial.
8. After sleep, a network change, or a helper restart, reconnect with bounded exponential backoff and jitter. Reconcile the recent window, resume unfinished history work, and suppress alerts for old messages. Authentication failures require owner action. Never loop on sign-in.
9. Show per-thread coverage as **pending**, **in progress**, **source exhausted**, **partial**, or **failed**. “Source exhausted” means the service returned no older page. Only a comparison with the phone can substantiate how far back the data goes.

### Outbound messages

- Persist the draft and create a unique send record before invoking the helper. Validate the active account, conversation identity, transport, and recipient list again at dispatch. Bind notification replies to the same checks.
- Model pending, submitting, accepted, delivered, read, failed, and outcome unknown separately. Only display delivered or read with supporting evidence. When only acceptance is available, leave that distinction visible.
- If the phone is offline, preserve the draft and make the send status clear. For the first release, require an explicit send once connectivity returns. Do not surprise the owner with an old queued text.
- If the connection drops after submission, reconcile with the remote echo before offering retry. Never automatically resend an ambiguous submission. When reconciliation fails, show “Delivery unknown” and explain the duplicate risk before manual retry.
- Do not silently switch RCS to SMS in Relay. Indicate when Google Messages or the carrier controls fallback and the effective route cannot be guaranteed. Test group routing separately from direct messaging.
- Allow real sends only to a destination the owner explicitly chooses for testing. Use a consenting contact for two-way delivery and group tests. Never use a real recipient in a build or automated test.

## 5. Native Mac experience

### Main window

Use a resizable two-column layout. The sidebar contains search, compose, pinned conversations if enabled, unread counts, and a sorted thread list. The detail pane shows the title, participants, connection state when degraded, a scrolling transcript, and the composer. Preserve the scroll anchor when loading older pages. Opening a search result jumps to that message with surrounding context.

- Render cached conversations immediately. Use a discreet progress indicator for background history. Keep partial history and offline media visible without blocking the transcript.
- Distinguish message direction and transport without relying solely on bubble color. Support system appearance, keyboard navigation, VoiceOver labels, scalable text, reduced motion, and high contrast.
- Keep one draft per thread. Support drag and drop, paste, attachment preview and removal, multiline input, and cancellation. Explain unsupported attachment types and size limits before sending.
- Provide explicit empty, unpaired, connecting, phone unavailable, reconnecting, authentication expired, paired elsewhere, storage locked, low disk, and partial history states. Include a concrete recovery action for each.
- Start with Command-N for compose, Command-F for search, Return to send, and Shift-Return for a new line. Make any global shortcut opt-in and configurable. Respect text input composition.

### macOS integration

| Feature | Behavior to verify |
| --- | --- |
| Notification Center | One notification for each eligible new inbound item. Suppress self-messages, history, duplicates, muted threads, and an actively viewed conversation. Clicking opens the exact thread. |
| Inline reply | Use [text input notification actions](https://developer.apple.com/documentation/usernotifications/untextinputnotificationaction). Require unlock for replies. A stale account, unsupported thread, or offline state must preserve the draft or explain failure. |
| Dock and menu bar | Count unread conversations consistently. Menu shows connection status, open inbox, new message, pause sync, and quit. Respect notification permissions. |
| Background behavior | Closing the window may keep the app and helper alive when enabled. Command-Q stops both. No promise of alerts while fully quit or while the Mac sleeps. |
| Launch at login | Opt in through [Service Management](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp). Handle authorization denial gracefully. |
| Contacts and sharing | Use phone-provided names first. Optional local contacts enrich the UI. A later Share Sheet action opens a draft for review and never auto-sends. |

## 6. Implementation milestones

Treat estimates as rough engineering effort for one experienced developer working on an existing Mac. They exclude waiting for device access, account approvals, and unexpected upstream protocol changes. Re-estimate after the live proof. The earlier two-to-four-week estimate is a target for a limited usable prototype, conditional on straightforward pairing and history access.

### 0 — Repository and feasibility review · 0.5–1 day

- [ ] Inspect project instructions, existing files, toolchains, CPU architecture, signing setup, and deployment target. Record versions and gaps without reading personal data.
- [ ] Select and pin a library revision. Inspect the actual pairing, history, identity, send, and media types. Record current feature support, unresolved issues, and license obligations in a short decision note.
- [ ] Define the app target, Go helper build, fake data mode, ignored local artifacts, and reproducible test commands. Restrict CI to synthetic data.
- [ ] Document assumptions about the one-active-computer rule and safe sign-in. Review [OpenMessage history issue #172](https://github.com/MaxGhenis/openmessage/issues/172) as a design caution. Its store-specific bug does not establish a limitation of libgm.

**Exit** — A fresh local checkout can build the empty Mac app and helper, or the exact missing tool is documented. The pinned dependency and unknowns are recorded.

### 1 — Working offline inbox · 1–3 days

- [ ] Launch the actual bundled helper from Swift and negotiate the contract. Provide deterministic scenarios for SMS, MMS, direct RCS, group RCS, unavailable media, and archived conversations.
- [ ] Display the conversation list and selected transcript, load a second history page, and show offline or partial states. Add a simulated reply that never leaves the machine.
- [ ] Cover overlapping pages, the same message arriving live and in history, two distinct identical texts, helper termination, malformed responses, and reconnect.
- [ ] Include one cross-process integration test and a README with commands to build, run the demo, and run Swift and Go tests. Confirm the app also runs without a network connection once built.

**Exit** — From a clean checkout the developer can open the synthetic inbox, page backwards, simulate a reply, interrupt the helper, and recover without lost or duplicated messages. Report screenshots using synthetic content only.

### 2 — Physical device and protocol proof · 2–5 days if pairing works

- [ ] Complete the authentication review in section 3. Prepare a private, local-only trial with in-memory data or verified encrypted storage. The owner performs sign-in and pairing.
- [ ] Compare phone and Mac on the sample in section 7. Check direct and group RCS, older pages, archived history, and media retrieval. Record counts and outcomes without personal data.
- [ ] With explicit authorization for the test destination, verify a real inbound and outbound SMS and RCS, one group reply, and a photo where supported. Confirm the phone shows the expected route and no duplicate.
- [ ] Check web-client contention, loss of phone connectivity, app relaunch, cancellation, and revocation. Record what is automatic and what requires the owner.

**Exit** — Produce a capability report with observed, partial, blocked, or untested for every trial. Proceed to the full build only if pairing is acceptable and the owner understands any material history or delivery gaps. If blocked, use the decision table in section 8.

### 3 — Durable history and reliable sending · 4–8 days

- [ ] Implement protected storage, migrations, one writer, resumable import, search, draft persistence, echo reconciliation, and delivery uncertainty.
- [ ] Add media cache controls, checkpoint inspection, retry for partial imports, reconnection, and erase-local-data behavior.
- [ ] Interrupt import at each transaction boundary. Test re-pair with changed remote identifiers, database lock, disk exhaustion, and a lost send acknowledgement.

**Exit** — Cached messages are searchable offline. Restarting a partial import is safe. A lost acknowledgement cannot trigger a second send. Data separation and encryption checks pass.

### 4 — Personal daily-use version · 4–8 days

- [ ] Complete the native transcript, compose, search navigation, media viewing, and new one-to-one conversations where verified. Add permission-aware notifications, inline reply, unread badge, and background mode.
- [ ] Exercise keyboard and accessibility paths, low connectivity, settings, and wake from sleep. Prioritize daily reliability over optional visual features.
- [ ] Have the owner use Relay alongside the phone for seven days, recording only redacted outcomes. Investigate any missing messages, duplicates, stale notifications, misrouted replies, or recovery requiring data deletion.

**Exit** — The owner can use Relay for ordinary conversations without keeping a browser tab open. No unresolved wrong-recipient sends, silent losses, unexplained duplicates, or credential exposure. Record remaining limitations in the private repo documentation.

### 5 — Refinement and eventual release · separate decision

- [ ] Add optional features in order of owner value and verified support. Measure large-history performance, memory, idle power use, and media storage.
- [ ] Complete the privacy, dependency, licensing, naming, and release checks in section 9. Provide a migration and rollback guide.
- [ ] Keep the repository private until the owner explicitly requests publication. Source publication and signed binary distribution are independent choices.

**Exit** — A new contributor can build and test with no Google account or personal data, and a potential user can understand the security model and limitations before pairing.

## 7. Verification plan

### Physical S24 FE comparison

Record software versions and whether Google Messages is the current default, with RCS connected. Keep all real comparisons on the owner's devices. Use anonymous labels such as A through F in the test report. Avoid names, numbers, exact dates, message bodies, media, credentials, and screenshots of real conversations.

Choose an old SMS thread, an MMS photo thread, a long individual RCS thread, a group RCS thread, an archived thread, and a thread containing older media. Include one conversation spanning a phone migration if available. For each, compare recent messages, at least one interior point, and the oldest accessible message. Verify direction, order, group participants, and at least one old attachment where available. Compare counts when the source provides them. Mark unavailable cases untested.

| Trial | Pass condition | Evidence to keep |
| --- | --- | --- |
| Thread inventory | Every sampled phone thread is found, or its absence is explicitly reported. Check archived items separately. | Sample size, missing count, whether inventory reached its end |
| Historical text | Known recent, middle, and earliest samples match. Paging twice and relaunching create no duplicates. | Matches per sample, gaps, stop reason |
| Media | Known old and recent photos open or show a precise unavailable state. Files marked saved open offline. | Available, unavailable, failed, saved counts |
| Live activity | New messages on the phone appear once on the Mac. Phone-originated outgoing texts appear as sent, without a new-message alert. | Counts and approximate delay |
| Mac send | Verify SMS, RCS, group, and attachment separately. Check recipient, transport shown on phone, and remote acknowledgement where observable. | Per-case result and duplicate count |
| Offline and wake | Disable phone connectivity, restore it, close and reopen the window, and sleep and wake the Mac. Catch up without replaying old alerts. | Recovery result and time |
| Session lifecycle | Try the existing browser session, revoke only the test pairing, and re-pair. No incorrect account association or silent replacement. | Effect on browser, recovery steps |
| Removal | Erase only the test Mac copy after explicit approval. Phone data remains intact. | Local files and keys absent, phone sample unchanged |

**Report results precisely.** Use “all sampled threads matched” when that is what was verified. A sample cannot prove every message was imported. Provide separate figures for discovered conversations, imported message records, saved files, source limitations, and failures. Keep the phone as the authoritative copy.

### Automated checks

- **Go** — Adapter mapping, pagination, cancellation, event order, oversized or malformed frames, media bounds, redaction, and race tests where supported.
- **Swift** — Migrations, ordered rendering, unread reconciliation, full-text search, account isolation, old reply actions, input composition, and outbox state transitions.
- **End to end** — Run the real helper in fake mode. Inject a crash after committing a page, repeated cursors, two rapid reconnects, an incoming event during import, expired authentication, and a send accepted just before disconnection.
- **Privacy** — Seed distinctive synthetic strings. Inspect logs, plaintext storage, temporary directories, search artifacts, and exported diagnostics. Verify locked or missing keys never trigger a plaintext fallback.
- **Scale** — Generate 100,000 synthetic messages across 1,000 threads. Record cold launch, first visible page, indexed search latency, import throughput, and memory on the owner's Mac. Initial targets are a usable cached inbox in two seconds and typical indexed searches under 300 ms. Revise from measured hardware data.

### Template for the repo thread's milestone report

```text
Milestone and tested revision
Implemented behavior
Commands run and results
Verified with synthetic data
Verified on the S24 FE
Blocked, partial, or untested behavior
Privacy implications and unresolved decisions
Next smallest useful step
```

## 8. Decisions if the prototype hits a limit

| Finding | Next action |
| --- | --- |
| Safe pairing is unavailable | Keep the offline demo. Document the missing authentication capability. Evaluate a supported browser-based experience with the owner before changing the architecture. |
| Phone shows more history than the bridge | Identify thread discovery, pagination, identity, storage, and media gaps separately. Consider a user-selected, locally processed export only after verifying its contents and deduplication. Never infer RCS coverage from an SMS backup. |
| RCS sending fails or falls back unpredictably | Disable that send path and show the limitation. Keep Google Messages available on the phone for delivery. A read-only build does not meet the two-way goal. |
| Browser and Mac contend for the active session | Provide a visible paused state with manual recovery. Avoid automatic takeover loops. |
| Remote identifiers change | Pause ambiguous merges, retain prior history, and verify identity before reconciling. Do not guess based on message text. |
| A protocol update breaks sync | Keep cached history readable, pause unsafe sends, test an updated pinned adapter against fixtures, then repeat a small owner-approved live trial. |
| Credentials, private content, or a wrong-recipient send appear in testing | Stop live testing, contain the issue, document recovery, and add a regression test before resuming. Never place private evidence in an issue tracker. |

## 9. Free open-source release

The owner's plan is to keep the official project free forever. The upstream [mautrix-gmessages repository](https://github.com/mautrix/gmessages) uses AGPL-3.0 with [specific named exceptions](https://github.com/mautrix/gmessages/blob/main/LICENSE.exceptions). Do not rely on those exceptions. AGPL-3.0 is the proposed license for Relay as a whole, pending review of the actual pinned code and all redistributed dependencies. A separate executable does not automatically settle license obligations.

The [Open Source Initiative FAQ](https://opensource.org/faq) explains that others may sell open-source copies. If “never sold” also means forbidding third-party resale, resolve that conflict before publication. A resale prohibition would be incompatible with standard open-source terms and cannot simply be added to AGPL dependencies.

### Before making any repository public

- [ ] Confirm owner approval, project name, license, attribution, dependency notices, corresponding source and build instructions. Review the upstream service terms and describe Relay as independent of Google, Samsung, and Apple.
- [ ] Review the complete Git history, branches, fixtures, screenshots, logs, build outputs, issue templates, and CI artifacts for private data, signing identities, secrets, and personal device details. Use a clean publication repository if appropriate.
- [ ] Ship a README with compatibility, current limitations, setup, uninstall, protected storage, revocation, and account recovery. Include CONTRIBUTING, SECURITY, a privacy statement, a changelog, and synthetic screenshots.
- [ ] Establish a private vulnerability reporting route and prohibit raw session logs in bug reports. Keep CI credential-free for ordinary builds. Pin dependencies and document the transport upgrade test procedure.
- [ ] Offer a reproducible source build first. If distributing a Mac binary later, assess Apple Developer ID costs, sign the nested helper and app, follow [Apple notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/), verify a clean install, and provide checksums. Free software may still have distribution costs.
- [ ] Request separate owner approval before publishing source or releasing a binary. The personal version needs neither a public repository nor an operated backend.

## 10. Definition of done for the first repo thread

The thread should leave a working native demo, its bundled Go helper, deterministic fake conversations, passing or clearly diagnosed tests, a pinned-library assessment, and a concise README. It should explain how to run the app locally and which uncertainties still require a phone. It should leave personal accounts, phone settings, real messages, and publication untouched.

The next decision is whether to proceed with the specific pairing method identified by the feasibility review. A polished demo is useful evidence about the Mac app. Only a physical-device trial can establish what Relay can sync.
