# harness_opencode

The production boundary exports the endpoint probe delivered by
[V2-040 / #272](https://github.com/verseles/codewalk/issues/272):
`OpenCodeEndpointProbe`, strict server-info parsing, the compatibility policy and
manual `RetryAfterHint` presentation. Features consume canonical core results;
wire DTOs remain at the adapter edge.

[V2-041 / #273](https://github.com/verseles/codewalk/issues/273) adds
`OpenCodePairing`: validated pairing inputs, single-use JSON redemption and
explicit, version-gated successor renewal. The bounded session reader below is
delivered separately; realtime hydration and full lifecycle remain work items.

The fixture-backed fake below is **VM-only test support**, delivered by
[V2-056A / #296](https://github.com/verseles/codewalk/issues/296). It is not
exported by `lib/harness_opencode.dart`.

## Run the checks

From `packages/harness_opencode`, with the Flutter SDK on `PATH`:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart format --output=none --set-exit-if-changed lib test
dart analyze --fatal-infos
dart test
```

The repository's `make v2-foundations` separately discovers and checks the v2
packages, architecture guards and explicit app entry point. `make check` checks
the retained root Flutter suite. No native OpenCode service, provider, model,
credentials or device is needed for this package's tests.

## Endpoint detection

An authenticated `GET /api/info` runs through the injected endpoint-scoped HTTP
transport, with a 20-second overall deadline and 64-KiB response limit. Validated
`ServerInfo` and service-error envelopes produce canonical assessments without
adopting server-published URLs, PID or ports. The limited legacy fallback checks
healthy OpenCode 1 JSON from `GET /global/health`; HTML success responses and
authentication failures never authorize profile creation.

The minimum is `2.0.20`; every valid stable `2.x` version at or above it is
compatible, with no separate tested window (#507). Complete SemVer syntax
is validated before build metadata is ignored for compatibility precedence.
Retry hints inform manual checks only: there is no automatic HTTP replay, and
delays beyond the one-day presentation budget stay deferred rather than clamped.
Cancellation fences stale results. Stream hydration remains with its owning
work item.

## Read-only session catalog and metadata

[V2-043A / #364](https://github.com/verseles/codewalk/issues/364) adds
`OpenCodeSessionReader`, which borrows an already-authenticated,
endpoint-scoped transport and a canonical `HarnessRef`:

- `listSessions(SessionQuery)` reads `GET /api/session`, preserving server order
  and returning immutable canonical `Page<SessionSummary>` results. The initial
  page uses descending order; continuations forward the server cursor without
  interpreting it. Returned continuation tokens belong to that reader instance.
- `readSession(SessionRef)` reads one matching session. Host, harness and native
  identity remain distinct; supplied native IDs follow the official `ses`
  prefix rather than assuming every ID has the generated `ses_` form.
- Reads default to 20 seconds, a 1-MiB collected-body cap and at most 200 items.
  These bound application-level work, not OS buffers or arbitrary asynchronous
  transport cleanup. Disposing the reader cancels its operations while leaving
  the borrowed transport and caller cancellation signal intact.
- Errors contain finite categories and HTTP status codes, not raw server
  messages, URLs, headers, bodies or stacks. Gateway failures are unavailable;
  HTTP 408 and total deadline expiry are timeouts. Reads are never retried
  automatically and do not mark a session viewed or resume execution.
- Project and active-only queries are explicitly unsupported in this producer.
  Ownership stays unknown, project/execution state stays absent, and the page
  has no invented snapshot boundary. Whitelisted native directory/project and
  fork annotations do not establish canonical project identity or turn a native
  message boundary into a timeline item.

The catalog is wired to the app's read-only Conversations list by
[V2-043B / #365](https://github.com/verseles/codewalk/issues/365). The history
producer below is not yet wired to a message screen. Streaming, sending and
lifecycle mutations retain their own criteria.
Tests replay an accepted 2.0.22 B metadata GET over authenticated loopback IO;
page and failure/race fixtures are explicitly source-shaped test data, not
additional native G1 recordings. Natural provider retry/quota remains pending.

## Read-only flat history

[V2-044A1 / #366](https://github.com/verseles/codewalk/issues/366) extends the
same reader with `readHistory(SessionRef, sourceVersion: ..., limit: ..., cursor:
..., cancellation: ...)`, returning an immutable `Page<TimelineItem>`:

- Supply the version observed for the authenticated endpoint; the reader checks
  the existing compatibility policy but does not probe or invent a version.
  One call reads `GET /api/session/{id}/message`. The first page requests ascending
  order; continuations send the native cursor without `order` or a type filter.
  Empty or short pages with a continuation remain pageable. History tokens bind
  the reader, complete session identity, version and limit, separately from the
  unchanged catalog tokens. Neither operation follows pages or retries itself.
- The native limit counts messages (50 by default, at most 200), while a message
  can expand into several timeline items. Server and block order are preserved;
  text and reasoning have independent ordinals, and tools retain their native
  call IDs within the full session/message identity. No turn ID, event ID,
  snapshot boundary or durable replay claim is invented. History generations
  are adapter bookkeeping, not live-stream generations or hydration barriers.
- User text, assistant text/reasoning/tools, synthetic/system notices and explicit
  idle outcomes use canonical types. Delivery stays unknown without evidence.
  `streamed` or `completed` timestamps can end provider text without ending a
  running tool or a turn; `finish` and history presence alone cannot. Only the
  verified `read` tool name is classified; other names remain `ToolKind.other`.
- Empty assistants without an error, retry metadata, future types and currently
  unsupported selection/skill/shell/compaction records remain explicit minimized
  `UnknownItem` markers. [V2-055A / #407](https://github.com/verseles/codewalk/issues/407):
  a native assistant error is typed like a live failure (see the execution
  projection) and attaches to the next `idle {outcome: "failed"}` row as its
  `TurnOutcome.error`. A user row, any other `idle` row, or a later assistant
  message without an error clears it. Known limit: an error on an older page than
  its `idle` row leaves that outcome with the generic failed marker. User file/context manifests and tool file
  outputs do not retain base64, URIs or names and cannot resolve content. Nothing
  fetches a referenced file or URL.
- Structured tool arguments redact a finite credential-key set, including
  `x-api-key`. Streaming argument fragments are omitted with an explicit
  `inputNotProjected` flag because incomplete JSON cannot safely use that policy.
  Provider state, arbitrary metadata, snapshots and error response bodies are
  omitted; only the known tool `truncated` boolean is retained. Conversation text
  and textual tool output are application content, not diagnostics; this is not
  a universal secret-removal guarantee.
- Reads retain the 20-second deadline and 1-MiB body limit; `readHistory` and
  `hydrateSession` halve the requested message count automatically down to `1`
  when a page hits `bodyTooLarge` or an aggregate projection budget
  (`OpenCodeHistoryBudgetException` / `OpenCodeSessionReadFailure.projectionBudget`).
  Oversized tool inputs and outputs are bounded via `bounded_structure.dart` to
  64 KiB JSON-escaped, 4,096 nodes and 128 output parts (retaining priority
  target keys first, redacting credentials against the full source text via
  `redactCredentialSlice`, flagging cut outputs with `OutputRef(truncated: true)`,
  and recording `inputTruncated` in provenance); oversized tool errors are
  bounded to 8 KiB via `openCodeToolErrorInfo` (`ErrorInfo.details`
  `messageTruncated`/`messageRedacted`), failed compaction errors are bounded
  the same way, and discarded streaming tool inputs are validated up to the
  32-MiB history ceiling. Plain user/assistant text stays capped at 256 KiB and
  aggregate page caps remain 128 assistant blocks per message, 2,000 projected
  items per page (`maxHistoryItems` may lower this), depth 16, 16,384 selected
  node visits, and 1 MiB of selected-content accounting (without charging
  internal `SourceProvenance.extra` maps). These are application guards, not an
  absolute process-memory or OS-buffer quota.

The official contract is pinned to OpenCode `05018b8862a8fc198ec9810aafd397c96bb7d86e`
(`2.0.22`, `packages/protocol/src/groups/message.ts` and
`packages/schema/src/session-message.ts`). Tests check A's four captured messages
against six semantic items, replay an actual B HTTP exchange over authenticated
loopback, and distinguish D/E observed subsets from source-shaped edge cases.
The A body retains its real continuation; it is not a newly captured HTTP wrapper.
No fixture/provenance is rewritten and no test establishes new G1, installed
device or MVP acceptance.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/history_projection_test.dart test/history_reader_test.dart test/session_reader_test.dart
```

## Session hydration snapshot

[V2-042A / #379](https://github.com/verseles/codewalk/issues/379) adds
`hydrateSession(SessionRef, hydrationGeneration: ..., readStart: ...,
sourceVersion: ..., historyLimit: 50, now: ..., cancellation: ...)` to the
reader. It reads one session's authoritative state and returns a Core
`SessionSnapshot` without applying it; the stream owner (V2-042B) starts the
hydration, applies the snapshot and then the buffered events.

- Reads run in order: `GET /api/session/active`, the session, its inbox, the
  newest history page (`order=desc`), pending permissions and pending forms.
  Reading the inbox before history means an input promoted between the two is
  found in history. Each collection keeps its own boundary with the caller's
  `readStart` and its read times; permissions and forms share Core's single
  interactions slot (earliest start, latest end).
- Any failed or rejected read fails the whole snapshot; empty lists are
  authoritative empty collections. Execution is `running` when the session is
  in the active map, otherwise `idle`, with the last outcome of the page.
- Each given direct child that the active map shows running becomes a running
  child `WorkItem` (owner the child, origin the parent, completion scope
  `child`) in a complete work collection with the active map's boundary. A
  parent goes idle while its background children still run, so its own
  execution says nothing about them (V2-046B / #405).
- The descending page is reversed by native message before projection, so the
  timeline is chronological and identical to `readHistory`; it is complete only
  without an older continuation. The continuation token records the direction,
  and `readHistory` follows asc or desc tokens (the cursor is sent without
  `order`, as the native API requires).
- Inbox rows, permissions and forms use the same builders as the live inbox
  and interaction producers. An inbox entry whose message is already in the
  history page is settled there and is neither pending nor admitted again — Core
  cannot tell, because history user delivery is unknown. A steer prompt not yet
  in history is admitted like the live `enqueued` event.

Tests cover the read order, mapping, boundaries, promotion, failures, and
hydration followed by live events without duplicate identities. A replay serves
capture B's recorded active, session, inbox and history reads (the ascending
body reversed, since no capture used `order=desc`), then its 38 stream frames
through `projectOpenCodeEvent`: four snapshot items grow to eight, with no
duplicates and no leftover pending input.

## Native event stream owner

[V2-042B / #380](https://github.com/verseles/codewalk/issues/380) exports
`OpenCodeStreamOwner(connection: ..., reader: ..., store: ..., harness: ...,
sourceVersion: ...)`, the single consumer of `GET /api/event` for one harness,
and `openCodeServerConnected`, the readiness predicate the injected
`RecoveringSseConnection` must use as `connectedWhen`.

- `watch(ref)` opens a session in the Core `SessionStore` and keeps it hydrated
  (refused beyond the store's capacity, whose LRU would evict a watched
  session); `unwatch` forgets it locally and never interrupts remote work.
- Each connection generation is released at once, and every watched session
  catches up by itself (#567): the shown one immediately, the others two at a
  time. A session holds its own frames only while it is first read (at most
  4,096, and 32 MiB for all), reduces them in order through
  `projectOpenCodeEvent` after its snapshot, and is published once, then.
  Positions use the generation as epoch and count every frame.
- A session whose read keeps failing for a passing cause is set aside and read
  again after 15, 30, 60 and 120 seconds, honoring `Retry-After` (#482).
- Reducer repair requests and rejected frames coalesce into one bounded
  re-hydration per session (reading `historyPageLimit = 20` messages by default,
  adaptively halved on body/projection budget overflow); routine child and
  manual refreshes coalesce through `_refresh` without consuming `watch.repairs`.
  Error repairs remain capped at 3 strikes per generation and reset after a
  30-second clean healthy hydration cooldown (`openCodeRepairCooldown`) or a
  clean settled turn without open tools. Overlapping partial tail re-hydrations
  preserve resident older prefixes, `nextHistoryCursor`, and untrimmed coverage
  (`openCodeReconcileTailSnapshot`), while disjoint tails with empty pending
  inputs replace stale windows cleanly; validated pre-hydration no-op
  `session.tool.input.delta`/`ended` frames are dropped without occupying
  `maxHeldFrames`. A session whose hydration keeps failing is set aside
  (`degraded`, `hydrationExhausted`) without holding the others back; a missing
  session is evicted (`OpenCodeSessionEvicted`). A disconnect abandons the
  generation, marks every watched session and reports `reconnecting`, or
  `authRequired`/`incompatible` when terminal; reconnecting is the transport's.
- With `observeChildren`, a watched session follows its direct children: those
  listed at each hydration, adopted on `session.created`, or still holding a
  request or running record on it, bounded by `maxChildren`. Their permission
  and execution frames reach the parent. A followed child's `session.deleted`
  re-reads the parent when the child held a request or record there, or while
  the parent's snapshot is still in flight (V2-046B / #405).
- Updates are `OpenCodeSessionUpdated` (state and reducer effects),
  `OpenCodeSessionEvicted` and `OpenCodeConnectionUpdated` with finite
  `OpenCodeStreamFailure` categories.

Hydration now also reads the session record's staged revert (absent is
`none`), and Core no longer keeps admission protection for input already
delivered live, so a complete history without it (a committed revert) drops it.

Tests drive the owner with a scripted connection and path-keyed reads through
the parent's done-when cases — drop mid-text and mid-tool (capture B), during a
pending approval (C), during a revert (D), an overflow disconnect and a restart
with `shutdown` (C) — asserting unique identities and no stuck running, plus the
gate, eviction, repair bounds, held frames, capacity and disconnect races.

## Message ids and one prompt

[V2-045A / #382](https://github.com/verseles/codewalk/issues/382) exports
`OpenCodeMessageIds`, `openCodeIdOrdinal` and `OpenCodePromptClient`, the first
child of sending (V2-045 / #280).

- `OpenCodeMessageIds.mint()` returns `msg_` ids in the official 2.0.22 shape
  (12 hex characters of `time * 0x1000 + counter`, 14 base62 characters).
  Revert compares ids as strings, so time is the local clock plus the largest
  observed server offset, and an id always sorts after every server id passed to
  `observe(id, created:, receivedAt:)` and after the previous mint. Only a
  sample whose id carries its `created` time adjusts the offset. Keep one
  instance per server.
- `OpenCodePromptClient.send(session:, commandId:, messageId:, draft:,
  delivery:)` posts one text prompt to `/api/session/{id}/prompt` with the
  caller's id and maps the single response: a 200 for this intent is admitted
  (never delivered or settled) with the inbox row hydration builds; a same-id
  replay whose text or delivery differs is `PromptIdentityOccupied`; 400, 401,
  403, 404, 409 and 429 are rejected from the status alone; a timeout, closed or
  lost connection, other status or unprovable 200 is uncertain and keeps the id
  and exact payload. Unverified versions and drafts with attachments, mentions,
  selection or metadata send nothing. It never mints, persists, retries or
  reads the inbox.

Tests replay every recorded `prompt-matrix.json` request byte-for-byte and
decode captured event ids (`created mod 2^36`).

[V2-045B / #383](https://github.com/verseles/codewalk/issues/383) splits
`send` into `prepare` (checks and the exact body, no network; an
`OpenCodePromptReady` or an `OpenCodePromptRefused` carrying the unavailable
attempt) and `post(ready)`, which sends exactly `ready.payload` once, so the
app's outbox can persist the body before anything reaches the wire.

[V2-045C / #384](https://github.com/verseles/codewalk/issues/384) adds
`OpenCodeSessionReader.locatePrompt(ref, messageId, sourceVersion:)`, the
reconciliation read for one native prompt id on 2.0.22: the inbox first, then
history newest first (`limit=200`, following the native cursor up to
`maxHistoryPages`), the order hydration uses, so an input promoted between the
reads is found in history. It returns `OpenCodePromptPending` (text and native
delivery), `OpenCodePromptPromoted`, `OpenCodePromptOccupied` (the id holds
another kind of record), `OpenCodePromptAbsent` or `OpenCodePromptIncomplete`.
History is in promotion order, so no id or time cutoff ends the scan, and a
2.0.22 page keeps a `next` cursor even at the end: a page shorter than its
limit ends history. Failed reads throw and never read as absence. The
uncaptured `GET .../message/{id}` route is not used.

[V2-045D / #385](https://github.com/verseles/codewalk/issues/385) adds
`OpenCodePromptClient.cancelInbox(session:, messageId:)` (`DELETE
/api/session/{id}/inbox/{msg}`) and `switchInboxDelivery(session:, messageId:,
delivery:)` (`PATCH` with `{delivery}`), each sent once on 2.0.22 and mapped from
the status alone, without reading a body: 204 is `OpenCodeInboxCompleted`,
400/401/403/404/409/429 are `OpenCodeInboxRefused` with a finite `ErrorInfo`,
other statuses and transport failures are `OpenCodeInboxUncertain`, and nothing
sent is `OpenCodeInboxNotSent`. A 204 is not proof: 2.0.22 also answers 204 for
a delivered or unknown id, and a 409 was observed for a delivered one, so the
caller decides the outcome with `locatePrompt`.

## Native text and reasoning event projection

[V2-044A2 / #368](https://github.com/verseles/codewalk/issues/368) exports
`projectOpenCodeTextReasoningEvent(value, current, sourceVersion: ..., position:
..., receivedAt: ...)`. This synchronous, pure function returns a canonical
`SessionEvent?`; the caller must project and reduce each observation against the
latest `SessionState`, rather than project a batch against an old state.

- The six `session.text.*` and `session.reasoning.*` started/delta/ended variants
  map to streaming items, field-specific deltas and completed full-value upserts.
  An authoritative end replaces the prefix and completes only that block.
  Missing-start deltas retain the Core's refetch behavior; starts for a resident
  item are skipped to preserve its prefix or history content.
- Item IDs match the history producer's full session/message/kind/ordinal
  identity. Live generations include the caller's stream ID and epoch and differ
  from history generations. Native event ID, creation scalar and durable aggregate
  sequence remain provenance, separate from caller order and receipt time; no
  turn, execution outcome, snapshot boundary or replay cursor is inferred.
- This producer verifies the `2.0.22` schema, including valid build metadata but
  excluding prereleases. It does not change endpoint compatibility policy.
  Unrelated types and valid foreign sessions return null. Malformed selected
  fields, unsupported versions, limits and resident item-kind collisions produce
  finite `OpenCodeTextProjectionException` categories without native error text.
  Opaque provider state, location and arbitrary metadata are never read or copied.
- IDs and caller identity strings are limited to 4 KiB UTF-8; selected text and
  each applicable open block are limited to 256 KiB, with Unicode scalar checks
  and atomic rejection rather than truncation. Project-then-reduce is essential
  to the cumulative bound. It runs before the Core's finite deduplication, so an
  otherwise over-limit duplicate may be rejected while preserving the prefix.
  These limits do not bound upstream decoding, OS buffers or total process memory.

The official schema pin remains OpenCode `05018b8862a8fc198ec9810aafd397c96bb7d86e`.
Offline A replay decodes its 27 actual frames, maps ten updates and compares three
completed content blocks with history. B retains its incomplete text after the
two recorded reconnect events; it supplies no replayed end. Caller positions and
receipt clocks are synthetic test inputs, while source-shaped edge cases are
labelled separately from observed captures. Fixtures and provenance are unchanged.
No new native observation, installed-device or MVP acceptance is established.
Live stream/hydration and chat wiring remain separate work items.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/text_reasoning_projection_test.dart test/text_reasoning_replay_test.dart \
  test/history_projection_test.dart test/fake_opencode_stream_test.dart test/public_surface_test.dart
```

## Native tool event projection

[V2-044A3 / #369](https://github.com/verseles/codewalk/issues/369) exports
`projectOpenCodeToolEvent(value, current, sourceVersion: ..., position: ...,
receivedAt: ...)`. Like the text/reasoning projector, it is synchronous and pure,
returns a canonical `SessionEvent?`, and must be applied project-then-reduce
against the latest `SessionState`.

- It covers the seven pinned `session.tool.*` phases. `input.started` creates a
  streaming `ToolCall` with the observed name and never erases a compatible
  resident prefix. `called` carries structured input; `success` and `failed`
  carry only their current terminal content. An aborted failure becomes
  interrupted, with an empty raw message and no retry inference.
- `input.delta`, `input.ended` and `progress` are validated and return null: raw
  argument fragments are never JSON-parsed or retained, and arbitrary progress
  metadata is omitted. Structured `called.input` and output use the same
  normalized 14-key credential redaction as history.
- Item IDs match history identity and live generations use the caller's stream
  epoch. A missing start, a mismatched observed name, or a resident item whose
  aggregate owner differs from the session or lacks a durable sequence returns a
  fixed `ResyncRequired`; history and prior-epoch rows are never adopted and no
  tool name is invented.
- Provider state, location, error message/status/response/body and file URI/name
  are never read. Files keep only MIME and an unavailable marker; terminal
  metadata keeps only the `truncated` flag. An empty error type is unsupported.
  Failures are finite `OpenCodeToolProjectionException` categories.
- Selected IDs, name, MIME and error type are limited to 4 KiB; discarded raw
  streaming argument strings (`input.delta`, `input.ended`) are validated for
  String type and UTF-16 surrogates up to the 16-MiB live transport ceiling
  without retention. Structured input and output are bounded via
  `bounded_structure.dart` to 64 KiB JSON-escaped (redacted against the full
  source text via `redactCredentialSlice`), depth 16, 4,096 nodes per field,
  and at most 128 output parts, marking client-cut outputs with
  `OutputRef(truncated: true)` and client-cut inputs with `inputTruncated` in
  provenance (preserved across post-`called` transitions); tool error messages
  are bounded to 8 KiB via `openCodeToolErrorInfo`. Depth > 16, non-finite
  numbers, unsupported types, and kept-prefix lone surrogates remain atomic
  rejections. These guards do not bound upstream decoding or process memory.

Offline A replay projects the 27 actual frames and yields four history-matching
content items. B captures verify that progress supplies no terminal content, that
aborted failures stay interrupted, and that reconnect keeps the completed tool and
incomplete text without replay. Fixtures and the schema pin are unchanged; no new
native, installed-device or MVP acceptance is established.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/tool_projection_test.dart test/tool_replay_test.dart
```

## Native execution lifecycle projection

[V2-044A4 / #370](https://github.com/verseles/codewalk/issues/370) exports
`projectOpenCodeExecutionEvent(value, current, sourceVersion: ..., position:
..., receivedAt: ...)`. It is synchronous and pure like its siblings, but returns
an unmodifiable `List<SessionEvent>` because one terminal frame updates both the
execution state and the timeline. Reduce the events in order against the latest
`SessionState`.

| Native event | Canonical result |
|---|---|
| `session.execution.started` | `ExecutionChanged(running)`, previous `lastOutcome` kept |
| `succeeded`, `failed`, `interrupted` (`user`, `superseded`, `inactivity`) | `ExecutionChanged(idle, lastOutcome)`, then `ItemUpserted(TurnOutcome)` |
| `interrupted` (`shutdown`) | `ExecutionChanged(interruptedPendingResume)` only, previous `lastOutcome` kept |
| `session.retry.scheduled` | `RetryScheduled`: `retrying` with the wait's deadline and error type, previous `lastOutcome` kept |

- The outcome item uses the official `evt_` → `msg_` message ID, so its ID,
  completed status and outcome kind equal the history `idle` row. Its generation
  is live and stream-scoped. The interrupt reason stays on the execution outcome
  only. A failure's typed error is on both the execution outcome and the item;
  the history attaches the turn's assistant error to the same `idle` row, so
  live and history items remain identical (all 4 captured failures).
- A shutdown records no idle marker because the server keeps the execution claim
  and resumes the same turn; no outcome is invented.
- `projectOpenCodeChildExecutionEvent(value, parent, child: ...)` projects a
  direct child's execution frames onto its parent's work as one parent-owned
  `WorkChanged`: `started` adds the child's running record (the same
  `openCodeRunningChild` item hydration builds) and every end, a shutdown too,
  removes it. The parent's execution is never touched, and an unchanged work
  list returns null. The stream owner calls it for children it already
  follows.
- [V2-046B / #405](https://github.com/verseles/codewalk/issues/405): a retry
  wait lasts until the next `session.step.started`, which returns the execution
  to `running` with its previous outcome, or until any execution frame above.
  `projectOpenCodeRetryEvent` sets the deadline to the earlier of `at` and the
  server's own delay (`at - created`) counted from arrival, never before
  arrival, so a device clock can shorten the wait but never lengthen it. The
  wait is not correlated with its step: the reducer's position order already
  drops a stale frame. `attempt`, `at`, `created` and the message ID stay in the
  provenance, and the error keeps only its type, with kind `unknown` and an
  empty message. A message ID
  without `msg_`, an attempt below 1, or `at`/`created` outside the epoch range
  is malformed.
- V2-055A: `openCodeErrorInfo(type, message)` types a failure by its exact
  2.0.22 `Session.StructuredError.type`; text, `status` and provider never pick
  the kind, and no retry is inferred. The message is read only when it is a
  string, redacted and bounded to 8 KiB UTF-8 on a code point by
  `openCodeRedactedText`; `details` carries `messageTruncated` or
  `messageRedacted` only when they apply. `status` and `response` are never
  read. An empty type is unsupported because Core requires a nonempty `rawType`.

  | 2.0.22 `type` | `ErrorKind` |
  |---|---|
  | `provider.auth` | `auth` |
  | `provider.rate-limit` | `rateLimit` |
  | `provider.quota` | `quota` |
  | `provider.content-filter` | `contentFilter` |
  | `provider.transport`, `provider.timeout` | `network` |
  | other `provider.*` (`internal`, `invalid-output`, `invalid-request`, `unsupported-operation`, `no-route`, `unknown`, `error`) | `provider` |
  | `compaction.failed`, `compaction.interrupted`, `compaction.unavailable` | `contextOverflow` |
  | `permission.rejected` | `permissionRejected` |
  | `tool.execution`, `tool.unknown`, `tool.input-json`, `tool.result-missing` | `toolFailure` |
  | `unknown` and any unrecognized type | `unknown` |
  | `aborted` | no error on the outcome item (an interruption, not an error) |

  Every typed error offers the one action `changeModel`. Only `provider.auth`
  and `provider.invalid-output` are captured; the other rows are
  schema-derived.
- Unrelated types and foreign sessions return an empty list. Malformed frames,
  unsupported versions, unknown interrupt reasons, IDs or error types over 4 KiB
  UTF-8, and a resident non-outcome item under the outcome ID raise finite
  `OpenCodeExecutionProjectionException` categories, atomically.
- The reference client's refetch triggers (tool parts still open at a terminal,
  session info not yet loaded) are not projected; the stream owner handles them.
  `session.status` and `session.idle` have no 2.0.22 publisher and stay
  unprojected; the active map is the hydrated running signal.

Replays cover offline A with the text and tool producers, and every execution
frame in the B–E captures: 36 terminal outcomes match their recorded `idle` rows,
3 shutdowns have none, and 4 failures expose no message or body. Fixtures and the
schema pin are unchanged; no new native, installed-device or MVP acceptance is
established.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/execution_projection_test.dart test/execution_replay_test.dart
```

## Native inbox projection

[V2-044A5 / #371](https://github.com/verseles/codewalk/issues/371) exports
`projectOpenCodeInboxEvent(value, current, sourceVersion: ..., position: ...,
receivedAt: ...)`. Like the execution producer, it is synchronous and pure and
returns an unmodifiable `List<SessionEvent>`: item upserts first, then a
level-set `PendingInputChanged` only when the pending collection changes.
Reduce the events in order against the latest `SessionState`.

| Native event | Canonical result |
|---|---|
| `enqueued`, user, `steer` | `UserInput` (pending status, `accepted`), the history context marker when files/agents/skills are attached, and a pending entry |
| `enqueued`, user `queue` or any synthetic | Pending entry only (a composer chip) |
| `enqueued`, compaction or move | Validated, not projected |
| `delivery.changed` | Pending delivery updated; a resident open `UserInput` follows it, and a queued user switched to `steer` is materialized |
| `delivered` | Resident open `UserInput` becomes `delivered`/completed; otherwise the pending entry is materialized as a delivered `UserInput` or a continuation `Notice` |
| `cancelled` | Pending entry removed; a resident open `UserInput` is marked `cancelled` in place |

- Native history orders user rows by delivery and never contains cancelled
  input, while Core keeps first-observed order and has no single-item removal.
  Keeping queued input pending until delivery therefore keeps live order and
  contents equal to history without moving or deleting rows. History records the
  delivered event's `created` time, kept in provenance as `nativeCreated`.
- Item IDs equal the history projection's (`user`, `notice` and the
  `user-context-manifest` marker). Live generations include the native event ID,
  so a cancelled-then-re-enqueued ID replaces its old row; updates keep the
  resident generation.
- Only `accepted`/`queued` rows are open. History rows (delivery unknown) and
  delivered rows never regress, and frames for inbox IDs unknown to `current`
  return an empty list; nothing is invented from an ID-only frame.
- A synthetic subagent report carries the bounded agent, description, reported
  outcome and related child. Attachment data, names, URIs, mention text,
  other metadata, move targets and frame location stay out of the projection. Text is capped
  at 256 KiB, IDs at 4 KiB, each context list at 1,024 entries and the context
  marker at 64 KiB, with finite `OpenCodeInboxProjectionException` categories.
- Known Core follow-up for V2-042 (#274): delivered live rows stay in Core's
  admission set, because native history rows never carry a known `delivered`
  state, so a later hydration whose window omits them re-arms
  `admissionMissingFromHistory`. The stream owner must settle that rule.

Replays cover offline A and every inbox frame in the B–E captures (48 enqueued,
40 delivered, 8 cancelled, 2 delivery changes): 38 delivered prompts match their
history rows and six recorded history lists match live order, including a queued
prompt delivered after later steer input. Fixtures and the schema pin are
unchanged; no new native, installed-device or MVP acceptance is established.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/inbox_projection_test.dart test/inbox_replay_test.dart
```

## Native step and usage projection

[V2-044A6 / #372](https://github.com/verseles/codewalk/issues/372) exports
`projectOpenCodeStepUsageEvent(value, current, sourceVersion: ..., position:
..., receivedAt: ...)`. Like its siblings it is synchronous and pure and returns
an unmodifiable `List<SessionEvent>` to reduce in order against the latest
`SessionState`.

| Native event | Canonical result |
|---|---|
| `session.step.started` | `StepChanged` naming the running step (message, start, model, agent); resident parts of that message restart their message context; ends a retry wait with `ExecutionChanged(running)` |
| `session.step.streamed` | Validated, nothing emitted |
| `session.step.ended` | One step `UsageObserved`; the message's resident parts are re-upserted with completion, tokens, cost and finish; the running step is cleared |
| `session.step.failed` | Step usage only when both cost and tokens are present; the error reaches the failed turn's outcome from `session.execution.failed`; resident parts get the completion time and the running step is cleared |
| `session.usage.updated` (ephemeral) | One cumulative session `UsageObserved` |

- Step usage follows Core's A convention: scope `turn`, partial, aggregation key
  `step:<assistantMessageID>`. Its ID is also `step:<assistantMessageID>`, so a
  restarted step's new reading replaces the old one and a late older reading
  never overwrites a newer one.
- `usage.updated` is the session's cumulative total: scope `session`,
  cumulative, aggregation key `session-total`, so each reading replaces the
  previous one. It must never be added to step readings; the session total can
  legitimately exceed the sum of resident steps (earlier or non-client steps).
- Costs carry currency `USD` from the pinned `Money.USD` brand. Observed zeros
  stay zeros, absent values stay absent; negative amounts are unsupported.
  `observedAt` is the native `created` time.
- The ephemeral event must not carry a `durable` block; step events require
  durable version 1. `started` emits no selection: a step model is not a session
  selection, and execution lifecycle belongs to the execution producer.
- Error `message`, `status` and `response` and the frame location are never
  read; provider state, snapshots, file paths, `rawFinish`, model and agent are
  validated but never copied. No live `empty` marker is projected, because step frames
  carry no content evidence.

Replays cover root A and units B–E (56 started, 51 streamed, 44 ended, 11
failed, 51 usage updates): all 11 failed steps emit no item, and their history
assistant rows carry the same error type and project no marker,
and 47 cumulative readings equal the sum of the projected step usage; the other
four belong to restart captures whose earlier steps precede the recorded log.
Fixtures and the schema pin are unchanged; no new native or MVP acceptance is
established.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/step_usage_projection_test.dart test/step_usage_replay_test.dart
```

## Native permission and form interaction projection

[V2-044A7 / #373](https://github.com/verseles/codewalk/issues/373) exports
`projectOpenCodeInteractionEvent(value, current, sourceVersion: ..., position:
..., receivedAt: ...)`. It is synchronous and pure and returns one
`SessionEvent` or `null` (unrelated types, foreign sessions and an ask already
resident under the same identity).

| Native event (ephemeral) | Canonical result |
|---|---|
| `permission.asked` | `InteractionOpened` permission request with native choices |
| `permission.replied` | `InteractionResolved` with an unknown origin and `ApprovalResponse(reply)` |
| `form.created` | `InteractionOpened` form request with a `FormSpec` |
| `form.replied` | `InteractionResolved` with an unknown origin and no answers |
| `form.cancelled` | `InteractionResolved` as `cancelled` |

- Interaction IDs are the native `per…`/`frm_` IDs. Choices use the native reply
  literals as ID and label: `once` (request scope); `always` only when the ask
  carries `save` patterns, persisted per project and shown as the scope preview
  (without patterns the server treats it like `once`); and `reject`, which
  settles every pending request of the session and accepts a note through the
  reply route. `autoApprovable` is eligibility only; policy belongs to the reply
  flow (V2-047A). The subject carries the action, resources and tool source.
- The event never says who replied, so replies resolve with
  `unknown('replyOriginUnobserved')`. Resolutions are not gated on residency, so
  Core tombstones the identity even when the ask preceded the stream.
- Forms owned by the `"global"` sentinel get a `GlobalOwner` for this harness;
  the event carrier stays the session. Native string fields with options remain
  `string` fields because native answers are plain strings; `when` conditions map
  to `EqualsCondition`/`NotEqualsCondition` (all must hold), with multiselect
  membership from Core. A future field type stays an unknown, unanswerable kind
  without copied content.
- Request messages, native metadata, form answers and the frame location are
  never copied (flags in provenance). A `durable` block on these ephemeral events
  is malformed; strings are capped at 4 KiB, lists at 4,096 entries and copied
  manifests at 64 KiB, with finite `OpenCodeInteractionProjectionException`
  categories.

Replays cover every interaction frame in captures C and D (35 asks, 31 replies,
6 forms, 3 form replies, 4 cancellations): 41 opens, 37 settled in the log, 4
still pending when the log ends, and one resolution settling an ask from before
the log. No `"global"` form is captured, so that path is source-shaped only.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/interaction_projection_test.dart test/interaction_replay_test.dart
```

## Native revert projection

[V2-044A8 / #374](https://github.com/verseles/codewalk/issues/374) exports
`projectOpenCodeRevertEvent(value, current, sourceVersion: ..., position: ...,
receivedAt: ...)`. It is synchronous and pure and returns an unmodifiable list
to reduce in order against the latest state, empty for unrelated types and
foreign sessions.

| Native event (durable) | Canonical result |
|---|---|
| `session.revert.staged` | `RevertChanged(staged)` with the boundary item and a file summary |
| `session.revert.cleared` | `RevertChanged(cleared)` |
| `session.revert.committed` | `RevertChanged(committed)`, then `ItemsRemoved` and/or `PendingInputChanged` when proven, else one `ResyncRequired` |

- The server nulls its revert on both `cleared` and `committed`; the canonical
  state keeps the terminal kind, so only `staged` means a pending revert. `none`
  is left to a future hydration of an absent revert.
- The boundary is the first resident timeline item of the native message,
  recovered from the `[storageKey, messageId, kind, …]` item IDs every sibling
  producer shares; it is null when that message is not resident.
- A commit deletes the boundary message and everything after it, plus inbox
  entries enqueued from it on. The producer removes from the boundary item only
  when every resident item decodes, the first item ordering at or after the
  boundary is the boundary itself and no later item orders before it; pending
  entries keep native IDs ordering before the boundary, like the reference
  client. Otherwise one `ResyncRequired` (`revertMembershipUnproven`,
  `revertBoundaryMissing`, `revertOrderMismatch` or `revertPendingUnproven`,
  timeline first) replaces the unproven mutation. Unlike the reference client,
  a boundary that is not resident never removes from a later message.
- File diffs keep path, status and counts; patches carry workspace contents
  and are type-checked only (`patchNotProjected`). Snapshot and legacy part IDs
  are validated and not copied, and the frame location is never read. IDs and
  paths are capped at 4 KiB, files at 4,096 entries and details at 64 KiB, with
  finite `OpenCodeRevertProjectionException` categories.

The capture D replay feeds every frame of `d/revert-file-effects.json` through
all producers: three stages (one file, none, one file), two clears and a commit
on the admitted steer prompt, ending with an empty timeline and pending set that
match the recorded post-commit history and inbox reads. A boundary message with
several resident items and pending input ordered across the boundary are
source-shaped only.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/revert_projection_test.dart test/revert_replay_test.dart
```

## Native session lifecycle projection

[V2-044A9 / #376](https://github.com/verseles/codewalk/issues/376) exports
`projectOpenCodeSessionLifecycleEvent(value, current, sourceVersion: ...,
position: ..., receivedAt: ...)`. It is synchronous and pure and returns an
unmodifiable list to reduce in order, empty for unrelated types and other
sessions — including a child created under the current session, whose
discovery belongs to the stream owner (#274).

| Native event (durable) | Canonical result |
|---|---|
| `session.created` (v1) | `SessionInfoChanged` equal to the HTTP session record's info |
| `session.renamed` (v1) | `SessionInfoChanged` with only the title replaced, or `ResyncRequired('sessionInfoUnproven')` without resident info |
| `session.deleted` (v2) | `ResyncRequired('sessionDeleted')` |
| `session.agent.selected` (v1) | `SelectionChanged` with only the agent replaced |
| `session.model.selected` (v1) | `SelectionChanged` with only the model reference replaced |

- `created` copies the title (`''` when absent), parent lineage, native project
  and directory, with unknown ownership — the same subset as
  `projectOpenCodeSession`. Slug, server version, subpath, agent, model, host
  metadata, permissions and workspace are type-checked and never copied, and the
  frame location is never read.
- Core has no session-removal event. A deletion requests a fresh read, which
  observes the deleted session authoritatively; evicting it is the stream
  owner's job. A rename never invents info it cannot see.
- Explicit JSON `null` in optional fields is malformed (the schema omits absent
  keys). IDs and paths are capped at 4 KiB and titles at 256 KiB, with finite
  `OpenCodeSessionLifecycleProjectionException` categories.

Replays over the tracked 2.0.22 captures project 38 creations, 10 renames
without resident info and 5 deletions; every one of the 24 recorded
`GET /api/session/{id}` reads of a created session equals the event-built info,
and capture E's two renames over the created record match each later read.
Eleven renames wrapped in `web-managed-restart` operations are outside the
shared event-list walker.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/session_lifecycle_projection_test.dart test/session_lifecycle_replay_test.dart
```

## Native instruction and synthetic notices

[V2-044A10 / #377](https://github.com/verseles/codewalk/issues/377) exports
`projectOpenCodeNoticeEvent(value, current, sourceVersion: ..., position: ...,
receivedAt: ...)`. It is synchronous and pure and returns an unmodifiable list
with at most one `ItemUpserted`.

| Native event (durable) | Canonical result |
|---|---|
| `session.instructions.updated` (v2) with `text` | `Notice` (`system`) |
| `session.instructions.updated` without `text` | nothing (baseline or empty rendering) |
| `session.synthetic` (v1) | `Notice` (`continuation`) |

- The server derives the transcript message ID from the event ID (`evt_` →
  `msg_`), so the notice ID equals the history `system`/`synthetic` row's ID.
  A resident item of another kind under that ID fails with `itemKindMismatch`.
- Synthetic subagent reports use the same projection as inbox and history.
  Other metadata, descriptions, instruction sources and hashes stay out of
  the notice. Text is capped at 256 KiB
  and source lists at 4,096 entries, with finite
  `OpenCodeNoticeProjectionException` categories.

All 32 captured instruction updates are text-free baselines and project
nothing; no synthetic event is captured, so the notice paths are source-shaped.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/notice_projection_test.dart
```

## Native event projection entry point

[V2-044A11 / #378](https://github.com/verseles/codewalk/issues/378) exports
`projectOpenCodeEvent(value, current, sourceVersion: ..., position: ...,
receivedAt: ...)`, the single seam the stream owner (#274) calls for every
2.0.22 frame. It is synchronous and pure and returns an unmodifiable list.

- An exact type table routes 42 native types to eleven producers: the nine
  above, the retry projection of the execution section and the shell
  projection; the producer's result and its finite exception pass through
  unchanged.
- Any other frame is a no-op unless its `data.sessionID` names this session:
  session-free frames such as `server.connected`, other sessions, plugin
  `rpc.*` and UI `tui.*` commands, and unprojected `*.delta` content streams
  (which would flood the 32-entry diagnostics) return nothing.
- The remaining frames become one `UnknownEvent` whose raw value is only
  `{disposition: unprojected | unrecognized}`; provenance keeps the native type
  and a valid `evt_` ID. Known types without a producer yet — compaction,
  skill, move, fork, metadata,
  permissions, views, durable-log-only records — stay `unprojected` instead of
  being half-mapped.
- Own failures are `OpenCodeEventProjectionException` (`malformed`,
  `unsupportedVersion` for an in-session unknown, `limitExceeded` for a type
  over 4,096 code units).

The capture replay routes all 917 frames the shared walker reaches: 716 yield
events, 175 are producer no-ops (validated phases, text-free instruction
updates, other sessions) and 26 are `server.connected`; none becomes a
diagnostic, and each routed result equals calling its producer directly.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/event_projection_test.dart
```

## Pairing

`OpenCodePairing` receives an endpoint-specific transport factory. A `null`
credential selects anonymous redemption; a non-null credential is used only for
the chosen endpoint's Basic-auth requests, with fixed username `opencode`.

- Official HTTP(S) connect links and the private `codewalk://pair?url=...`
  wrapper are parsed without traffic. UI confirmation is required before
  redemption, and profile repair binds the exact endpoint and prefix.
- `GET /auth/connect/{code}` uses `Accept: application/json`, rejects redirects
  and non-JSON results, and is never automatically replayed. Uncertain outcomes
  require a fresh challenge. A received token can instead be reverified without
  consuming that challenge again.
- The received token is verified through `/api/info`. Declared epoch expiry is
  interpreted only for the source-verified `2.0.21`/`2.0.22` token format; this is
  advisory metadata, not client-side signature validation or JWT processing.
- Manual renewal checks the connected `2.0.22` version before authenticated
  `POST /api/pair`, then redeems and verifies its successor. Captured evidence
  establishes that both the old and new tokens remain accepted.

The app stores one versioned active credential record in its secure vault and
uses expected-value/readback reconciliation for replacement. Authentication
refusal does not erase profiles or credentials. A retained V2-040 password is
read only when the active record is absent, never when it is unreadable/future.

Focused adapter checks run `dart test test/pairing_client_test.dart`. The app's
`test/v2/pairing/live_pairing_test.dart` is explicitly opt-in; it requires an
approved isolated server and a launcher coordinating private password rotation
at `CODEWALK_PAIRING_QA_ROTATE`. Merely setting its environment variables does
not start or rotate a server. The recorded ARM64 OpenCode `2.0.22` runs exercised
production Dart code with in-memory storage backends and no provider turns;
they do not certify installed cameras, keychains, OS handlers or MVP acceptance.

## Test support

| File | Responsibility |
| --- | --- |
| `test/support/fixture_replay.dart` | Immutable captured exchanges, strict request matching and finite scenario catalog. |
| `test/support/fake_auth.dart` | Explicitly synthetic Basic credentials, single-use pairing and a manual five-minute pairing clock. |
| `test/support/fake_opencode_server.dart` | Disposable IPv4 loopback HTTP/SSE server, response gates, fault controls and asynchronous teardown. |
| `test/fake_opencode_server_test.dart` | Real-transport HTTP replay, auth, matching, fault boundaries and teardown. |
| `test/fake_opencode_stream_test.dart` | Accepted SSE events, interaction identities, targeted EOF and reconnect hydration. |

Import support directly from tests. `OpenCodeFixtures()` locates the accepted
capture directory by walking upward from the current directory; an explicit
`Directory` can instead be supplied as `root`.

### Finite scenario catalog

| Factory | Accepted evidence and script |
| --- | --- |
| `observedA()` | A's `events.sse`, already reserialized after redaction. Info/auth/pairing are available alongside every scenario. |
| `admission()` | B create calls 0–2 followed by prompt calls 0–9: same-ID replay, cross-session conflict, distinct-ID admission and correlated session/inbox/history reads. |
| `lostCreate()` | B create calls 5–7: admitted create, authoritative lookup and same-ID replay. |
| `reconnect()` | All 13 B disconnect/reconnect HTTP calls; separately recorded `partialStream` and `reconnectedStream` SSE epochs. |
| `permissionOnce()`, `formReply()`, `formDismiss()` | C's guarded native permission/form exchanges and the matching observed interaction events. |

Calls must match the next recorded exchange, including method, path, decoded
query multiplicity, JSON structure and numeric types. JSON object/query key
order is irrelevant. A nonempty JSON `null` body differs from no entity;
zero-byte bodies carry no JSON entity. Extra, repeated or out-of-order calls
return an explicitly synthetic `409` without advancing the script or an armed
fault. Info and auth routes are independent of the exchange cursor.

Responses preserve captured IDs, envelopes, timestamps, native statuses and
empty `204` bodies. In particular, `/api/info` retains the **captured** URLs and
PID: connect to `server.endpoint`, not the URLs in that payload.

### Start and close a server

```dart
final fixtures = OpenCodeFixtures();
final server = await FakeOpenCodeServer.start(
  fixtures: fixtures,
  scenario: fixtures.lostCreate(),
);
final transport = IoEndpointHttpTransport(
  endpoint: server.endpoint,
  headers: (_) => {'Authorization': server.auth.authorization()},
);
try {
  // Send the scenario's captured exchanges through this real HTTP transport.
  // See test/fake_opencode_server_test.dart for complete runnable examples.
} finally {
  try {
    await server.close();
  } finally {
    transport.close();
  }
}
```

The snippet uses `codewalk_net/codewalk_net_io.dart` and the two local support
libraries `fixture_replay.dart` and `fake_opencode_server.dart`.

Credentials are unmistakably `fake-test-*` and scoped to the listening server.
HTTP Basic uses username `opencode`; bootstrap or issued token occupies the
password position. `[REDACTED]` never authenticates. `POST /api/pair` returns a
synthetic code; unauthenticated `GET /auth/connect/<code>` redeems it once.
`server.auth.advance(...)` moves the explicit clock; codes expire at exactly
five minutes. Renewal keeps the predecessor token accepted. No real-time token
expiration is simulated or claimed.

### Fault and SSE controls

- `failNextExchange()` returns one synthetic `503` before admission. The
  matching exchange remains available for retry; mismatches do not consume the
  fault.
- `holdNextExchange()` returns a `ResponseGate`. Await `gate.admitted` before
  reconciliation: `true` means the cursor already advanced; `false` means
  teardown cancelled an unused gate. `release()` sends the captured response;
  `drop()` destroys that response's socket without erasing admission.
- Opening `/api/event` consumes the next explicitly recorded connection epoch.
  A synthetic `: fake-test-ready` comment flushes headers without publishing a
  native event. Consume the client stream concurrently with
  `server.streams[index].emitNext()` or `emitRemaining()`.
- `finish()` ends only the selected connection with complete-frame EOF. A
  reconnect uses its separately recorded epoch; `Last-Event-ID` never replays
  missed events. B's disconnected hydration is supplied by its HTTP script.
- `close()` is asynchronous and idempotent, releases response gates, closes
  owned sockets and waits for tracked operations. Unexpected asynchronous
  errors remain visible through `assertHealthy()` and teardown.

Defaults cap each request body at 64 KiB and scenario requests at 256.
Malformed JSON, body-limit and request-limit failures are labelled synthetic
`400`, `413` and `429` responses. Observations store only outcome kind and
exchange index, excluding paths, headers, credentials and request bodies.

## Permission replies

[V2-047A1 / #388](https://github.com/verseles/codewalk/issues/388) adds
`OpenCodePermissionReplyClient`, a caller-invoked harness-only producer with no
responder loop, mode state, UI or persistence. `reply` validates a canonical
`InteractionRequest` plus `ApprovalResponse` with existing Core
`validateResponse` and sends at most one version-gated 2.0.22 `POST`
`/api/session/{id}/permission/{requestId}/reply` with `{decision, message?}`;
`approveOnce` derives only the eligible native `once` with no note. A null note
omits `message`; empty, whitespace and Unicode notes are preserved verbatim per
native truthiness (empty declines, spaces carry feedback) under a local 64 KiB
UTF-8 bound. A 204 is a receipt, never settlement; 404 is this attempt's
generic rejection without origin inference; other statuses, loss and timeout
stay uncertain and are never replayed. Error bodies are never read and note
text never enters diagnostics.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/permission_reply_client_test.dart test/interaction_projection_test.dart test/interaction_replay_test.dart
```

## Session lifecycle commands

[V2-043F / #394](https://github.com/verseles/codewalk/issues/394) adds
`OpenCodeSessionLifecycleClient`, a harness-only producer for the official
2.0.22 session lifecycle commands. One client carries the five commands,
because they share the transport, the connected version, the deadline, the
body bound, the ownership assertion, the command and receipt construction and
one status vocabulary.

- `create` sends `POST /api/session` with `location.directory` always in the
  body (the endpoint ignores the directory header on this route and falls
  back to the server process directory), plus the optional caller identifier
  and title. The client never mints an identifier: without one the key is
  omitted and the endpoint mints it.
- `rename` sends `PATCH /api/session/{id}` with `{title}`.
- `delete` sends `DELETE /api/session/{id}` with no body. The endpoint
  interrupts the execution and deletes the children; the receipt does not
  prove that the cascade settled.
- `fork` sends `POST /api/session/{id}/fork` with the optional `before`
  boundary. The endpoint answers with a new root session.
- `markViewed` sends `POST /api/session/{id}/view` with `{idle}`, the
  observed idle transition.

Only a connected version of exactly `2.0.22` receives a command; anything
else answers `unavailable('unverifiedVersion')` and nothing is sent. A refusal
is known from the status alone and the native body is never read, because its
messages echo identifiers and paths: `400` is a protocol refusal, `401` and
`403` an authentication refusal, `404` a missing session where the contract
guarantees it and a neutral not-found elsewhere, `429` a rate limit, and any
other status stays uncertain. Each command also accepts only its own
contract status: `200` for the create and the fork, `204` for the rename, the
delete and the mark-viewed. A create with the caller's identifier
that answers with another session is refused as `SessionIdentityOccupied`,
because the endpoint returns the session that identifier already owns and
ignores the changed fields.

The receipt admits the exchange and never proves the effect: the effect is
server-side and is observed later by the endpoint's stream or by an
authoritative re-read. The client never retries, replays, persists or updates
the catalog, and it does not authorize anything: the capability guard owns
that decision.

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/session_lifecycle_client_test.dart
```

## Session model and agent selection

[V2-054A / #406](https://github.com/verseles/codewalk/issues/406) reads,
follows and switches the model and agent of one OpenCode 2.0.22 session. The
session record is the authority; the location catalogs only say what can be
picked.

- `projectOpenCodeSelection` reads the record's `model` reference (`id`,
  `providerID`, optional `variant`) and `agent`; hydration carries it, and
  `OpenCodeSessionReader.readSelection(ref)` reads it alone with one
  `GET /api/session/{id}`. An absent field stays null, leaving the server
  default in force.
- `readModels(directory)` and `readAgents(directory)` read
  `GET /api/model` and `GET /api/agent` with `location[directory]`, and the
  answer must name the same location. Only enabled models are offered, each
  with its variant ids; a variant's settings are never copied, because they
  may carry provider credentials. Only primary or all-mode agents that are not
  hidden are offered. The catalogs have their own 8-MiB body bound (an
  observed list of every provider model is about 178 KB); other reads keep the
  1-MiB default.
- `session.model.selected` and `session.agent.selected` (durable v1) become
  `SelectionChanged` with only that half of the resident selection replaced; a
  model reference without a variant clears the variant, and `previous` is
  validated and not copied.
- `OpenCodeSessionLifecycleClient.selectModel` and `selectAgent` send one
  `POST /api/session/{id}/model` with `{model}` or `/agent` with `{agent}`.
  `204` is accepted, `400`, `401`, `403`, `404` and `429` are refused from the
  status alone, and anything else, a timeout or a lost connection is
  uncertain. The client never retries; the app settles an uncertain switch by
  one `readSelection`.
- A prompt draft never carries a selection: the switch is a separate command
  that the app settles before the next send.

The switch routes and events are contract-derived: no 2.0.22 capture holds
one yet ([#425](https://github.com/verseles/codewalk/issues/425)).

Focused checks from this package:

```sh
export PATH="$HOME/flutter/bin:$PATH"
dart analyze --fatal-infos
dart test test/session_selection_test.dart test/session_hydration_test.dart
```

## Provenance and limits

Fixtures remain under
`test/contract/fixtures/opencode/2.0.22/` in the repository root. A/B/C were
accepted by #240/#241/#242 and their offline validators. Their provenance and
hash records remain authoritative; this utility does not rewrite them.
The versioned official contract anchor is OpenCode 2.0.21, while these captures
observed CLI 2.0.22 on Linux. This is not multiversion compatibility evidence.

The fake is a finite replay utility, not a general native state engine or
working client adapter. Manual publication/EOF and reserialized SSE do not
prove original timing, chunking or TCP-reset behavior. Full negative corpus,
adapter integration, drift guards and legacy mock retirement belong to #297
and the owning consumer Issues. Production behavior, real-host/manual tests,
platform builds and distribution acceptance remain separate evidence.
