#!/usr/bin/env python3
"""Records the real Codex app-server for the harness_codex tests (#245).

Each scenario is one JSONL file of every frame each client sent and received,
in order: {"c": client, "d": ">" | "<", "m": frame}. Codex runs in its own
CODEX_HOME, project and socket under a temporary directory, and its model is
`scripted_model.py`, so a run reads no login, spends no quota and touches no
session of the user.

    python3 tool/codex/record_codex.py --out <new directory> [scenario ...]

Needs `websockets` (pip) and `codex` on PATH.
"""
import argparse
import asyncio
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from websockets.asyncio.client import unix_connect

HERE = Path(__file__).resolve().parent
MODEL = "gpt-6-luna"
SCENARIOS = {}


def scenario(run):
    SCENARIOS[run.__name__.replace("_", "-")] = run
    return run


class RpcError(Exception):
    pass


class Client:
    """One app-server connection; every frame goes to the shared record."""

    def __init__(self, name, record):
        self.name, self.record = name, record
        self.next, self.waiting, self.frames = 0, {}, []
        self.news = asyncio.Event()

    @classmethod
    async def open(cls, name, sock, record):
        self = cls(name, record)
        self.ws = await unix_connect(str(sock), uri="ws://localhost/", max_size=None, compression=None)
        self.reader = asyncio.create_task(self._read())
        await self.call("initialize", {
            "clientInfo": {"name": "codewalk", "title": "CodeWalk", "version": "0.0.0"},
            "capabilities": {"experimentalApi": True},
        })
        await self.send({"method": "initialized"})
        return self

    async def send(self, frame):
        self.record.append({"c": self.name, "d": ">", "m": frame})
        await self.ws.send(json.dumps(frame))

    async def _read(self):
        try:
            async for text in self.ws:
                frame = json.loads(text)
                self.record.append({"c": self.name, "d": "<", "m": frame})
                self.frames.append(frame)
                if "method" not in frame and frame.get("id") in self.waiting:
                    self.waiting.pop(frame["id"]).set_result(frame)
                self.news.set()
        except Exception:  # The connection ended; the waits time out.
            pass

    async def call(self, method, params=None, timeout=60):
        self.next += 1
        call = self.next
        self.waiting[call] = asyncio.get_running_loop().create_future()
        await self.send({"id": call, "method": method, "params": params or {}})
        answer = await asyncio.wait_for(self.waiting[call], timeout)
        if "error" in answer:
            raise RpcError(f"{method}: {json.dumps(answer['error'])[:400]}")
        return answer["result"]

    async def attempt(self, method, params=None):
        """A call whose refusal is itself what the scenario records."""
        try:
            return await self.call(method, params)
        except RpcError:
            return None

    async def until(self, test, since=0, timeout=60):
        end = time.monotonic() + timeout
        while True:
            for frame in self.frames[since:]:
                if "method" in frame and test(frame):
                    return frame
            self.news.clear()
            await asyncio.wait_for(self.news.wait(), max(end - time.monotonic(), 0.01))

    async def close(self):
        await self.ws.close()


class Stage:
    def __init__(self, root, sock):
        self.root, self.sock, self.record = root, sock, []
        self.project = root / "project"
        self.clients = []

    async def client(self, name):
        client = await Client.open(name, self.sock, self.record)
        self.clients.append(client)
        return client

    async def thread(self, client, **options):
        result = await client.call("thread/start", {
            "cwd": str(self.project), "approvalPolicy": "never", "sandbox": "workspace-write",
            "model": MODEL, "modelProvider": "scripted", **options,
        })
        return result["thread"]["id"]


def prompt(thread, text, **options):
    return {"threadId": thread, "effort": "low", "input": [{"type": "text", "text": text}], **options}


def ended(thread):
    return lambda f: f["method"] == "turn/completed" and f["params"]["threadId"] == thread


def asked(frame):
    return "id" in frame


def method(name):
    return lambda f: f["method"] == name


async def turn(client, thread, text, **options):
    since = len(client.frames)
    await client.call("turn/start", prompt(thread, text, **options))
    return await client.until(ended(thread), since)


def escalated(command):
    """A command that leaves the sandbox, which Codex asks about."""
    arguments = {"cmd": command, "yield_time_ms": 10000,
                 "sandbox_permissions": "require_escalated", "justification": "recording"}
    code = f"const r = await tools.exec_command({json.dumps(arguments)}); text(r);"
    return "SCRIPT:raw " + json.dumps([[["custom", "exec", code, "functions"]], [["msg", "end"]]])


@scenario
async def text(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text", clientUserMessageId="client-1")
    await a.call("thread/read", {"threadId": t, "includeTurns": True})
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def command(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:sh")
    await turn(a, t, "SCRIPT:fail")
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def patch(s):
    a = await s.client("a")
    t = await s.thread(a, sandbox="read-only", approvalPolicy="on-request")
    await a.call("turn/start", prompt(t, "SCRIPT:patch"))
    request = await a.until(asked)
    await a.send({"id": request["id"], "result": {"decision": "accept"}})
    await a.until(ended(t))
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def approvals(s):
    """Two clients see one request; either answers; accept does not persist."""
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a, approvalPolicy="on-request")
    await turn(a, t, "SCRIPT:text")
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    for client, decision in ((b, "accept"), (a, "decline"), (a, "cancel")):
        since, at = len(a.frames), len(client.frames)
        await a.call("turn/start", prompt(t, escalated("echo hi")))
        request = await client.until(asked, at)
        await client.send({"id": request["id"], "result": {"decision": decision}})
        await a.until(ended(t), since)


@scenario
async def approval_after_join(s):
    """An unsubscribed client sees the wait, and the request once it resumes."""
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a, approvalPolicy="on-request")
    await turn(a, t, "SCRIPT:text")
    since = len(a.frames)
    await a.call("turn/start", prompt(t, escalated("echo hi")))
    await a.until(asked, since)
    await asyncio.sleep(0.5)
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    request = await b.until(asked)
    await b.send({"id": request["id"], "result": {"decision": "accept"}})
    await a.until(ended(t), since)


@scenario
async def question(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text")
    since = len(a.frames)
    await a.call("turn/start", prompt(t, "SCRIPT:ask", collaborationMode=mode("plan")))
    request = await a.until(asked, since)
    await a.send({"id": request["id"], "result": {"answers": {"q1": {"answers": ["Blue"]}}}})
    await a.until(ended(t), since)


def mode(name):
    return {"mode": name, "settings": {
        "model": MODEL, "reasoning_effort": "low", "developer_instructions": None}}


@scenario
async def modes(s):
    """Default to Plan and back, seen by a second client."""
    a, b = await s.client("a"), await s.client("b")
    await a.call("collaborationMode/list")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text")
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    for name in ("plan", "default"):
        await turn(a, t, "SCRIPT:text", collaborationMode=mode(name))
        await b.call("thread/resume", {"threadId": t, "excludeTurns": True})


@scenario
async def steer_and_queue(s):
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text")
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    since = len(a.frames)
    started = await a.call("turn/start", prompt(t, "SCRIPT:slow"))
    await a.until(method("item/agentMessage/delta"), since)
    await a.attempt("turn/steer", {"threadId": t, "expectedTurnId": "not-this-turn",
                                   "input": [{"type": "text", "text": "SCRIPT:text stale"}]})
    await a.call("turn/steer", {"threadId": t, "expectedTurnId": started["turn"]["id"],
                                "clientUserMessageId": "steer-1",
                                "input": [{"type": "text", "text": "SCRIPT:text steered"}]})
    for n in (1, 2):
        await a.call("thread/queue/add", {"threadId": t, "clientUserMessageId": f"queue-{n}",
                                          "input": [{"type": "text", "text": f"SCRIPT:text queued {n}"}]})
    listed = await b.call("thread/queue/list", {"threadId": t})
    await b.call("thread/queue/delete", {"threadId": t, "queuedSubmissionId": listed["data"][1]["id"]})
    await a.until(lambda f: f["method"] == "item/completed"
                  and f["params"]["item"].get("clientId") == "queue-1", since)
    await asyncio.sleep(2)
    await a.call("thread/queue/list", {"threadId": t})


@scenario
async def interrupt(s):
    a = await s.client("a")
    t = await s.thread(a)
    started = await a.call("turn/start", prompt(t, "SCRIPT:slow"))
    await a.until(method("item/agentMessage/delta"))
    await a.call("turn/interrupt", {"threadId": t, "turnId": started["turn"]["id"]})
    await a.until(ended(t))
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def join_mid_message(s):
    """A connection lost in the middle of an answer, and the one after it."""
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text")
    since = len(a.frames)
    await a.call("turn/start", prompt(t, "SCRIPT:slow"))
    await a.until(method("item/agentMessage/delta"), since)
    await asyncio.sleep(2)
    await b.call("thread/resume", {"threadId": t})
    await a.close()
    await b.until(ended(t))
    await b.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def error(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:error")
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def plan(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:plan")
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def child(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:child")
    await asyncio.sleep(15)
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})
    await a.call("thread/list", {"cwd": str(s.project), "limit": 50, "sourceKinds": SOURCES})


SOURCES = ["cli", "vscode", "exec", "appServer", "subAgent"]


@scenario
async def background(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:bg")
    await a.attempt("thread/backgroundTerminals/list", {"threadId": t})
    await a.attempt("thread/backgroundTerminals/clean", {"threadId": t})


@scenario
async def goal(s):
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:slow")
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    await a.attempt("thread/goal/get", {"threadId": t})
    await a.attempt("thread/goal/set", {"threadId": t, "objective": "Say the words", "status": "paused"})
    await b.attempt("thread/goal/get", {"threadId": t})
    await a.attempt("thread/goal/set", {"threadId": t, "status": "active"})
    await asyncio.sleep(3)
    await a.attempt("thread/goal/set", {"threadId": t, "status": "paused"})
    await a.attempt("thread/goal/clear", {"threadId": t})
    await asyncio.sleep(1)
    await a.attempt("thread/goal/get", {"threadId": t})


@scenario
async def compact(s):
    a = await s.client("a")
    t = await s.thread(a)
    await turn(a, t, "SCRIPT:text")
    since = len(a.frames)
    await a.call("thread/compact/start", {"threadId": t})
    await a.until(ended(t), since)
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})


@scenario
async def side_question(s):
    """A question outside the history, at rest and while a turn runs."""
    a = await s.client("a")
    t = await s.thread(a)
    last = await turn(a, t, "SCRIPT:text")
    ask = {"threadId": t, "prompt": "SCRIPT:text", "disableMcp": True}
    await a.attempt("thread/sample", {**ask, "expectedTurnId": last["params"]["turn"]["id"]})
    since = len(a.frames)
    running = await a.call("turn/start", prompt(t, "SCRIPT:slow"))
    await a.until(method("item/agentMessage/delta"), since)
    await a.attempt("thread/sample", {**ask, "expectedTurnId": running["turn"]["id"],
                                      "allowInProgressTurn": True})
    await a.until(ended(t), since)
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})
    await a.call("thread/list", {"cwd": str(s.project), "limit": 50})


@scenario
async def thread_actions(s):
    a, b = await s.client("a"), await s.client("b")
    t = await s.thread(a)
    first = await turn(a, t, "SCRIPT:text")
    second = await turn(a, t, "SCRIPT:text")
    await b.call("thread/resume", {"threadId": t, "excludeTurns": True})
    await a.call("thread/name/set", {"threadId": t, "name": "Renamed"})
    fork = await a.call("thread/fork", {"threadId": t, "beforeTurnId": second["params"]["turn"]["id"]})
    await a.attempt("thread/revert", {"threadId": t, "beforeTurnId": second["params"]["turn"]["id"]})
    await a.call("thread/turns/list", {"threadId": t, "itemsView": "full", "limit": 20})
    await a.attempt("thread/search", {"searchTerm": "SCRIPT", "limit": 5})
    await a.call("thread/archive", {"threadId": t})
    await a.call("thread/list", {"cwd": str(s.project), "archived": True, "limit": 50})
    await a.call("thread/unarchive", {"threadId": t})
    await a.call("thread/delete", {"threadId": fork["thread"]["id"]})
    await a.call("thread/list", {"cwd": str(s.project), "limit": 50})
    assert first


@scenario
async def catalog(s):
    """What is read without a turn, and how a missing method answers."""
    a = await s.client("a")
    t = await s.thread(a)
    await a.call("model/list", {"limit": 100})
    await a.attempt("account/rateLimits/read")
    await a.attempt("configRequirements/read")
    await a.attempt("fuzzyFileSearch", {"query": "a.t", "roots": [str(s.project)]})
    await a.attempt("fs/readDirectory", {"path": str(s.project)})
    await a.attempt("fs/readFile", {"path": str(s.project / "a.txt")})
    await a.attempt("thread/shellCommand", {"threadId": t, "command": "echo from the user"})
    await asyncio.sleep(2)
    await a.attempt("codewalk/noSuchMethod", {})


def sanitize(record, root):
    """Local paths and names out; a leak of either fails the run."""
    text_ = "\n".join(json.dumps(line, ensure_ascii=False, separators=(",", ":")) for line in record) + "\n"
    home, host, user = str(Path.home()), socket.gethostname(), os.environ.get("USER", "")
    text_ = text_.replace(str(root), "/recording").replace(home, "/home/user")
    text_ = text_.replace(host, "host") if len(host) > 3 else text_
    if user and re.search(rf"/home/{re.escape(user)}\b", text_) and user != "user":
        raise SystemExit("a local path survived the sanitizer")
    if re.search(r"sk-[A-Za-z0-9]{16,}|eyJ[A-Za-z0-9_-]{20,}\.", text_):
        raise SystemExit("something like a credential was recorded")
    return text_


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def prepare(root, port):
    for name in ("home", "project"):
        (root / name).mkdir(mode=0o700)
    project = root / "project"
    (project / "a.txt").write_text("hello\n")
    subprocess.run(["git", "init", "-q", str(project)], check=True)
    (root / "home" / "config.toml").write_text(f"""model = "{MODEL}"
model_provider = "scripted"
model_reasoning_effort = "low"
approval_policy = "on-request"
sandbox_mode = "workspace-write"
[model_providers.scripted]
name = "Scripted"
base_url = "http://127.0.0.1:{port}/v1"
wire_api = "responses"
requires_openai_auth = false
[tools.update_plan]
enabled = true
[projects."{project}"]
trust_level = "trusted"
""")


async def record(name, out):
    root = Path(tempfile.mkdtemp(prefix="cdx-"))
    processes = []
    try:
        port = free_port()
        prepare(root, port)
        environment = {key: value for key, value in os.environ.items()
                       if not re.search(r"KEY|TOKEN|SECRET|PASSWORD", key)}
        environment["CODEX_HOME"] = str(root / "home")
        sock = root / "s.sock"
        log = (root / "log").open("w")
        processes.append(subprocess.Popen(
            [sys.executable, str(HERE / "scripted_model.py"), str(port)], env=environment,
            stdout=log, stderr=log))
        processes.append(subprocess.Popen(
            ["codex", "app-server", "--listen", f"unix://{sock}"], cwd=root / "project",
            env=environment, stdout=log, stderr=log, start_new_session=True))
        for _ in range(80):
            if sock.exists():
                break
            await asyncio.sleep(0.25)
        stage = Stage(root, sock)
        await asyncio.wait_for(SCENARIOS[name](stage), 150)
        await asyncio.sleep(0.5)
        for client in stage.clients:
            await client.close()
        (out / f"{name}.jsonl").write_text(sanitize(stage.record, root))
        return len(stage.record)
    finally:
        for process in processes:
            process.terminate()
        for process in processes:
            try:
                process.wait(10)
            except subprocess.TimeoutExpired:
                process.kill()
        shutil.rmtree(root, ignore_errors=True)


async def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("scenarios", nargs="*", default=list(SCENARIOS))
    options = parser.parse_args()
    options.out.mkdir(parents=True, exist_ok=True)
    version = subprocess.run(["codex", "--version"], capture_output=True, text=True, check=True).stdout.split()[-1]
    failed = []
    for name in options.scenarios:
        try:
            print(f"{name}: {await record(name, options.out)} frames", flush=True)
        except Exception as problem:  # Report every scenario, then fail.
            failed.append(name)
            print(f"{name}: FAILED {type(problem).__name__} {str(problem)[:300]}", flush=True)
    (options.out / "provenance.json").write_text(json.dumps({
        "codex": version, "os": platform.system().lower(), "arch": platform.machine(),
        "recorded": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "topology": "app-server on its own Unix socket, WebSocket frames",
        "model": "scripted (tool/codex/scripted_model.py); no real model was called",
        "scenarios": sorted(path.stem for path in options.out.glob("*.jsonl")),
    }, indent=2) + "\n")
    sums = [f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}"
            for path in sorted(options.out.iterdir()) if path.name != "SHA256SUMS"]
    (options.out / "SHA256SUMS").write_text("\n".join(sums) + "\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
