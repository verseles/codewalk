# Codex observed captures

Immutable native captures of the Codex app-server, versioned by Codex version
(`<codex-version>/<capture-name>/`). They are the Codex side of the G1 gate,
tracked by [#245](https://github.com/verseles/codewalk/issues/245) (V2-006).
The Claude Code side of G1 is a different work item
([#246](https://github.com/verseles/codewalk/issues/246), V2-007) and has no
capture in this directory.

**Boundary.** A capture here is *partial* evidence of one topology and one
server version. It never satisfies G1 on its own: G1 needs the full
`v2-plan.md` §13.1 scenario matrix observed against real Codex and Claude Code
sessions. Each capture states its own limits in its `README.md`.

**Rules.**

- A capture directory is immutable. Its `SHA256SUMS` covers its own files, and
  `provenance.json` records the source, the version, the topology and the
  capture time. Do not edit, reorder or regenerate them; a new observation is a
  new capture directory, not an edit.
- `README.md` states what was observed, what was not, and what the evidence
  does not prove. Keep that distinction when citing a capture.
- The captures are inputs for the gate work items and the live contract
  checks. They are not fixtures of a passing test: a test that reads them must
  assert the observation they record, not a generic shape.

**Publication.** These captures are versioned in this repository since
2026-10-21 (`250443e7`, `3981fb2b`). Their `publication` field and their
present-tense sentences describe the state at capture time, when the recording
was indeed local and uncommitted; the capture bytes are hash-pinned in the
acceptance record of #245 and are never edited after publication. See
`test/contract/fixtures/README.md` for the rule and the current state.

**Current captures.**

| Capture | Codex | Host | Feeds |
|---|---|---|---|
| `0.160.1/initialization-linux/` | 0.160.1 | Linux | #245 — native initialize/initialized and the owned-project query |
| `0.160.1/transport-upgrade-linux/` | 0.160.1 | Linux aarch64 | #245 — HTTP WebSocket-upgrade statuses per topology |
| `0.160.1/owned-thread-corrected-linux/` | 0.160.1 | Linux ARM64 | #245 — the corrected owned-thread lifecycle |
| `0.173.0/scenarios-linux/` | 0.173.0 | Linux aarch64 | #245 — every scenario the Dart adapter (ADR-072) is tested against |

## `scenarios-*`: recordings of the real server with a scripted model

`tool/codex/record_codex.py` runs the installed Codex app-server in its own
home, project and socket, with `tool/codex/scripted_model.py` in the model's
place. Every frame of every client is kept, one JSONL file per scenario:
`{"c": client, "d": ">" or "<", "m": frame}`. Only local paths and the host
name are replaced.

- **Proves:** the app-server's protocol: shapes, order, statuses, what a second
  client sees, what survives a lost connection, how a refusal answers.
- **Does not prove:** what a real model writes or how long it takes, the shared
  daemon's lifecycle, SSH, macOS or Windows. Quotas are refused, since no
  account is signed in.

To record another version, run the tool with that `codex` on `PATH` into
`<version>/scenarios-<os>/`; `tool/ci/test_v2_codex_recordings.py` checks every
such directory.
