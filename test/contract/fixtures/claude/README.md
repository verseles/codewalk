# Claude Code observed captures

Native output from installed Claude Code versions, under
`<claude-version>/scenarios-<os>/` with the matching project transcripts under
`<claude-version>/transcripts-<os>/`. These captures support the Claude Code side
of G1 ([#246](https://github.com/verseles/codewalk/issues/246), V2-007). Each is
partial evidence: G1 also needs the real-session scenario matrix in
`v2-plan.md` §13.1.

| Capture | Host | Source |
|---|---|---|
| `2.1.322/scenarios-linux/`, `2.1.322/transcripts-linux/` | Linux x86_64 | Detached stream-json CLI with a scripted Messages API |
| `2.1.350/scenarios-linux/`, `2.1.350/transcripts-linux/` | Linux aarch64 | Detached stream-json CLI with a scripted Messages API |
| `*/scenarios-linux-work/`, `*/transcripts-linux-work/` | Both above | Supplemental isolated work and lifecycle capture |

Treat published capture directories as immutable. `SHA256SUMS` pins the
files; `provenance.json` records the CLI version, topology and time. Make a
new capture for a new observation. Each capture's README describes its
evidence and limits. A replay test should assert those observations, rather
than just check the fixture shape.

Run `python3 tool/claude/record_claude.py --out <new directory>` with the
intended `claude` on `PATH`. It uses a fresh configuration and a loopback mock,
and writes the matching transcript tree next to the stream directory (or to
`--transcripts-out`).
Each JSONL row has `{"c": connection, "d": ">" or "<", "m": message}`; `b`
identifies the second process in the resume scenario. Local paths and process
identifiers are replaced, while protocol UUIDs and request IDs are retained.
`tool/ci/test_v2_claude_recordings.py` checks integrity and redaction through
the same `make test-v2-tools` discovery as the Codex recordings.

`tool/claude/record_work_lifecycle.py` records the supplemental scenarios.
Both versions report per-turn tokens and cumulative cost, answer context
queries, stop a background agent, and run TaskCreate/TaskUpdate when
`CLAUDE_CODE_ENABLE_TODO_TOOLS=1`. The recorder verifies that `rewind_files`
restores the file edited after the selected user message. The HTTP 429 with
rate-limit headers emits `api_retry` with `error: rate_limit`; neither
version reports real-plan quota or emits a `rate_limit_event` with this mock.
Forking is a transcript transform in Dart (`claude_fork_transform.dart`), so
it has no CLI recording; it is exercised on these transcripts and by the
isolated live check (`tool/claude/check_work_lifecycle.py`).
