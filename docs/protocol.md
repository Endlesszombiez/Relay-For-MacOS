# Local helper protocol v1

Relay launches one child from its own bundle. stdin and stdout carry one UTF-8 JSON object per line, at most 65,536 bytes excluding LF. Both output pipes are drained concurrently. The helper emits no diagnostic payloads and the app discards stderr. There is no socket or user-selectable live mode.

Every request has `v: 1`, a fresh string `id` (Swift uses UUIDs), and an `op`. The response echoes `id` with either `ok: true` and operation-specific fields or `ok: false` and a stable `error`. Malformed framing may lack an ID. Invalid or oversized responses retire the child. Version or capability mismatches prompt a rebuild. Each request has a four-second deadline. Cancellation retires the whole session and fails pending calls. The child exits on EOF.

| Operation | Additional request fields | Success fields |
| --- | --- | --- |
| handshake | Positive integer generation | capabilities including synthetic and all three operations below |
| threads.list | None | threads including latest preview, members, route and archive flag |
| history.page | thread and optional opaque cursor | items in ascending source order, optional next cursor |
| reply.simulate | thread and nonblank text up to 4,096 UTF-8 bytes | message with ID derived from the request ID |

Example input for the bundled helper

```json
{"v":1,"op":"handshake","id":"a","generation":1}
{"v":1,"op":"threads.list","id":"b"}
{"v":1,"op":"history.page","id":"c","thread":"trail"}
{"v":1,"op":"history.page","id":"d","thread":"trail","cursor":"older"}
```

A `message` event has `v`, `event`, `generation`, `seq` and `message` fields. It can precede a response. Sequence starts at 1 per process. Swift drops retired generations and duplicate sequences and rejects gaps. A thread's history merges events, page items and replies by opaque ID. Times are Unix milliseconds in UTC, with source order breaking ties. The helper sends an explicit `outgoing` Boolean. The native transcript never infers direction from a display name.

The Swift main actor updates a page and checkpoint together in memory. No cursor means only that the sample source is exhausted. Repeated cursors and empty continuations stop paging as partial. After unexpected EOF or timeout, recovery backs off with jitter for up to three attempts, then requires a manual reconnect. A stable 30-second connection resets the retry budget. Restart refreshes the selected conversation without rewinding its checkpoint. Replies are never retried automatically.
