#!/usr/bin/env python3
"""A stand-in for the installed Claude Code CLI for tests and CI.

It speaks the observed stream-json protocol over stdin/stdout, writes a small
transcript under $CLAUDE_CONFIG_DIR/projects, and never touches the real
~/.claude or network. Python standard library only.
"""

from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import select
import sys
import tempfile
import time
import uuid


DEFAULT_VERSION = "2.1.350"
EFFORTS = ("low", "medium", "high", "xhigh", "max")

MODELS = [
    ("default", "claude-opus-5-5", "Default (recommended)"),
    ("opus", "claude-opus-5-5", "Opus"),
    ("fable", "claude-fable-5-2", "Fable"),
    ("sonnet", "claude-sonnet-5-5", "Sonnet"),
    ("haiku", "claude-haiku-5-5", "Haiku"),
]

COMMANDS = [
    ("compact", "Free up context by summarizing the conversation so far"),
    ("clear", "Start a new session with empty context"),
    ("goal", "Set a goal and keep working until it is met"),
    ("usage", "Show session cost and plan usage"),
    ("context", "Show current context usage"),
    ("model", "Set the AI model"),
    ("config", "Set a setting by key"),
]

AGENTS = [
    ("claude", "Catch-all for any task"),
    ("Explore", "Read-only search agent"),
    ("general-purpose", "General-purpose agent"),
    ("Plan", "Software architect agent"),
    ("statusline-setup", "Configure the status line"),
]

CAPABILITIES = [
    "ui_surface_v1",
    "mcp_call_result_not_for_model_v1",
    "mcp_call_soft_error_result_v1",
    "mcp_call_check_permissions_v1",
    "get_usage_detached_v1",
    "side_question_message_v1",
    "rewind_replaces_restart_v1",
]

TOOLS = [
    "Task",
    "AskUserQuestion",
    "Bash",
    "Edit",
    "EnterPlanMode",
    "ExitPlanMode",
    "Read",
    "Write",
]


def new_id() -> str:
    return str(uuid.uuid4())


def now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def version() -> str:
    return os.environ.get("FAKE_CLAUDE_VERSION") or DEFAULT_VERSION


def emit(frame: dict) -> None:
    sys.stdout.write(
        json.dumps(frame, ensure_ascii=False, separators=(",", ":")) + "\n"
    )
    sys.stdout.flush()


def fail_parse(line: str, error: Exception) -> None:
    sys.stderr.write(
        f"Error parsing streaming input line as JSON: {line[:200]!r}: {error}\n"
    )
    sys.stderr.flush()
    raise SystemExit(1)


def auth_status() -> int:
    raw = os.environ.get("FAKE_CLAUDE_LOGGED_IN", "1").strip().lower()
    logged = raw not in ("0", "false", "no", "off", "")
    payload = {
        "loggedIn": logged,
        "authMethod": (os.environ.get("FAKE_CLAUDE_AUTH_METHOD") or "claude.ai")
        if logged
        else None,
        "apiProvider": (os.environ.get("FAKE_CLAUDE_API_PROVIDER") or "firstParty")
        if logged
        else None,
    }
    if logged:
        # Must be dropped by the probe; tests assert it never appears there.
        payload["email"] = "private@example.invalid"
        payload["organizationName"] = "Private Organization"
    emit(payload)
    return 0


def agents_output(show_all: bool = False) -> int:
    path = os.environ.get("FAKE_CLAUDE_AGENTS_FILE")
    if show_all:
        path = os.environ.get("FAKE_CLAUDE_AGENTS_ALL_FILE") or path
    if not path:
        emit([])
        return 0
    p = Path(path)
    if not p.is_file():
        sys.stderr.write(f"agents file not found: {path}\n")
        return 1
    text = p.read_text(encoding="utf-8")
    sys.stdout.write(text)
    if not text.endswith("\n"):
        sys.stdout.write("\n")
    sys.stdout.flush()
    return 0


def parse_stream_args(args: list[str]) -> dict:
    opts = {
        "print": False,
        "input_format": "stream-json",
        "output_format": "stream-json",
        "permission_mode": "default",
        "session_id": None,
        "resume": None,
        "resume_at": None,
        "model": None,
        "effort": None,
        "agent": None,
    }
    i = 0
    while i < len(args):
        arg = args[i]
        if arg in ("-p", "--print"):
            opts["print"] = True
        elif arg == "--input-format" and i + 1 < len(args):
            i += 1
            opts["input_format"] = args[i]
        elif arg == "--output-format" and i + 1 < len(args):
            i += 1
            opts["output_format"] = args[i]
        elif arg in (
            "--verbose",
            "--fork-session",
            "--allow-dangerously-skip-permissions",
        ):
            pass
        elif arg == "--include-partial-messages" or arg == "--replay-user-messages":
            pass
        elif arg == "--permission-prompt-tool" and i + 1 < len(args):
            i += 1
        elif arg == "--permission-mode" and i + 1 < len(args):
            i += 1
            opts["permission_mode"] = args[i]
        elif arg == "--session-id" and i + 1 < len(args):
            i += 1
            opts["session_id"] = args[i]
        elif arg == "--resume" and i + 1 < len(args):
            i += 1
            opts["resume"] = args[i]
        elif arg == "--resume-session-at" and i + 1 < len(args):
            i += 1
            opts["resume_at"] = args[i]
        elif arg == "--model" and i + 1 < len(args):
            i += 1
            opts["model"] = args[i]
        elif arg == "--effort" and i + 1 < len(args):
            i += 1
            opts["effort"] = args[i]
        elif arg == "--agent" and i + 1 < len(args):
            i += 1
            opts["agent"] = args[i]
        elif arg == "--":
            break
        # Unknown flags are tolerated so future launcher additions do not
        # break the stand-in unless they consume an argument.
        i += 1
    return opts


def resolve_model(value: str | None) -> str:
    if value is None or value == "default":
        return "claude-sonnet-5-5"
    mapping = {
        "default": "claude-opus-5-5",
        "opus": "claude-opus-5-5",
        "fable": "claude-fable-5-2",
        "sonnet": "claude-sonnet-5-5",
        "haiku": "claude-haiku-5-5",
    }
    return mapping.get(value, value)


class LineReader:
    def __init__(self) -> None:
        try:
            self.fd = sys.stdin.fileno()
        except (AttributeError, ValueError):
            self.fd = None
        self.buf = bytearray()
        self.buffered_lines: list[str] = []

    def next_line(self, timeout: float | None):
        while True:
            idx = self.buf.find(b"\n")
            if idx >= 0:
                raw = bytes(self.buf[:idx])
                del self.buf[: idx + 1]
                return "line", raw.decode("utf-8", errors="replace")
            if self.buffered_lines:
                return "line", self.buffered_lines.pop(0)
            if self.fd is None:
                return "eof", None
            if timeout is not None:
                try:
                    ready, _, _ = select.select([self.fd], [], [], timeout)
                except (OSError, ValueError):
                    ready = []
                if not ready:
                    return "timeout", None
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return "eof", None
            if not data:
                return "eof", None
            self.buf.extend(data)
            # Pull all complete lines already in the buffer into the queue so
            # a timeout=0 drain sees them without another select.
            while True:
                idx = self.buf.find(b"\n")
                if idx < 0:
                    break
                raw = bytes(self.buf[:idx])
                del self.buf[: idx + 1]
                self.buffered_lines.append(raw.decode("utf-8", errors="replace"))


class FakeSession:
    def __init__(self, opts: dict) -> None:
        self.opts = opts
        self.version = version()
        self.session_id = opts.get("resume") or opts.get("session_id") or new_id()
        self.model = resolve_model(opts.get("model"))
        self.permission_mode = opts.get("permission_mode") or "default"
        if self.skips_permissions() and os.environ.get("FAKE_CLAUDE_NO_BYPASS"):
            self.permission_mode = "default"
        self.ultracode = opts.get("effort") == "ultracode"
        self.effort = "xhigh" if self.ultracode else opts.get("effort")
        self.agent = opts.get("agent")
        self.cwd = os.getcwd()
        config = os.environ.get("CLAUDE_CONFIG_DIR")
        if not config:
            config = os.path.join(
                tempfile.gettempdir(), f"fake-claude-config-{os.getpid()}"
            )
        self.config_dir = Path(config)
        slug = self.cwd.replace("/", "-")
        self.transcript = (
            self.config_dir / "projects" / slug / f"{self.session_id}.jsonl"
        )
        self.reader = LineReader()
        self.seen: set[str] = set()
        self.last_transcript_uuid: str | None = None
        self.total_usage = {"input_tokens": 0, "output_tokens": 0}
        self.turn_usage = {"input_tokens": 0, "output_tokens": 0}
        self.total_cost = 0.0
        self.current_command: str | None = None
        self.user_message_uuid: str | None = None
        self.busy = False
        self.queue: list[tuple[dict, str, str]] = []
        self.open_permissions: dict[str, dict] = {}
        self.pending_answer: dict | None = None
        self.interrupted = False
        self.interrupt_count = 0
        self.stubborn = False
        self.mute = False
        self.eof = False
        self.pending_tasks: dict[str, dict] = {}
        self.stopped_task = False
        self.checkpoints: dict[str, tuple[str, bytes | None]] = {}
        if opts.get("resume"):
            self.load_transcript()
        if opts.get("resume_at"):
            if opts["resume_at"] not in self.seen:
                sys.stderr.write(
                    f"No message found with message.uuid of: {opts['resume_at']}\n"
                )
                raise SystemExit(1)
            self.last_transcript_uuid = opts["resume_at"]

    # ---- output -----------------------------------------------------------

    def emit_control(self, frame: dict) -> None:
        emit(frame)

    def emit_written(
        self, frame: dict, *, uuid_field: bool = True, timestamp: bool = False
    ) -> None:
        frame = dict(frame)
        if uuid_field and "uuid" not in frame:
            frame["uuid"] = new_id()
        frame.setdefault("session_id", self.session_id)
        if timestamp:
            frame.setdefault("timestamp", now_iso())
        else:
            frame.setdefault("written_at", now_iso())
        emit(frame)

    def emit_system_init(self, command_uuid: str) -> None:
        self.emit_written(
            {
                "type": "system",
                "subtype": "init",
                "cwd": self.cwd,
                "model": self.model,
                "permissionMode": self.permission_mode,
                "tools": TOOLS,
                "slash_commands": [c[0] for c in COMMANDS],
                "agents": [a[0] for a in AGENTS],
                "skills": [],
                "mcp_servers": [],
                "claude_code_version": self.version,
                "apiKeySource": "ANTHROPIC_API_KEY",
                "output_style": "default",
                "capabilities": CAPABILITIES,
                "user_message_uuids": [command_uuid],
            }
        )

    def emit_status_requesting(self, command_uuid: str) -> None:
        self.emit_written(
            {
                "type": "system",
                "subtype": "status",
                "status": "requesting",
                "user_message_uuids": [command_uuid],
            }
        )

    def emit_status_mode(self, mode: str) -> None:
        self.emit_written(
            {
                "type": "system",
                "subtype": "status",
                "permissionMode": mode,
            }
        )

    def emit_api_retry(self) -> None:
        self.emit_written(
            {
                "type": "system",
                "subtype": "api_retry",
                "error": "rate_limit",
                "retry_delay_ms": 1000,
                "attempt": 1,
            }
        )

    def emit_background_tasks_changed(self) -> None:
        self.emit_written({"type": "system", "subtype": "background_tasks_changed"})

    def emit_lifecycle(
        self, command_uuid: str, state: str, *, idle: bool | None = None
    ) -> None:
        frame = {
            "type": "command_lifecycle",
            "command_uuid": command_uuid,
            "state": state,
        }
        if idle is not None:
            frame["idle"] = idle
        self.emit_written(frame)

    def emit_user_replay(self, frame: dict, command_uuid: str) -> None:
        message = frame.get("message")
        if not isinstance(message, dict):
            message = {"role": "user", "content": ""}
        self.emit_written(
            {
                "type": "user",
                "message": message,
                "parent_tool_use_id": None,
                "uuid": command_uuid,
                "isReplay": True,
            },
            uuid_field=False,
            timestamp=True,
        )

    def emit_user_tool_result(
        self,
        tool_use_id: str,
        content: str,
        *,
        is_error: bool,
        tool_use_result: dict | None = None,
    ) -> None:
        block = {
            "tool_use_id": tool_use_id,
            "type": "tool_result",
            "content": content,
        }
        if is_error:
            block["is_error"] = True
        self.emit_written(
            {
                "type": "user",
                "message": {"role": "user", "content": [block]},
                "parent_tool_use_id": None,
                "tool_use_result": tool_use_result
                if tool_use_result is not None
                else {"content": content},
            },
            timestamp=True,
        )

    def emit_user_interrupted(self, text: str) -> None:
        self.emit_written(
            {
                "type": "user",
                "message": {
                    "role": "user",
                    "content": [{"type": "text", "text": text}],
                },
                "parent_tool_use_id": None,
            },
            timestamp=True,
        )

    def emit_stream_start(self, message_id: str) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {
                    "type": "message_start",
                    "message": {
                        "id": message_id,
                        "type": "message",
                        "role": "assistant",
                        "model": self.model,
                        "content": [],
                        "stop_reason": None,
                        "stop_sequence": None,
                        "usage": {"input_tokens": 1000, "output_tokens": 1},
                    },
                },
                "parent_tool_use_id": None,
                "api_message_id": message_id,
                "user_message_uuid": self.user_message_uuid,
                "user_message_uuids": [self.user_message_uuid]
                if self.user_message_uuid
                else [],
            },
            timestamp=True,
        )

    def emit_stream_block_start(self, message_id: str, block: dict) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {
                    "type": "content_block_start",
                    "index": 0,
                    "content_block": block,
                },
                "parent_tool_use_id": None,
                "api_message_id": message_id,
            },
            timestamp=True,
        )

    def emit_stream_delta(self, message_id: str, delta: dict) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {
                    "type": "content_block_delta",
                    "index": 0,
                    "delta": delta,
                },
                "parent_tool_use_id": None,
                "api_message_id": message_id,
            },
            timestamp=True,
        )

    def emit_stream_text_delta(self, message_id: str, text: str) -> None:
        self.emit_stream_delta(message_id, {"type": "text_delta", "text": text})

    def emit_stream_block_stop(self, message_id: str) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {"type": "content_block_stop", "index": 0},
                "parent_tool_use_id": None,
                "api_message_id": message_id,
            },
            timestamp=True,
        )

    def emit_stream_message_delta(
        self, message_id: str, stop_reason: str | None
    ) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {
                    "type": "message_delta",
                    "delta": {
                        "stop_reason": stop_reason,
                        "stop_sequence": None,
                    },
                    "usage": {"output_tokens": 50},
                },
                "parent_tool_use_id": None,
                "api_message_id": message_id,
            },
            timestamp=True,
        )

    def emit_stream_message_stop(self, message_id: str) -> None:
        self.emit_written(
            {
                "type": "stream_event",
                "event": {"type": "message_stop"},
                "parent_tool_use_id": None,
                "api_message_id": message_id,
            },
            timestamp=True,
        )

    def emit_assistant(self, message_id: str, content: list[dict]) -> None:
        self.emit_written(
            {
                "type": "assistant",
                "message": {
                    "id": message_id,
                    "type": "message",
                    "role": "assistant",
                    "model": self.model,
                    "content": content,
                    "stop_reason": None,
                    "stop_sequence": None,
                    "usage": {"input_tokens": 1000, "output_tokens": 1},
                    "context_management": None,
                },
                "parent_tool_use_id": None,
                "user_message_uuid": self.user_message_uuid,
                "user_message_uuids": [self.user_message_uuid]
                if self.user_message_uuid
                else [],
            },
            timestamp=True,
        )

    def emit_result(
        self,
        subtype: str,
        is_error: bool,
        stop_reason: str | None,
        text: str | None,
    ) -> None:
        limits = os.environ.get("FAKE_CLAUDE_LIMITS")
        if limits:
            self.emit_written(
                {"type": "rate_limit_event", "rate_limit_info": json.loads(limits)}
            )
        command = self.current_command
        model_usage = {
            self.model: {
                "inputTokens": self.total_usage["input_tokens"],
                "outputTokens": self.total_usage["output_tokens"],
                "cacheReadInputTokens": 0,
                "cacheCreationInputTokens": 0,
                "costUSD": round(self.total_cost, 6),
            }
        }
        usage = {
            "input_tokens": self.turn_usage["input_tokens"],
            "cache_creation_input_tokens": 0,
            "cache_read_input_tokens": 0,
            "output_tokens": self.turn_usage["output_tokens"],
            "output_tokens_details": {"thinking_tokens": 0},
            "server_tool_use": {
                "web_search_requests": 0,
                "web_fetch_requests": 0,
            },
            "service_tier": "standard",
        }
        self.emit_written(
            {
                "type": "result",
                "subtype": subtype,
                "is_error": is_error,
                "duration_api_ms": 10,
                "duration_ms": 50,
                "stop_reason": stop_reason,
                "total_cost_usd": round(self.total_cost, 6),
                "usage": usage,
                "modelUsage": model_usage,
                "permission_denials": [],
                "num_turns": 1,
                "result": text,
                "user_message_uuid": command,
                "user_message_uuids": [command] if command else [],
            }
        )

    # ---- transcript -------------------------------------------------------

    def load_transcript(self) -> None:
        path = self.transcript
        if not path.is_file():
            # A resumed session may have been recorded under another slug.
            matches = list(
                (self.config_dir / "projects").glob(f"*/{self.session_id}.jsonl")
            )
            if matches:
                path = matches[0]
                self.transcript = path
        if not path.is_file():
            return
        try:
            for line in path.read_text(encoding="utf-8").splitlines():
                if not line.strip():
                    continue
                entry = json.loads(line)
                if isinstance(entry, dict) and isinstance(entry.get("uuid"), str):
                    self.seen.add(entry["uuid"])
                    self.last_transcript_uuid = entry["uuid"]
        except (OSError, ValueError):
            return

    def write_transcript(self, frame: dict, command_uuid: str) -> None:
        try:
            self.transcript.parent.mkdir(parents=True, exist_ok=True)
            entry = {
                "type": "user",
                "uuid": command_uuid,
                "parentUuid": self.last_transcript_uuid,
                "isSidechain": False,
                "message": frame.get("message"),
                "session_id": self.session_id,
                "cwd": self.cwd,
                "parent_tool_use_id": None,
                "timestamp": now_iso(),
            }
            with self.transcript.open("a", encoding="utf-8") as handle:
                handle.write(
                    json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n"
                )
            self.last_transcript_uuid = command_uuid
        except OSError:
            pass

    # ---- input ------------------------------------------------------------

    def pump(self, timeout: float | None):
        kind, line = self.reader.next_line(timeout)
        if kind == "timeout":
            return "timeout"
        if kind == "eof":
            self.eof = True
            return "eof"
        assert line is not None
        try:
            frame = json.loads(line)
        except ValueError as error:
            fail_parse(line, error)
        if not isinstance(frame, dict) or not isinstance(frame.get("type"), str):
            fail_parse(line, ValueError("frame must be an object with a type"))
        self.dispatch(frame)
        return "line"

    def drain_inputs(self) -> None:
        while True:
            result = self.pump(0)
            if result != "line":
                break

    def dispatch(self, frame: dict) -> None:
        kind = frame.get("type")
        if kind == "user":
            self.on_user(frame)
        elif kind == "control_request":
            self.on_control_request(frame)
        elif kind == "control_response":
            self.on_control_response(frame)
        else:
            # Unknown well-formed frames are ignored, as the CLI tolerates
            # fields from newer clients.
            pass

    def extract_text(self, frame: dict) -> str:
        message = frame.get("message")
        if not isinstance(message, dict):
            return ""
        content = message.get("content")
        if isinstance(content, str):
            return content
        if isinstance(content, list):
            parts = []
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text":
                    text = block.get("text")
                    if isinstance(text, str):
                        parts.append(text)
            return "\n".join(parts)
        return ""

    def behavior_of(self, text: str) -> str:
        stripped = text.strip()
        if stripped == "/compact" or stripped.startswith("/compact "):
            return "compact"
        match = re.search(r"SCRIPT:(\w+)", text)
        return match.group(1) if match else "text"

    def on_user(self, frame: dict) -> None:
        command_uuid = frame.get("uuid")
        if not isinstance(command_uuid, str) or not command_uuid:
            command_uuid = new_id()
            frame = dict(frame)
            frame["uuid"] = command_uuid
        if command_uuid in self.seen:
            self.emit_user_replay(frame, command_uuid)
            self.emit_lifecycle(command_uuid, "completed")
            return
        self.seen.add(command_uuid)
        self.write_transcript(frame, command_uuid)
        text = self.extract_text(frame)
        if self.busy:
            self.emit_lifecycle(command_uuid, "queued")
            self.queue.append((frame, command_uuid, text))
            return
        self.start_turn(frame, command_uuid, text, was_queued=False)

    # ---- controls ---------------------------------------------------------

    def initialize_body(self) -> dict:
        pending = list(self.open_permissions.values())
        busy = bool(self.busy or pending)
        return {
            "commands": [
                {
                    "name": name,
                    "description": description,
                    "argumentHint": "",
                    "builtin": True,
                }
                for name, description in COMMANDS
            ],
            "agents": [
                {"name": name, "description": description}
                for name, description in AGENTS
            ],
            "output_style": "default",
            "available_output_styles": ["default"],
            "user_output_styles_dir": "/tmp/fake-claude/output-styles",
            "models": [
                {
                    "value": value,
                    "resolvedModel": resolved,
                    "displayName": display,
                    "description": f"{display} model",
                    "supportsEffort": True,
                    "supportedEffortLevels": [
                        "low",
                        "medium",
                        "high",
                        "xhigh",
                        "max",
                    ],
                    "supportsAdaptiveThinking": True,
                    "supportsFastMode": True,
                    "supportsAutoMode": os.environ.get("FAKE_CLAUDE_NO_AUTO")
                    not in ("1", "true", "yes", "on"),
                    "supportsThinkingOff": False,
                }
                for value, resolved, display in MODELS
            ],
            "account": {"apiKeySource": "ANTHROPIC_API_KEY"},
            "pid": os.getpid(),
            "claude_code_version": os.environ.get("FAKE_CLAUDE_INIT_VERSION")
            or self.version,
            "current_permission_mode": self.permission_mode,
            "session_state": "requires_action" if pending else "idle",
            "capabilities": CAPABILITIES,
            "work_in_flight": {
                "background_tasks": 0,
                "session_crons": 0,
                "session_cron_list": [],
                "busy": busy,
            },
            "fast_mode_state": "off",
            "sandbox_enabled": False,
        }

    def on_control_request(self, frame: dict) -> None:
        request_id = frame.get("request_id")
        request = frame.get("request")
        if not isinstance(request_id, str) or not isinstance(request, dict):
            fail_parse(json.dumps(frame), ValueError("invalid control_request"))
        subtype = request.get("subtype")
        if subtype == "initialize":
            pending = list(self.open_permissions.values())
            permissions = [
                item
                for item in pending
                if item.get("request", {}).get("requires_user_interaction") is not True
            ]
            dialogs = [
                item
                for item in pending
                if item.get("request", {}).get("requires_user_interaction") is True
            ]
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": self.initialize_body(),
                        "pending_permission_requests": permissions,
                        "pending_user_dialog_requests": dialogs,
                    },
                }
            )
            if pending:
                self.emit_background_tasks_changed()
            return
        if subtype == "set_model":
            model = request.get("model")
            if isinstance(model, str) and model:
                self.model = resolve_model(model)
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {
                            "model": model if isinstance(model, str) else None
                        },
                    },
                }
            )
            return
        if subtype in ("apply_flag_settings", "get_settings") and not os.environ.get(
            "FAKE_CLAUDE_NO_LIVE_EFFORT"
        ):
            body: dict = {}
            if subtype == "apply_flag_settings":
                # The real one answers success to any value (2.1.358).
                settings = request.get("settings") or {}
                if settings.get("effortLevel") in EFFORTS:
                    self.effort = settings["effortLevel"]
                    self.ultracode = False
                if "ultracode" in settings:
                    self.ultracode = settings["ultracode"] is True
            else:
                body = {
                    "effective": {},
                    "applied": {
                        "model": self.model,
                        "effort": self.effort,
                        "ultracode": self.ultracode,
                    },
                }
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": body,
                    },
                }
            )
            return
        if subtype == "set_permission_mode":
            mode = request.get("mode")
            if mode == "bypassPermissions" and os.environ.get(
                "FAKE_CLAUDE_NO_BYPASS"
            ):
                self.emit_control(
                    {
                        "type": "control_response",
                        "response": {
                            "subtype": "error",
                            "request_id": request_id,
                            "error": "bypassPermissions is disabled",
                        },
                    }
                )
                return
            if isinstance(mode, str) and mode:
                self.permission_mode = mode
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {"mode": mode if isinstance(mode, str) else None},
                    },
                }
            )
            if isinstance(mode, str):
                self.emit_status_mode(mode)
            return
        if subtype == "get_context_usage":
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {
                            "categories": [
                                {
                                    "id": "system_prompt",
                                    "name": "System prompt",
                                    "tokens": 110,
                                    "color": "promptBorder",
                                    "kind": "used",
                                },
                                {
                                    "id": "messages",
                                    "name": "Messages",
                                    "tokens": 10,
                                    "color": "purple_FOR_SUBAGENTS_ONLY",
                                    "kind": "used",
                                },
                                {
                                    "id": "free_space",
                                    "name": "Free space",
                                    "tokens": 999880,
                                    "color": "promptBorder",
                                    "kind": "free",
                                },
                            ],
                            "totalTokens": 120,
                            "maxTokens": 1000000,
                            "rawMaxTokens": 1000000,
                            "autocompactSource": "model-default",
                            "percentage": 0,
                            "model": self.model,
                        },
                    },
                }
            )
            return
        if subtype == "rewind_files":
            target = request.get("user_message_id")
            checkpoint = (
                self.checkpoints.get(target) if isinstance(target, str) else None
            )
            if checkpoint is not None:
                path, before = checkpoint
                try:
                    if before is None:
                        Path(path).unlink(missing_ok=True)
                    else:
                        Path(path).write_bytes(before)
                except OSError:
                    pass
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {
                            "canRewind": checkpoint is not None,
                            "skippedLinks": 0,
                        },
                    },
                }
            )
            return
        if subtype in ("mcp_status", "mcp_toggle", "mcp_reconnect"):
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {"request_id": request_id, **mcp_answer(request)},
                }
            )
            return
        if subtype == "stop_task":
            task_id = request.get("task_id")
            if isinstance(task_id, str):
                self.emit_written(
                    {
                        "type": "system",
                        "subtype": "task_updated",
                        "task_id": task_id,
                        "patch": {"status": "killed"},
                    }
                )
                self.emit_written(
                    {
                        "type": "system",
                        "subtype": "task_notification",
                        "task_id": task_id,
                        "status": "stopped",
                    }
                )
                self.emit_written(
                    {
                        "type": "system",
                        "subtype": "background_tasks_changed",
                        "tasks": [],
                    }
                )
                self.stopped_task = True
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {"task_id": task_id, "stopped": True},
                    },
                }
            )
            return
        if subtype == "cancel_async_message":
            target = request.get("message_uuid")
            cancelled = False
            if isinstance(target, str):
                for index, (_frame, uuid_value, _text) in enumerate(self.queue):
                    if uuid_value == target:
                        del self.queue[index]
                        self.emit_lifecycle(uuid_value, "cancelled")
                        cancelled = True
                        break
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {
                            "cancelled": cancelled,
                            "message_uuid": target,
                        },
                    },
                }
            )
            return
        if subtype == "interrupt":
            self.interrupt_count += 1
            still_queued = [uuid_value for _frame, uuid_value, _text in self.queue]
            if self.mute or (self.stubborn and self.interrupt_count == 1):
                # Acknowledged but ignored: the turn keeps going without a
                # result, as when an interrupt races the start of a turn.
                self.emit_control(
                    {
                        "type": "control_response",
                        "response": {
                            "subtype": "success",
                            "request_id": request_id,
                            "response": {"still_queued": still_queued},
                        },
                    }
                )
                return
            for request_key in list(self.open_permissions.keys()):
                self.emit_control(
                    {
                        "type": "control_cancel_request",
                        "request_id": request_key,
                    }
                )
            self.interrupted = True
            self.emit_control(
                {
                    "type": "control_response",
                    "response": {
                        "subtype": "success",
                        "request_id": request_id,
                        "response": {"still_queued": still_queued},
                    },
                }
            )
            return
        self.emit_control(
            {
                "type": "control_response",
                "response": {
                    "subtype": "error",
                    "request_id": request_id,
                    "error": f"Unsupported control request subtype: {subtype}",
                    "error_code": "unsupported_request",
                },
            }
        )

    def answered_requests(self) -> set[str]:
        return getattr(self, "_answered", set())

    def on_control_response(self, frame: dict) -> None:
        envelope = frame.get("response")
        if not isinstance(envelope, dict):
            return
        request_id = envelope.get("request_id")
        if not isinstance(request_id, str):
            return
        answered = getattr(self, "_answered", None)
        if answered is None:
            answered = set()
            self._answered = answered
        if request_id not in self.open_permissions or request_id in answered:
            return
        answered.add(request_id)
        # The CLI echoes the client's answer to stdout, but not a refusal.
        if envelope.get("subtype") != "error":
            self.emit_control(frame)
        self.pending_answer = frame

    # ---- turns ------------------------------------------------------------

    def begin_model_call(self) -> None:
        self.turn_usage["input_tokens"] += 1000
        self.turn_usage["output_tokens"] += 50
        self.total_usage["input_tokens"] += 1000
        self.total_usage["output_tokens"] += 50
        self.total_cost = round(self.total_cost + 0.0025, 6)

    def start_turn(
        self,
        frame: dict,
        command_uuid: str,
        text: str,
        *,
        was_queued: bool,
    ) -> None:
        self.busy = True
        self.current_command = command_uuid
        self.user_message_uuid = command_uuid
        self.turn_usage = {"input_tokens": 0, "output_tokens": 0}
        self.interrupted = False
        self.interrupt_count = 0
        self.pending_answer = None
        self._answered = set()
        behavior = self.behavior_of(text)
        self.stubborn = behavior == "stubborn"
        self.mute = behavior == "mute"
        if not was_queued:
            self.emit_lifecycle(command_uuid, "queued")
        self.emit_lifecycle(command_uuid, "started")
        self.emit_system_init(command_uuid)
        self.emit_status_requesting(command_uuid)
        if behavior == "error":
            self.emit_api_retry()
        self.emit_user_replay(frame, command_uuid)
        if behavior == "slow":
            self.run_slow(command_uuid)
        elif behavior == "stubborn":
            self.run_stubborn(command_uuid)
        elif behavior == "mute":
            self.run_mute()
        elif behavior in ("sh", "deny", "ask", "plan"):
            self.run_tool(command_uuid, behavior)
        elif behavior in ("elicit", "elicitdeep", "eliciturl"):
            self.run_elicitation(command_uuid, behavior)
        elif behavior in ("write", "edit"):
            self.run_file_tool(command_uuid, behavior)
        elif behavior in ("taskcreate", "taskupdate"):
            self.run_task_tool(command_uuid, behavior)
        elif behavior == "subask":
            self.run_subagent_permission(command_uuid)
        elif behavior == "background":
            self.run_background_task(command_uuid)
        elif behavior == "compact":
            self.run_compact(command_uuid)
        else:
            self.run_plain_text(command_uuid)
        self.busy = False
        self.current_command = None

    def run_file_tool(self, command_uuid: str, behavior: str) -> None:
        path = os.path.join(self.cwd, "sample.txt")
        try:
            before = Path(path).read_bytes() if os.path.exists(path) else None
        except OSError:
            before = None
        self.checkpoints[command_uuid] = (path, before)
        tool_name = "Write" if behavior == "write" else "Edit"
        if behavior == "write":
            tool_input = {"file_path": path, "content": "before\n"}
            details = {"type": "create", "filePath": path, "content": "before\n"}
            content = "File created successfully"
        else:
            tool_input = {
                "file_path": path,
                "old_string": "before",
                "new_string": "after",
            }
            details = {
                "filePath": path,
                "oldString": "before",
                "newString": "after",
                "originalFile": "before\n",
            }
            content = "File updated"
        try:
            if behavior == "write":
                Path(path).write_text("before\n", encoding="utf-8")
            else:
                text = Path(path).read_text(encoding="utf-8")
                Path(path).write_text(
                    text.replace("before", "after", 1), encoding="utf-8"
                )
        except OSError:
            pass
        message_id = f"msg_{uuid.uuid4().hex}"
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        self.begin_model_call()
        self.emit_assistant(
            message_id,
            [
                {
                    "type": "tool_use",
                    "id": tool_use_id,
                    "name": tool_name,
                    "input": tool_input,
                }
            ],
        )
        self.emit_user_tool_result(
            tool_use_id,
            content,
            is_error=False,
            tool_use_result=details,
        )
        self.run_plain_text(command_uuid, status=True)

    def run_task_tool(self, command_uuid: str, behavior: str) -> None:
        message_id = f"msg_{uuid.uuid4().hex}"
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        if behavior == "taskcreate":
            tool_input = {
                "subject": "Record a task",
                "description": "Test print mode tasks",
            }
            details = {
                "task": {
                    "id": "1",
                    "subject": "Record a task",
                    "description": "Test print mode tasks",
                }
            }
            content = "Task #1 created successfully: Record a task"
        else:
            tool_input = {"taskId": "1", "status": "completed"}
            details = {
                "success": True,
                "taskId": "1",
                "updatedFields": ["status"],
                "statusChange": {"from": "pending", "to": "completed"},
            }
            content = "Updated task #1 status"
        self.begin_model_call()
        self.emit_assistant(
            message_id,
            [
                {
                    "type": "tool_use",
                    "id": tool_use_id,
                    "name": "TaskCreate" if behavior == "taskcreate" else "TaskUpdate",
                    "input": tool_input,
                }
            ],
        )
        self.emit_user_tool_result(
            tool_use_id,
            content,
            is_error=False,
            tool_use_result=details,
        )
        self.run_plain_text(command_uuid, status=True)

    def run_subagent_permission(self, command_uuid: str) -> None:
        """A sub-agent that asks before running a command."""
        agent_id = uuid.uuid4().hex[:17]
        parent = f"toolu_{uuid.uuid4().hex}"
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        request_id = new_id()
        tool_input = {"command": "touch sub.txt", "description": "Make a file"}

        def message(owner, name: str, use_id: str, content: dict) -> dict:
            frame = {
                "type": "assistant",
                "message": {
                    "id": f"msg_{uuid.uuid4().hex}",
                    "type": "message",
                    "role": "assistant",
                    "model": self.model,
                    "content": [
                        {
                            "type": "tool_use",
                            "id": use_id,
                            "name": name,
                            "input": content,
                        }
                    ],
                    "usage": {"input_tokens": 1000, "output_tokens": 1},
                },
                "parent_tool_use_id": owner,
            }
            if owner is not None:
                frame["agent_id"] = agent_id
            return frame

        self.begin_model_call()
        task = {"description": "Make it", "prompt": "Make a file"}
        self.emit_written(message(None, "Task", parent, task), timestamp=True)
        self.emit_written(
            message(parent, "Bash", tool_use_id, tool_input), timestamp=True
        )
        request_frame = {
            "type": "control_request",
            "request_id": request_id,
            "request": {
                "subtype": "can_use_tool",
                "tool_name": "Bash",
                "display_name": "Bash",
                "input": tool_input,
                "tool_use_id": tool_use_id,
                "description": tool_input["description"],
                "agent_id": agent_id,
            },
        }
        self.emit_control(request_frame)
        self.open_permissions[request_id] = request_frame
        outcome = self.wait_for_answer(request_id)
        self.open_permissions.pop(request_id, None)
        envelope = outcome.get("response", {}) if isinstance(outcome, dict) else {}
        allowed = (envelope.get("response") or {}).get("behavior") == "allow"
        if allowed:
            Path(self.cwd, "sub.txt").touch()
        self.emit_user_tool_result(parent, "Done", is_error=not allowed)
        self.run_plain_text(command_uuid, status=True)

    def run_background_task(self, command_uuid: str) -> None:
        self.stopped_task = False
        task_id = uuid.uuid4().hex[:17]
        message_id = f"msg_{uuid.uuid4().hex}"
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        self.begin_model_call()
        self.emit_assistant(
            message_id,
            [
                {
                    "type": "tool_use",
                    "id": tool_use_id,
                    "name": "Task",
                    "input": {
                        "description": "Run a background agent",
                        "run_in_background": True,
                        "prompt": "SCRIPT:slow",
                    },
                }
            ],
        )
        self.emit_written(
            {
                "type": "system",
                "subtype": "background_tasks_changed",
                "tasks": [
                    {
                        "task_id": task_id,
                        "run_id": "run-fake",
                        "task_type": "local_agent",
                        "subagent_type": "general-purpose",
                        "description": "Run a background agent",
                    }
                ],
            }
        )
        self.emit_written(
            {
                "type": "system",
                "subtype": "task_started",
                "task_id": task_id,
                "run_id": "run-fake",
                "tool_use_id": tool_use_id,
                "description": "Run a background agent",
                "subagent_type": "general-purpose",
                "is_backgrounded": True,
                "task_type": "local_agent",
                "prompt": "SCRIPT:slow",
            }
        )
        self.emit_user_tool_result(
            tool_use_id,
            "Async agent launched",
            is_error=False,
            tool_use_result={
                "isAsync": True,
                "status": "async_launched",
                "agentId": task_id,
                "description": "Run a background agent",
            },
        )
        while not self.stopped_task:
            result = self.pump(0.05)
            if result == "eof":
                return
        self.run_plain_text(command_uuid, status=True)

    def run_compact(self, command_uuid: str) -> None:
        self.emit_written(
            {"type": "system", "subtype": "status", "status": "compacting"}
        )
        delay = float(os.environ.get("FAKE_CLAUDE_COMPACT_DELAY", "0") or "0")
        if delay > 0:
            time.sleep(delay)
        # Without enough messages the turn ends and nothing is compacted.
        if os.environ.get("FAKE_CLAUDE_COMPACT_NOTHING") != "1":
            self.emit_written(
                {
                    "type": "system",
                    "subtype": "compact_boundary",
                    "compact_metadata": {"trigger": "manual"},
                }
            )
        self.begin_model_call()
        self.emit_result("success", False, "end_turn", "")
        self.emit_lifecycle(command_uuid, "completed")

    def run_plain_text(self, command_uuid: str, *, status: bool = False) -> None:
        if status:
            self.emit_status_requesting(command_uuid)
        self.begin_model_call()
        message_id = f"msg_{uuid.uuid4().hex}"
        answer = "17*23 is **391**."
        self.emit_stream_start(message_id)
        self.emit_stream_block_start(message_id, {"type": "text", "text": ""})
        self.emit_stream_text_delta(message_id, answer)
        self.emit_assistant(message_id, [{"type": "text", "text": answer}])
        self.emit_stream_block_stop(message_id)
        self.emit_stream_message_delta(message_id, "end_turn")
        self.emit_stream_message_stop(message_id)
        self.emit_result("success", False, "end_turn", answer)
        self.emit_lifecycle(command_uuid, "completed")

    def run_stubborn(self, command_uuid: str) -> None:
        self.begin_model_call()
        message_id = f"msg_{uuid.uuid4().hex}"
        self.emit_stream_start(message_id)
        self.emit_stream_block_start(message_id, {"type": "text", "text": ""})
        partial = "working "
        self.emit_stream_text_delta(message_id, partial)
        emitted_init = False
        while True:
            if self.interrupted and self.interrupt_count >= 2:
                break
            result = self.pump(0.05)
            if result == "eof":
                break
            if self.interrupt_count == 1 and not emitted_init:
                partial += "still "
                self.emit_stream_text_delta(message_id, "still ")
                self.emit_system_init(command_uuid)
                emitted_init = True
        if self.interrupted:
            self.emit_assistant(message_id, [{"type": "text", "text": partial}])
            self.emit_stream_block_stop(message_id)
            self.emit_stream_message_delta(message_id, None)
            self.emit_stream_message_stop(message_id)
            self.emit_user_interrupted("[Request interrupted by user]")
            self.emit_result("error_during_execution", True, None, None)
            self.emit_lifecycle(command_uuid, "cancelled", idle=True)
            return
        self.emit_assistant(message_id, [{"type": "text", "text": partial}])
        self.emit_stream_block_stop(message_id)
        self.emit_stream_message_delta(message_id, "end_turn")
        self.emit_stream_message_stop(message_id)
        self.emit_result("success", False, "end_turn", partial)
        self.emit_lifecycle(command_uuid, "completed")

    def run_mute(self) -> None:
        self.begin_model_call()
        while True:
            result = self.pump(0.05)
            if result == "eof":
                return

    def slow_delay(self) -> tuple[float, float]:
        first = float(os.environ.get("FAKE_CLAUDE_SLOW_FIRST_DELAY", "0.2"))
        rest = float(os.environ.get("FAKE_CLAUDE_SLOW_DELAY", "0.02"))
        return first, rest

    def hold_slow(self) -> None:
        # A test that races the slow turn (queue, then cancel) names a file
        # here; the turn keeps reading input after its first chunk until the
        # file exists, so the race does not depend on how fast the host is.
        path = os.environ.get("FAKE_CLAUDE_SLOW_HOLD_FILE")
        if not path:
            return
        while not os.path.exists(path) and not self.interrupted and not self.eof:
            if self.pump(0.05) == "line":
                self.drain_inputs()

    def run_slow(self, command_uuid: str) -> None:
        self.begin_model_call()
        message_id = f"msg_{uuid.uuid4().hex}"
        chunks = [f"word{i} " for i in range(40)]
        first_delay, rest_delay = self.slow_delay()
        self.emit_stream_start(message_id)
        self.emit_stream_block_start(message_id, {"type": "text", "text": ""})
        partial = ""
        interrupted = False
        for index, chunk in enumerate(chunks):
            if self.interrupted:
                interrupted = True
                break
            self.emit_stream_text_delta(message_id, chunk)
            partial += chunk
            if index == 0:
                self.hold_slow()
            wait = first_delay if index == 0 else rest_delay
            if wait > 0:
                result = self.pump(wait)
                if result == "line":
                    self.drain_inputs()
            if self.interrupted:
                interrupted = True
                break
        if interrupted:
            self.emit_assistant(message_id, [{"type": "text", "text": partial}])
            self.emit_stream_block_stop(message_id)
            self.emit_stream_message_delta(message_id, None)
            self.emit_stream_message_stop(message_id)
            self.emit_user_interrupted("[Request interrupted by user]")
            self.emit_result("error_during_execution", True, None, None)
            self.emit_lifecycle(command_uuid, "cancelled", idle=True)
            return
        full = "".join(chunks)
        self.emit_assistant(message_id, [{"type": "text", "text": full}])
        self.emit_stream_block_stop(message_id)
        self.emit_stream_message_delta(message_id, "end_turn")
        self.emit_stream_message_stop(message_id)
        self.emit_result("success", False, "end_turn", full)
        self.emit_lifecycle(command_uuid, "completed")

    def tool_spec(self, behavior: str) -> tuple[str, str, dict]:
        if behavior == "deny":
            return (
                "Bash",
                "Bash",
                {
                    "command": "touch denied.txt",
                    "description": "Request a denied write",
                },
            )
        if behavior == "ask":
            return (
                "AskUserQuestion",
                "AskUserQuestion",
                {
                    "questions": [
                        {
                            "question": "Which color?",
                            "header": "Color",
                            "multiSelect": False,
                            "options": [
                                {"label": "Blue", "description": "Cool"},
                                {"label": "Red", "description": "Warm"},
                            ],
                        }
                    ]
                },
            )
        if behavior == "plan":
            return (
                "ExitPlanMode",
                "ExitPlanMode",
                {"plan": "1. Read a.txt\n2. Append a line"},
            )
        return (
            "Bash",
            "Bash",
            {
                "command": "touch made.txt && echo made",
                "description": "Make a file",
            },
        )

    def skips_permissions(self) -> bool:
        return self.permission_mode == "bypassPermissions"

    def run_tool(self, command_uuid: str, behavior: str) -> None:
        tool_name, display_name, tool_input = self.tool_spec(behavior)
        self.begin_model_call()
        message_id = f"msg_{uuid.uuid4().hex}"
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        request_id = new_id()
        self.emit_stream_start(message_id)
        self.emit_stream_block_start(
            message_id,
            {
                "type": "tool_use",
                "id": tool_use_id,
                "name": tool_name,
                "input": {},
            },
        )
        self.emit_stream_delta(
            message_id,
            {
                "type": "input_json_delta",
                "partial_json": json.dumps(tool_input, ensure_ascii=False),
            },
        )
        self.emit_assistant(
            message_id,
            [
                {
                    "type": "tool_use",
                    "id": tool_use_id,
                    "name": tool_name,
                    "input": tool_input,
                }
            ],
        )
        request: dict = {
            "subtype": "can_use_tool",
            "tool_name": tool_name,
            "display_name": display_name,
            "input": {} if tool_name == "ExitPlanMode" else tool_input,
            "tool_use_id": tool_use_id,
        }
        if behavior in ("sh", "deny"):
            request["description"] = tool_input["description"]
            request["permission_suggestions"] = [
                {
                    "type": "addRules",
                    "rules": [
                        {
                            "toolName": "Bash",
                            "ruleContent": tool_input["command"],
                        }
                    ],
                    "behavior": "allow",
                    "destination": "localSettings",
                },
                {
                    "type": "addDirectories",
                    "directories": [self.cwd],
                    "destination": "session",
                },
                {
                    "type": "setMode",
                    "mode": "acceptEdits",
                    "destination": "session",
                },
            ]
            request["blocked_path"] = os.path.join(
                self.cwd,
                "denied.txt" if behavior == "deny" else "made.txt",
            )
        if tool_name == "AskUserQuestion":
            request["requires_user_interaction"] = True
        if tool_name == "ExitPlanMode":
            request["auto_mode_offered"] = True
            request["requires_user_interaction"] = True
        request_frame = {
            "type": "control_request",
            "request_id": request_id,
            "request": request,
        }
        if tool_name in ("AskUserQuestion", "ExitPlanMode"):
            self.emit_control(request_frame)
            self.emit_stream_block_stop(message_id)
            self.emit_stream_message_delta(message_id, "tool_use")
            self.emit_stream_message_stop(message_id)
        else:
            self.emit_stream_block_stop(message_id)
            self.emit_stream_message_delta(message_id, "tool_use")
            if not self.skips_permissions():
                self.emit_control(request_frame)
            self.emit_stream_message_stop(message_id)
        if tool_name == "Bash" and self.skips_permissions():
            outcome = {
                "response": {
                    "response": {"behavior": "allow", "updatedInput": tool_input}
                }
            }
        else:
            self.open_permissions[request_id] = request_frame
            outcome = self.wait_for_answer(request_id)
        self.open_permissions.pop(request_id, None)
        if outcome == "interrupt":
            self.emit_user_tool_result(
                tool_use_id,
                "The user doesn't want to proceed with this tool use. "
                "The tool use was rejected (eg. if it was a file edit, the "
                "new_string, etc.",
                is_error=True,
            )
            self.emit_user_interrupted("[Request interrupted by user for tool use]")
            self.emit_result("error_during_execution", True, "tool_use", None)
            self.emit_lifecycle(command_uuid, "cancelled", idle=True)
            return
        answer = outcome
        envelope = answer.get("response", {}) if isinstance(answer, dict) else {}
        body = envelope.get("response", {}) if isinstance(envelope, dict) else {}
        if not isinstance(body, dict):
            body = {}
        decision = body.get("behavior")
        if decision == "deny":
            message = body.get("message")
            if not isinstance(message, str) or not message:
                message = "Denied"
            self.emit_user_tool_result(tool_use_id, message, is_error=True)
        elif tool_name == "AskUserQuestion":
            updated = body.get("updatedInput")
            answers = (
                updated.get("answers", {})
                if isinstance(updated, dict)
                and isinstance(updated.get("answers"), dict)
                else {}
            )
            summary = ", ".join(
                f'"{question}"="{color}"' for question, color in answers.items()
            )
            content = (
                f"Your questions have been answered: {summary}."
                if summary
                else "Your questions have been answered."
            )
            self.emit_user_tool_result(tool_use_id, content, is_error=False)
        elif tool_name == "ExitPlanMode":
            mode = "default"
            for update in body.get("updatedPermissions") or []:
                if update.get("type") == "setMode":
                    mode = update["mode"]
            self.permission_mode = mode
            self.emit_status_mode(mode)
            self.emit_user_tool_result(
                tool_use_id,
                "User has approved exiting plan mode. You can now proceed.",
                is_error=False,
            )
        else:
            content = "made"
            updated = body.get("updatedInput")
            if isinstance(updated, dict):
                command = updated.get("command")
                if isinstance(command, str) and "echo made" in command:
                    content = "made"
            self.emit_user_tool_result(tool_use_id, content, is_error=False)
        self.run_plain_text(command_uuid, status=True)

    def run_elicitation(self, command_uuid: str, behavior: str) -> None:
        """An MCP server asks for a form while its tool runs, as 2.1.358."""
        tool_use_id = f"toolu_{uuid.uuid4().hex}"
        request_id = new_id()
        self.begin_model_call()
        self.emit_assistant(
            f"msg_{uuid.uuid4().hex}",
            [
                {
                    "type": "tool_use",
                    "id": tool_use_id,
                    "name": "mcp__elicit__ask",
                    "input": {},
                }
            ],
        )
        name: dict = {"type": "string", "title": "Name", "minLength": 2}
        if behavior == "elicitdeep":
            name = {"type": "object", "properties": {}}
        request_frame = {
            "type": "control_request",
            "request_id": request_id,
            "request": {
                "subtype": "elicitation",
                "mcp_server_name": "elicit",
                "message": "Tell me about you",
                "mode": "form",
                "requested_schema": {
                    "type": "object",
                    "properties": {
                        "name": name,
                        "age": {"type": "integer", "default": 30},
                    },
                    "required": ["name"],
                },
                "property_order": ["name", "age"],
            },
        }
        if behavior == "eliciturl":
            request_frame["request"] = {
                "subtype": "elicitation",
                "mcp_server_name": "elicit",
                "message": "Sign in please",
                "mode": "url",
                "url": "https://example.com/auth",
                "elicitation_id": "e1",
            }
        self.emit_control(request_frame)
        self.open_permissions[request_id] = request_frame
        outcome = self.wait_for_answer(request_id)
        self.open_permissions.pop(request_id, None)
        envelope = outcome.get("response", {}) if isinstance(outcome, dict) else {}
        body = envelope.get("response") or {"action": "cancel"}
        self.emit_user_tool_result(tool_use_id, json.dumps(body), is_error=False)
        self.run_plain_text(command_uuid, status=True)

    def wait_for_answer(self, request_id: str):
        while True:
            if self.interrupted:
                return "interrupt"
            if self.pending_answer is not None:
                answer = self.pending_answer
                self.pending_answer = None
                envelope = answer.get("response")
                if (
                    isinstance(envelope, dict)
                    and envelope.get("request_id") == request_id
                ):
                    return answer
            result = self.pump(timeout=None)
            if result == "eof":
                return "interrupt"

    # ---- main loop --------------------------------------------------------

    def run(self) -> int:
        watch = os.environ.get("FAKE_CLAUDE_CLOSE_STDIN_ON_FILE")
        while True:
            if self.busy:
                self.busy = False
                continue
            if self.queue:
                frame, command_uuid, text = self.queue.pop(0)
                self.start_turn(frame, command_uuid, text, was_queued=True)
                continue
            kind, line = self.reader.next_line(0.05 if watch else None)
            if kind == "eof":
                return 0
            if kind == "timeout":
                if watch:
                    time.sleep(0.01)
                continue
            assert line is not None
            try:
                frame = json.loads(line)
            except ValueError as error:
                fail_parse(line, error)
            if not isinstance(frame, dict) or not isinstance(frame.get("type"), str):
                fail_parse(line, ValueError("frame must be an object with a type"))
            self.dispatch(frame)


def _watch_close_stdin(path: str) -> None:
    while not os.path.exists(path):
        time.sleep(0.01)
    for fd in (0, 3):
        try:
            os.close(fd)
        except OSError:
            pass
    time.sleep(0.8)
    os._exit(0)


def record_invocation(argv: list[str]) -> None:
    path = os.environ.get("FAKE_CLAUDE_INVOCATIONS")
    if not path:
        return
    try:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(argv) + "\n")
    except OSError:
        pass


def mcp_answer(request: dict) -> dict:
    """MCP servers kept in FAKE_CLAUDE_MCP, as in the project's settings. A
    `pending` one with `ready` becomes that at the next read."""
    path = os.environ.get("FAKE_CLAUDE_MCP")
    subtype = request["subtype"]
    if not path:
        return {"subtype": "error", "error": f"Unsupported control request: {subtype}"}
    servers = json.loads(Path(path).read_text(encoding="utf-8"))
    if subtype == "mcp_status":
        if any(server.get("mute") for server in servers):
            time.sleep(3)
        answer = {"subtype": "success", "response": {"mcpServers": servers}}
        later = [
            {**server, "status": server["ready"]} if "ready" in server else server
            for server in servers
        ]
        for server in later:
            server.pop("mute", None)
        # Those of the account are known only at the second read.
        answer["response"]["mcpServers"] = [
            server for server in servers if not server.get("account")
        ]
        for server in later:
            server.pop("account", None)
        Path(path).write_text(json.dumps(later), encoding="utf-8")
        return answer
    name = request.get("serverName")
    server = next((entry for entry in servers if entry["name"] == name), None)
    if server is None:
        return {"subtype": "error", "error": f"Server not found: {name}"}
    if subtype == "mcp_reconnect":
        if server["status"] == "failed":
            return {"subtype": "error", "error": server.get("error", "failed")}
        return {"subtype": "success"}
    broken = request["enabled"] and server.get("broken")
    server["status"] = (
        "failed" if broken else "connected" if request["enabled"] else "disabled"
    )
    Path(path).write_text(json.dumps(servers), encoding="utf-8")
    if broken:
        return {"subtype": "error", "error": broken}
    return {"subtype": "success"}


def side_question(argv: list[str]) -> int:
    """A copy of a conversation that answers once and is never written."""
    session = argv[argv.index("--resume") + 1]
    question = sys.stdin.read()
    if "SCRIPT:lost" in question:
        sys.stderr.write(f"No conversation found with session ID: {session}\n")
        return 1
    bad = "SCRIPT:error" in question
    said = "Not logged in" if bad else question.rsplit("\n\n", 1)[-1][::-1]
    answer: dict | list = {"type": "result", "is_error": bad, "result": said}
    if "SCRIPT:verbose" in question:
        answer = [{"type": "system", "subtype": "init"}, answer]
    print(json.dumps(answer))
    return 1 if bad else 0


def main(argv: list[str]) -> int:
    record_invocation(argv)
    if "--version" in argv and not any(arg in ("-p", "--print") for arg in argv):
        sys.stdout.write(f"{version()} (Claude Code)\n")
        sys.stdout.flush()
        return 0
    if argv[:1] == ["auth"]:
        if argv[1:2] == ["status"]:
            return auth_status()
        sys.stderr.write("usage: claude auth status\n")
        return 2
    if argv[:1] == ["agents"]:
        return agents_output(show_all="--all" in argv[1:])
    if "--no-session-persistence" in argv and "--fork-session" in argv:
        return side_question(argv)
    opts = parse_stream_args(argv)
    session = FakeSession(opts)
    watch = os.environ.get("FAKE_CLAUDE_CLOSE_STDIN_ON_FILE")
    if watch:
        import threading

        threading.Thread(
            target=_watch_close_stdin,
            args=(watch,),
            daemon=True,
        ).start()
    return session.run()


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
