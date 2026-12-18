#!/usr/bin/env python3
"""A loopback-only Anthropic Messages mock for the Claude Code recorder."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import threading
import time
from uuid import uuid4


QUESTION = "Which color?"
TOOLS = {
    "sh": (
        "Bash",
        {"command": "touch made.txt && echo made", "description": "Make a file"},
    ),
    "deny": (
        "Bash",
        {"command": "touch denied.txt", "description": "Request a denied write"},
    ),
    "ask": (
        "AskUserQuestion",
        {
            "questions": [
                {
                    "question": QUESTION,
                    "header": "Color",
                    "multiSelect": False,
                    "options": [
                        {"label": "Blue", "description": "Cool"},
                        {"label": "Red", "description": "Warm"},
                    ],
                }
            ]
        },
    ),
    "plan": ("ExitPlanMode", {"plan": "1. Read a.txt\n2. Append a line"}),
    "write": ("Write", {"content": "before\n"}),
    "edit": ("Edit", {"old_string": "before", "new_string": "after"}),
    "todo": (
        "TodoWrite",
        {
            "todos": [
                {
                    "content": "Record a todo",
                    "activeForm": "Recording a todo",
                    "status": "in_progress",
                },
            ]
        },
    ),
    "task": (
        "Task",
        {
            "description": "Answer a question",
            "subagent_type": "general-purpose",
            "prompt": "SCRIPT:text sub",
        },
    ),
    "background": (
        "Task",
        {
            "description": "Run a background agent",
            "subagent_type": "general-purpose",
            "prompt": "SCRIPT:slow",
            "run_in_background": True,
        },
    ),
    "taskcreate": (
        "TaskCreate",
        {"subject": "Record a task", "description": "Test print mode tasks"},
    ),
    "taskupdate": ("TaskUpdate", {"taskId": "1", "status": "completed"}),
}


def plan_file(body):
    """The plan path Claude Code 2.1.352+ expects the model to have written."""
    match = re.search(r'create your plan at ([^"\\ \n]+\.md)', json.dumps(body))
    return Path(match.group(1)) if match else None


def script(messages):
    """Ignore old turns and tool output when choosing the most recent script."""
    for message in reversed(messages):
        if message["role"] != "user":
            continue
        content = message.get("content", [])
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        for block in reversed(content):
            if block["type"] == "tool_result":
                return "text"
            if block["type"] == "text":
                match = re.search(r"SCRIPT:(\w+)", block["text"])
                if match:
                    return match[1]
    return "text"


class MessagesServer(ThreadingHTTPServer):
    def __init__(self, port, log, project):
        super().__init__(("127.0.0.1", port), MessagesHandler)
        self.log = log
        self.project = project
        self.lock = threading.Lock()
        self.failed_once = False

    def record_request(self, route, body, name):
        images = []
        messages = body.get("messages", [])
        if isinstance(messages, list):
            for message in messages:
                if not isinstance(message, dict) or message.get("role") != "user":
                    continue
                content = message.get("content", [])
                if not isinstance(content, list):
                    continue
                for block in content:
                    if not isinstance(block, dict) or block.get("type") != "image":
                        continue
                    source = block.get("source", {})
                    if not isinstance(source, dict):
                        continue
                    kind = source.get("type", "unknown")
                    media = source.get("media_type", "unknown")
                    images.append(f"{kind}:{media}")
        with self.lock:
            with self.log.open("a") as log:
                log.write(
                    f"{route} stream={body.get('stream')} script={name} "
                    f"images={','.join(images)}\n"
                )
            if (
                name in ("error", "ratelimit")
                and body.get("stream")
                and not self.failed_once
            ):
                self.failed_once = True
                return True
        return False


class MessagesHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def do_GET(self):
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_HEAD = do_GET

    def reply(self, status, payload, **headers):
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def event(self, kind, **fields):
        data = json.dumps({"type": kind, **fields})
        self.wfile.write(f"event: {kind}\ndata: {data}\n\n".encode())
        self.wfile.flush()

    def do_POST(self):
        body = json.loads(
            self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}"
        )
        route = self.path.partition("?")[0]
        name = script(body.get("messages", []))
        fail = self.server.record_request(route, body, name)
        if name == "plan":
            target = plan_file(body)
            if target is not None:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(TOOLS["plan"][1]["plan"])
        if route.endswith("/count_tokens"):
            self.reply(200, {"input_tokens": 10})
            return

        message = {
            "id": f"msg_{uuid4().hex}",
            "type": "message",
            "role": "assistant",
            "model": body.get("model"),
            "content": [],
            "stop_reason": None,
            "stop_sequence": None,
            "usage": {"input_tokens": 1000, "output_tokens": 1},
        }
        text = "17*23 is **391**."
        if not body.get("stream"):
            self.reply(
                200,
                {
                    **message,
                    "stop_reason": "end_turn",
                    "content": [{"type": "text", "text": text}],
                },
            )
            return
        if fail:
            headers = {"Retry-After": "1"}
            if name == "ratelimit":
                headers.update(self.rate_limit_headers("rejected"))
            self.reply(
                429,
                {
                    "type": "error",
                    "error": {
                        "type": "rate_limit_error",
                        "message": "Mock rate limit",
                    },
                },
                **headers,
            )
            return

        if name in TOOLS:
            tool_name, arguments = TOOLS[name]
            if name in ("write", "edit"):
                arguments = {
                    **arguments,
                    "file_path": str(self.server.project / "sample.txt"),
                }
            block = {
                "type": "tool_use",
                "id": f"toolu_{uuid4().hex}",
                "name": tool_name,
                "input": {},
            }
            deltas = [
                {"type": "input_json_delta", "partial_json": json.dumps(arguments)}
            ]
            stop = "tool_use"
        else:
            block = {"type": "text", "text": ""}
            chunks = [f"word{i} " for i in range(40)] if name == "slow" else [text]
            deltas = [{"type": "text_delta", "text": chunk} for chunk in chunks]
            stop = "end_turn"

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        if name == "ratelimit":
            for header, value in self.rate_limit_headers("allowed_warning").items():
                self.send_header(header, value)
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        try:
            self.event("message_start", message=message)
            self.event("content_block_start", index=0, content_block=block)
            for delta in deltas:
                self.event("content_block_delta", index=0, delta=delta)
                if name == "slow":
                    time.sleep(0.15)
            self.event("content_block_stop", index=0)
            self.event(
                "message_delta",
                delta={"stop_reason": stop, "stop_sequence": None},
                usage={"output_tokens": 50},
            )
            self.event("message_stop")
        except (BrokenPipeError, ConnectionResetError):
            # An interrupted turn disconnects in the middle of a stream.
            pass

    @staticmethod
    def rate_limit_headers(status):
        reset = str(int(time.time()) + 3600)
        return {
            "anthropic-ratelimit-requests-limit": "100",
            "anthropic-ratelimit-requests-remaining": "0",
            "anthropic-ratelimit-unified-status": status,
            "anthropic-ratelimit-unified-reset": reset,
            "anthropic-ratelimit-unified-representative-claim": "five_hour",
            "anthropic-ratelimit-unified-5h-status": status,
            "anthropic-ratelimit-unified-5h-utilization": "0.91",
            "anthropic-ratelimit-unified-5h-reset": reset,
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", type=int)
    parser.add_argument("log", type=Path)
    parser.add_argument("--project", type=Path, default=Path.cwd())
    args = parser.parse_args()
    with MessagesServer(args.port, args.log, args.project.resolve()) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
