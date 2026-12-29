#!/usr/bin/env python3
"""A loopback OpenAI-compatible model with scripted answers, for record_omp.py.

A prompt that contains `script:<name>` selects a script; its step is the number
of assistant messages that already follow that prompt. Anything else that asks
for text (a compaction, a branch summary) gets a valid summary.
"""

import http.server
import json
import random
import re
import threading
import time

MARK = re.compile(r"script:([a-z0-9_-]+)")
SUMMARY = (
    "## Goal\nRecord the protocol.\n\n## Progress\n### Done\n- Greeted the user.\n\n"
    "## Next Steps\n1. Continue the recording.\n"
)


def text(value, **extra):
    return {"text": value, **extra}


def tool(name, arguments, **extra):
    return {"tools": [(name, arguments)], **extra}


def bash(command, **extra):
    return ("bash", {"command": command, **extra})


FORM_CHOICE = (
    '<form><p>Pick the storage.</p><fieldset><legend>Which database?</legend>'
    '<label><input type="radio" name="db" value="postgres" checked> Postgres</label>'
    '<label><input type="radio" name="db" value="sqlite"> SQLite</label></fieldset></form>'
)
FORM_FULL = (
    '<form><p>Project setup</p>'
    '<fieldset><legend>Which features?</legend>'
    '<label><input type="checkbox" name="features" value="auth" checked> Auth</label>'
    '<label><input type="checkbox" name="features" value="search"> Search</label>'
    '<label><input type="checkbox" name="features" value="billing"> Billing</label></fieldset>'
    '<p><label><input type="checkbox" name="ci" value="yes"> Enable CI</label></p>'
    '<p><label>Workers <input type="number" name="workers" min="1" max="8" value="2"></label></p>'
    '<p><label>Project name <input type="text" name="title" required placeholder="my-app"></label></p>'
    '<p><label>Notes <textarea name="notes"></textarea></label></p>'
    '<p><label>Region <select name="region"><option value="eu" selected>Europe</option>'
    '<option value="us">United States</option></select></label></p>'
    '<input type="hidden" name="origin" value="setup"></form>'
)
FORM_DECK = (
    '<form><p>Which findings should I fix?</p><booldeck yes="Fix" no="Ignore">'
    '<card name="n_plus_one"><p>N+1 queries in /orders</p></card>'
    '<card name="stale_badge"><p>Badge lags after logout</p></card></booldeck></form>'
)



def varied(count):
    """Filler that omp's loop detector accepts: no repeated passage."""
    words = "amber basin cedar delta ember fjord grove harbor inlet jetty knoll lagoon meadow orchard".split()
    chosen = random.Random(1)
    return " ".join(chosen.choice(words) + str(chosen.randrange(100)) for _ in range(count))


SCRIPTS = {
    "hello": [text("Hello.")],
    "stream": [text("One two three four five.", chunks=5)],
    "think": [text("The answer is 4.", reasoning="Two plus two is four.")],
    "bash": [{"text": "Running it.", "tools": [bash("echo recorded; echo second")]}, text("Done.")],
    "bash-again": [{"tools": [bash("echo another")]}, text("Done again.")],
    "fail": [{"tools": [bash("echo broken >&2; exit 3")]}, text("It failed.")],
    "read-missing": [tool("read", {"path": "missing.txt"}), text("No such file.")],
    "write": [tool("write", {"path": "note.txt", "content": "recorded\n"}), text("Written.")],
    "two": [{"tools": [bash("echo first"), bash("echo second")]}, text("Both done.")],
    "error": [{"status": 400}],
    "slow": [text("Slow " + "word " * 200, chunks=200, delay=0.1)],
    "sleep": [{"tools": [bash("sleep 6; echo slept")]}, text("Slept.")],
    "ask-choice": [tool("ask", {"html": FORM_CHOICE}), text("Noted.")],
    "ask-full": [tool("ask", {"html": FORM_FULL}), text("Noted.")],
    "ask-deck": [tool("ask", {"html": FORM_DECK}), text("Noted.")],
    "long": [text(varied(700))],
    "huge": [text(varied(55000))],
    "task": [
        tool(
            "task",
            {
                "context": "Recording the protocol.",
                "tasks": [
                    {
                        "name": "OmpWorker",
                        "agent": "task",
                        "task": "script:worker",
                        "solutionSpace": "one fix: names given",
                    }
                ],
            },
        ),
        text("Started a worker."),
        text("The worker finished."),
        text("Nothing else to do."),
    ],
    "task-slow": [
        tool(
            "task",
            {
                "context": "Recording the protocol.",
                "tasks": [
                    {
                        "name": "SlowWorker",
                        "agent": "task",
                        "task": "script:worker-slow",
                        "solutionSpace": "one fix: names given",
                    }
                ],
            },
        ),
        text("Started a slow worker."),
        text("The worker stopped."),
        text("Nothing else to do."),
    ],
    "worker": [
        {"tools": [bash("echo from worker")]},
        tool("yield", {"result": {"data": "Worker result."}}),
        text("Worker done."),
    ],
    "worker-slow": [
        {"tools": [bash("sleep 40; echo late")]},
        tool("yield", {"result": {"data": "Late result."}}),
        text("Worker done."),
    ],
}


def content_text(content):
    if isinstance(content, str):
        return content
    return "\n".join(part.get("text", "") for part in content or [] if isinstance(part, dict))


def pick(body):
    messages = body.get("messages", [])
    if not body.get("tools"):
        return "summary", 0, text(SUMMARY)
    for index in range(len(messages) - 1, -1, -1):
        message = messages[index]
        if message["role"] not in ("user", "developer"):
            continue
        found = MARK.findall(content_text(message["content"]))
        if not found:
            continue
        name = found[-1]
        step = sum(1 for later in messages[index + 1 :] if later["role"] == "assistant")
        steps = SCRIPTS.get(name, [text("Unknown script.")])
        return name, step, steps[min(step, len(steps) - 1)]
    return "none", 0, text("Hello.")


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def reply_json(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply_json(200, {"object": "list", "data": []})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])) or b"{}")
        name, step, answer = pick(body)
        self.server.requests.append(
            {"at": time.time(), "path": self.path, "script": name, "step": step, "body": body}
        )
        if "status" in answer:
            self.reply_json(
                answer["status"],
                {"error": {"message": "The fake model refused.", "type": "invalid_request_error"}},
            )
            return
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("connection", "close")
        self.end_headers()
        self.close_connection = True
        try:
            self.stream(answer, len(self.server.requests), body.get("model"))
        except (BrokenPipeError, ConnectionResetError):
            self.server.dropped += 1

    def chunk(self, base, delta=None, finish=None, **extra):
        choices = [] if delta is None else [{"index": 0, "delta": delta, "finish_reason": finish}]
        self.wfile.write(b"data: " + json.dumps({**base, "choices": choices, **extra}).encode() + b"\n\n")
        self.wfile.flush()

    def stream(self, answer, number, model):
        base = {
            "id": f"chatcmpl-{number}",
            "object": "chat.completion.chunk",
            "created": 1767225600,
            "model": model,
        }
        self.chunk(base, {"role": "assistant", "content": ""})
        if reasoning := answer.get("reasoning"):
            for word in reasoning.split(" "):
                self.chunk(base, {"reasoning_content": word + " "})
        if value := answer.get("text"):
            count = answer.get("chunks", 1)
            size = max(1, -(-len(value) // count))
            for start in range(0, len(value), size):
                self.chunk(base, {"content": value[start : start + size]})
                time.sleep(answer.get("delay", 0.02 if count > 1 else 0))
        tools = answer.get("tools", [])
        for index, (name, arguments) in enumerate(tools):
            call = {
                "index": index,
                "id": f"call_{number}_{index}",
                "type": "function",
                "function": {"name": name, "arguments": json.dumps(arguments)},
            }
            self.chunk(base, {"tool_calls": [call]})
        self.chunk(base, {}, "tool_calls" if tools else "stop")
        self.chunk(
            base,
            usage={
                "prompt_tokens": 1200,
                "completion_tokens": 40,
                "total_tokens": 1240,
                "prompt_tokens_details": {"cached_tokens": 1000},
                "completion_tokens_details": {"reasoning_tokens": 10 if answer.get("reasoning") else 0},
            },
        )
        self.wfile.write(b"data: [DONE]\n\n")


class FakeModel(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.requests = []
        self.dropped = 0
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def url(self):
        return f"http://127.0.0.1:{self.server_port}/v1"
