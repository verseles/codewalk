# Claude Code 2.1.350 — transcripts on Linux

The project transcript trees written by the 2.1.350 CLI during the same isolated runs
as `../scenarios-linux/`. Each `<scenario>/projects/<slug>/<session>.jsonl` is a
main session transcript and `<session>/subagents/agent-<id>.jsonl` is a subagent
transcript (with its `.meta.json` sidecar) for the `task` scenario.

Local paths are replaced by fixed placeholders: the config root by
`/recording/config`, the project by `/recording/project`, the home by
`/recording/home`, the temp root by `/recording/temp`, the project slug by
`-recording-project`, and Claude's task output directory by
`/recording/task-output/`. Protocol UUIDs, message IDs, tool-use IDs and request
IDs are kept so the transcript can be compared with the stream recording.
Everything else is byte-for-byte the CLI's output.

Every scenario except `controls`, which sends no prompt, has a
transcript. `task` has the main transcript plus
`subagents/agent-<id>.jsonl` and `agent-<id>.meta.json`; `compact` has two
files under the session directory.

2.1.350 also records `api-request-route`, `call-started`,
`file-history-snapshot` and `file-history-delta` lines, and its
`compact` scenario has a `subagents/model-calls/calls.jsonl.record`
side file in addition to the main transcript.

Entry types seen across the trees: `user`, `assistant`, `attachment`, `system`
(with `compact_boundary`, `api_error`, `local_command` and
`stop_hook_summary`), plus non-chain metadata lines such as `queue-operation`,
`last-prompt`, `file-history-snapshot`, `file-history-delta`, `atis-latch`,
`api-request-shape`, `api-request-blob`, `api-request`, `tools-used`,
`cost-state` and `mode`. The transcripts do not show a signed-in account, a
real model, terminal sessions, SSH or other operating systems.

Treat this capture as immutable; `SHA256SUMS` pins every file.
