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
