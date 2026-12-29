Recorded from omp (Oh My Pi) 19.8.15, the plain `omp-linux-arm64` release
binary, on Linux aarch64, 2026-12-28, by `tool/omp/record_omp.py` with a
loopback fake model and a throwaway home. No account was used.

Each `.jsonl` line is `{"c":connection,"dir":"in"|"out"|"note","msg":...}` in
the order the client saw it: `out` was sent to omp, `in` came from it (raw
frames, `rpc_chunk` included) and `note` is what the recorder observed or did.
Unless a file says otherwise the command is `omp --mode rpc-ui`, detached, with
its input on a FIFO and its output in a file. `acp.jsonl` is JSON-RPC.

Changed after recording: host paths, ports and the host name; `systemPrompt`
is elided and `dumpTools` keeps only names; `available_commands_update` keeps
its first command except in `start.jsonl`; strings above 20 kB, long base64 and
the `committed-head` entry (system prompt and tool catalog, about 55 kB) are
elided. `session_file.jsonl` is a saved session file, not a conversation.
Prompts such as `script:bash` choose an answer of the fake model.
The home, the project inside it and everything omp could read were made for
the recording (`bwrap` hid the real home): omp also loads `AGENTS.md`, skills
and settings from each parent directory of a project, up to the home.
