#!/usr/bin/env python3
"""A small fake Antigravity CLI for CodeWalk's app tests.

Speaks enough of `agy acp` (ACP v1 over stdio) and `agy usage --json` to drive
the adapter deterministically. State lives under $FAKE_AGY_STATE (default
$HOME/.fake-agy). It never touches the network.
"""

import json
import os
import sys
import time
import uuid

STATE = os.environ.get("FAKE_AGY_STATE") or os.path.join(
    os.environ.get("HOME", "/tmp"), ".fake-agy"
)
SESSIONS = os.path.join(STATE, "sessions")


def session_path(sid):
    return os.path.join(SESSIONS, sid + ".json")


def load_session(sid):
    try:
        with open(session_path(sid), "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


def save_session(session):
    os.makedirs(SESSIONS, exist_ok=True)
    tmp = session_path(session["id"]) + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(session, f)
    os.replace(tmp, session_path(session["id"]))


def config_result(session):
    cfg = session.get("config") or {}
    model = cfg.get("model", "gemini-4-neon")
    thought = cfg.get("thought_level", "high")
    mode = cfg.get("mode", "default")
    return {
        "configOptions": [
            {
                "type": "select",
                "id": "model",
                "currentValue": model,
                "options": [
                    {"value": "gemini-4-neon", "name": "Gemini 4 Neon"},
                    {"value": "claude-sonnet-5-5", "name": "Claude Sonnet 5.5"},
                ],
            },
            {
                "type": "select",
                "id": "thought_level",
                "currentValue": thought,
                "options": [
                    {"value": "low", "name": "Low"},
                    {"value": "medium", "name": "Medium"},
                    {"value": "high", "name": "High"},
                    {"value": "xhigh", "name": "Extra high"},
                ],
            },
            {
                "type": "select",
                "id": "mode",
                "currentValue": mode,
                "options": [
                    {"value": "default", "name": "Default"},
                    {"value": "accept-edits", "name": "Accept edits"},
                    {"value": "plan", "name": "Plan"},
                    {"value": "auto", "name": "Auto"},
                ],
            },
        ],
        "models": {
            "currentModelId": model,
            "availableModels": [
                {"modelId": "gemini-4-neon", "name": "Gemini 4 Neon"},
                {"modelId": "gemini-4-neon-high", "name": "Gemini 4 Neon (High)"},
                {"modelId": "claude-sonnet-5-5", "name": "Claude Sonnet 5.5"},
                {
                    "modelId": "claude-sonnet-5-5-high",
                    "name": "Claude Sonnet 5.5 (High)",
                },
            ],
        },
    }


def now_iso():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def send(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def reply(rid, result):
    send({"jsonrpc": "2.0", "result": result, "id": rid})


def fail(rid, code, message):
    send({"jsonrpc": "2.0", "error": {"code": code, "message": message}, "id": rid})


def new_session(cwd, source=None, title=None):
    sid = "s" + uuid.uuid4().hex[:20]
    session = {
        "id": sid,
        "cwd": cwd,
        "title": title,
        "updatedAt": now_iso(),
        "messages": [],
        "config": {
            "model": "gemini-4-neon",
            "thought_level": "high",
            "mode": "default",
        },
    }
    if source is not None:
        original = load_session(source)
        if original:
            session["messages"] = list(original.get("messages", []))
            session["config"] = dict(original.get("config", {}))
            base = original.get("title") or "Antigravity"
            session["title"] = base + " copy"
    save_session(session)
    return session


def prompt_text(params):
    blocks = params.get("prompt") or []
    return "".join(
        b.get("text", "")
        for b in blocks
        if isinstance(b, dict) and b.get("type") == "text"
    )


class Acp:
    def __init__(self):
        self.active = None  # {id, sessionId, text, pending: None|(kind, agentId)}
        self.counter = 0

    def next_agent_id(self, prefix):
        self.counter += 1
        return f"{prefix}{self.counter}"

    def finish_prompt(self, stop="end_turn", usage=True, answer=None, record=True):
        active = self.active
        if not active:
            return
        sid = active["sessionId"]
        if record:
            session = load_session(sid)
            if session is not None:
                session["messages"].append({"role": "user", "text": active["text"]})
                if answer:
                    session["messages"].append({"role": "assistant", "text": answer})
                session["updatedAt"] = now_iso()
                save_session(session)
        result = {"stopReason": stop}
        if usage and stop == "end_turn":
            result["usage"] = {
                "inputTokens": 10,
                "outputTokens": 5,
                "thoughtTokens": 1,
                "cachedReadTokens": 0,
                "cachedWriteTokens": 0,
                "totalTokens": 15,
            }
        rid = active["id"]
        self.active = None
        reply(rid, result)

    def start_prompt(self, rid, params):
        sid = params.get("sessionId")
        text = prompt_text(params)
        self.active = {
            "id": rid,
            "sessionId": sid,
            "text": text,
            "pending": None,
        }
        if "approval" in text:
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "messageId": self.next_agent_id("m"),
                            "content": {"type": "text", "text": "needs approval"},
                        },
                    },
                }
            )
            agent_id = self.next_agent_id("p")
            self.active["pending"] = ("permission", agent_id)
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {
                            "toolCallId": "tc1",
                            "title": "Run command",
                            "name": "execute",
                            "kind": "execute",
                            "rawInput": {"command": "echo hi"},
                        },
                        "options": [
                            {
                                "optionId": "allow",
                                "name": "Allow once",
                                "kind": "allow_once",
                            },
                            {
                                "optionId": "deny",
                                "name": "Reject",
                                "kind": "reject_once",
                            },
                        ],
                    },
                    "id": agent_id,
                }
            )
            return
        if "question" in text:
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "messageId": self.next_agent_id("m"),
                            "content": {"type": "text", "text": "asking"},
                        },
                    },
                }
            )
            agent_id = self.next_agent_id("q")
            self.active["pending"] = ("form", agent_id)
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "elicitation/create",
                    "params": {
                        "sessionId": sid,
                        "mode": "form",
                        "message": "Choose a color",
                        "toolCallId": "tc-q",
                        "requestedSchema": {
                            "type": "object",
                            "properties": {
                                "q1": {
                                    "type": "string",
                                    "title": "Which color?",
                                    "oneOf": [
                                        {"const": "red", "title": "Red"},
                                        {"const": "blue", "title": "Blue"},
                                    ],
                                },
                                "q1_other": {
                                    "type": "string",
                                    "title": "Other",
                                },
                            },
                        },
                    },
                    "id": agent_id,
                }
            )
            return
        if "slow" in text:
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "messageId": self.next_agent_id("m"),
                            "content": {"type": "text", "text": "working"},
                        },
                    },
                }
            )
            return
        answer = "hello" if "hello" in text else f"reply:{text}"
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": sid,
                    "update": {
                        "sessionUpdate": "agent_message_chunk",
                        "messageId": self.next_agent_id("m"),
                        "content": {"type": "text", "text": answer},
                    },
                },
            }
        )
        self.finish_prompt(answer=answer)

    def handle_prompt(self, rid, params):
        if prompt_text(params) == "/compact":
            time.sleep(0.5)
            reply(rid, {"stopReason": "end_turn"})
            return
        if self.active:
            # Steering: the earlier prompt ends early without usage and the
            # stream moves to the new prompt.
            old = self.active
            old_id = old["id"]
            self.active = None
            reply(old_id, {"stopReason": "end_turn"})
        self.start_prompt(rid, params)

    def command_update(self, sid):
        names = os.environ.get("FAKE_AGY_COMMANDS", "compact,review").split(",")
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": sid,
                    "update": {
                        "sessionUpdate": "available_commands_update",
                        "availableCommands": [
                            {"name": name, "description": "secret-desc"}
                            for name in names
                            if name
                        ],
                    },
                },
            }
        )

    def answer_agent(self, msg):
        if not self.active or not self.active.get("pending"):
            return
        kind, agent_id = self.active["pending"]
        if msg.get("id") != agent_id:
            return
        result = msg.get("result") or {}
        self.active["pending"] = None
        if kind == "permission":
            outcome = (result.get("outcome") or {}).get("outcome")
            chosen = (result.get("outcome") or {}).get("optionId")
            answer = (
                "approved"
                if outcome == "selected" and chosen == "allow"
                else "rejected"
            )
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": self.active["sessionId"],
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "messageId": self.next_agent_id("m"),
                            "content": {"type": "text", "text": answer},
                        },
                    },
                }
            )
            self.finish_prompt(answer=answer)
        elif kind == "form":
            action = result.get("action")
            content = result.get("content") or {}
            answer = (
                f"answered:{content.get('q1', '')}"
                if action == "accept"
                else "declined"
                if action == "decline"
                else "cancelled"
            )
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": self.active["sessionId"],
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "messageId": self.next_agent_id("m"),
                            "content": {"type": "text", "text": answer},
                        },
                    },
                }
            )
            self.finish_prompt(answer=answer)

    def handle(self, line):
        msg = json.loads(line)
        method = msg.get("method")
        rid = msg.get("id")
        params = msg.get("params") or {}
        if method == "initialize":
            reply(
                rid,
                {
                    "protocolVersion": 1,
                    "agentCapabilities": {
                        "loadSession": True,
                        "sessionCapabilities": {
                            "list": {},
                            "fork": {},
                            "resume": {},
                            "close": {},
                        },
                        "promptCapabilities": {
                            "image": True,
                            "embeddedContext": True,
                        },
                    },
                },
            )
            return
        if method == "session/new":
            session = new_session(params.get("cwd", "/"))
            result = {"sessionId": session["id"]}
            result.update(config_result(session))
            reply(rid, result)
            return
        if method == "session/fork":
            source = params.get("sessionId")
            cwd = params.get("cwd")
            original = load_session(source)
            if original is None:
                fail(rid, -32002, "Session not found")
                return
            session = new_session(cwd or original["cwd"], source=source)
            result = {"sessionId": session["id"]}
            result.update(config_result(session))
            reply(rid, result)
            return
        if method == "session/list":
            cwd = params.get("cwd")
            sessions = []
            if os.path.isdir(SESSIONS):
                for name in sorted(os.listdir(SESSIONS)):
                    if not name.endswith(".json"):
                        continue
                    with open(os.path.join(SESSIONS, name), "r", encoding="utf-8") as f:
                        try:
                            s = json.load(f)
                        except Exception:
                            continue
                    if s.get("cwd") != cwd:
                        continue
                    sessions.append(
                        {
                            "sessionId": s["id"],
                            "cwd": s["cwd"],
                            "title": s.get("title"),
                            "updatedAt": s.get("updatedAt"),
                        }
                    )
            reply(rid, {"sessions": sessions})
            return
        if method == "session/load":
            sid = params.get("sessionId")
            session = load_session(sid)
            if session is None:
                fail(rid, -32002, "Session not found")
                return
            cwd = params.get("cwd")
            if cwd and session.get("cwd") != cwd:
                session["cwd"] = cwd
                save_session(session)
            if session.get("title"):
                send(
                    {
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": "session_info_update",
                                "title": session["title"],
                            },
                        },
                    }
                )
            for entry in session.get("messages", []):
                kind = (
                    "user_message_chunk"
                    if entry.get("role") == "user"
                    else "agent_message_chunk"
                )
                send(
                    {
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": kind,
                                "content": {
                                    "type": "text",
                                    "text": entry.get("text", ""),
                                },
                            },
                        },
                    }
                )
            self.command_update(sid)
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "usage_update",
                            "used": 120,
                            "size": 1000,
                        },
                    },
                }
            )
            result = {"sessionId": sid}
            result.update(config_result(session))
            reply(rid, result)
            return
        if method == "session/resume":
            sid = params.get("sessionId")
            session = load_session(sid)
            if session is None:
                session = {
                    "id": sid,
                    "cwd": params.get("cwd", "/"),
                    "title": None,
                    "updatedAt": now_iso(),
                    "messages": [],
                    "config": {
                        "model": "gemini-4-neon",
                        "thought_level": "high",
                        "mode": "default",
                    },
                }
                save_session(session)
            self.command_update(sid)
            # Resume reports the account default again, as agy 1.6.1 does.
            config = config_result({})
            if os.environ.get("FAKE_AGY_PARTIAL_RESUME"):
                config.pop("models")
                config["configOptions"] = config["configOptions"][1:]
            reply(rid, config)
            return
        if method == "session/set_config_option":
            sid = params.get("sessionId")
            session = load_session(sid)
            if session is not None:
                cfg = session.setdefault("config", {})
                config_id = params.get("configId")
                value = params.get("value")
                if config_id == "mode" and value == "auto":
                    fail(rid, -32602, "Invalid params")
                    return
                cfg[config_id] = value
                session["updatedAt"] = now_iso()
                save_session(session)
            reply(rid, {})
            return
        if method == "session/prompt":
            self.handle_prompt(rid, params)
            return
        if method == "session/cancel":
            if self.active:
                self.finish_prompt(
                    stop="cancelled", usage=False, answer=None, record=False
                )
            return
        if method is None:
            self.answer_agent(msg)
            return
        fail(rid, -32601, "Method not found")

    def loop(self):
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            try:
                self.handle(raw)
            except Exception as e:  # noqa: BLE001
                sys.stderr.write(f"fake_agy error: {e}\n")
                sys.stderr.flush()


def usage():
    usage_file = os.path.join(STATE, "usage.json")
    exit_file = os.path.join(STATE, "usage.exit")
    if os.path.exists(usage_file):
        with open(usage_file, "r", encoding="utf-8") as f:
            sys.stdout.write(f.read())
    else:
        sys.stdout.write(
            "Error: Please sign in to view account usage. Launch the CLI "
            "without arguments to sign in.\n"
        )
    code = 1
    if os.path.exists(exit_file):
        try:
            with open(exit_file, "r", encoding="utf-8") as f:
                code = int(f.read().strip())
        except Exception:
            code = 1
    elif os.path.exists(usage_file):
        code = 0
    return code


def main():
    args = sys.argv[1:]
    if args and args[0] == "--version":
        sys.stdout.write(os.environ.get("FAKE_AGY_VERSION", "1.6.1") + "\n")
        return 0
    if args and args[0] == "usage":
        return usage()
    if args and args[0] == "models":
        if os.environ.get("FAKE_AGY_MODELS_UNAVAILABLE"):
            return 1
        print("Fetching available models...", file=sys.stderr)
        for model in config_result({})["models"]["availableModels"]:
            print(f"{model['modelId']}\t{model['name']}")
        return 0
    if args and args[0] == "acp":
        Acp().loop()
        return 0
    sys.stderr.write("fake_agy: unsupported arguments\n")
    return 64


if __name__ == "__main__":
    sys.exit(main())
