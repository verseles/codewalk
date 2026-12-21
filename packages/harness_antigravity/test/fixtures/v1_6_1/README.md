Recorded from Antigravity CLI 1.6.1 (`agy acp`, ACP protocolVersion 1) on
Linux aarch64, 2026-12-21, signed in. Each `.jsonl` line is
`{"dir":"in"|"out","msg":<JSON-RPC message>}` in wire order, from the
client's point of view (`out` = sent to agy). Paths, the account tier and
other users' sessions were replaced or removed; base64 image data is elided.
`usage_both_groups.json` is `agy usage --json`; `usage_signed_out.txt` its
stderr when signed out or using an API key.
`agy_models.txt` is the stdout of `agy models`; its progress line is on stderr.
