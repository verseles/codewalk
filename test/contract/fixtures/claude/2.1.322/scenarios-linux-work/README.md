# Claude Code 2.1.322 — supplemental work and lifecycle capture

CLI 2.1.322 on Linux (isolated CLAUDE_CONFIG_DIR and project, only the
loopback scripted Messages API, `tool/claude/record_work_lifecycle.py`).

| Scenario | Observation |
|---|---|
| `usage` | Two turns: each result carries per-turn tokens and cumulative cost; `get_context_usage` answers with token limits. |
| `rate-limit` | HTTP 429 with rate-limit headers produced `api_retry` (`error: rate_limit`, `error_status: 429`); no `rate_limit_event` frame was emitted. |
| `todo-tools` | With `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`, `TaskCreate` returned the task and `TaskUpdate` completed it. |
| `rewind` | After Write and Edit changed `sample.txt`, `rewind_files` with the edit's user UUID answered `canRewind: true` and restored the file to `before`; both turns stayed in the transcript. |
| `stop-task` | A background `Task` emitted `task_started`/`task_updated`; `stop_task` on its task id produced `task_notification` stopped and completed the turn. |

This capture is separate from the pinned `scenarios-linux/` directory. It
does not show a real account, real-plan rate limits, or a terminal session.
Forking used to have a recording here; the package now forks by transforming
the transcript in Dart with no CLI process, so that flow is covered by unit
tests and the isolated live check (`tool/claude/check_work_lifecycle.py`).
