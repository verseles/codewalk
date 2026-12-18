# Claude Code 2.1.322 — detached stream-json on Linux x86_64

These recordings use the installed CLI with an isolated configuration and
project. The subprocess holds its own FIFO open for stdin and appends stdout
to a file; the recorder can write requests and read replies independently.
The only model endpoint was a local, scripted Messages API.

| Scenario | Observation |
|---|---|
| `text` | Initialization, user replay, streamed deltas, result and command lifecycle. |
| `interrupt` | Interrupting a live stream produced an error result and a cancelled command. |
| `queue` | A second prompt queued behind the active stream; `cancel_async_message` cancelled a third before execution. |
| `approval-allow` | The original Bash input was returned as `updatedInput`; the command ran. |
| `approval-deny` | The denial message became a tool error; the command did not run. |
| `question` | `AskUserQuestion` returned the chosen answer passed in `updatedInput.answers`. |
| `plan` | `ExitPlanMode` asked for permission in plan mode. The mock sent `plan` in its input delta, but the permission request's `input` was `{}` and the approved result's `plan` was `null`. |
| `interrupt-pending` | `control_cancel_request` identifies the outstanding permission by request ID. |
| `initialize-pending` | A second `initialize` exposed the outstanding request in the response wrapper. |
| `resume` | A new detached process resumed the same session and acknowledged the same user UUID as completed without calling the mock again. |
| `controls` | Model, permission mode and context usage controls answered; an unknown subtype returned an error. |
| `write-edit` | Both tool results contained `structuredPatch`; the actual file was created and edited. |
| `todo` | The scripted `TodoWrite` call was rejected as disabled in this session. No successful todo update was observed. |
| `task` | Subagent output carried `parent_tool_use_id`; the CLI emitted `task_started`, `task_updated` and `task_notification`, then ran a follow-up turn. |
| `compact` | `/compact` emitted `compact_boundary` after an initial turn. |
| `goal` | `/goal` acknowledged the goal and emitted a `stop-hook-error` notification with the generic mock answer. Goal completion was not observed. |
| `error` | One mock HTTP 429 with `Retry-After` produced `api_retry`; the retried request succeeded. |

The captures show this CLI's stdio protocol and behavior with scripted
responses. They do not show a real account, a real-plan `rate_limit_event`,
a terminal session, real-model output or timing, SSH, or other operating
systems. The synthetic HTTP 429 is retry evidence only.

Recorded on an Ubuntu x86_64 machine with the same recorder and mock as the
2.1.350 captures. Every scenario produced the same kinds of messages as
2.1.350; this is the oldest version observed so far.

Each scenario was recorded together with its transcript tree under
`../transcripts-linux/`; see that directory's README.
