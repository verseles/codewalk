#!/usr/bin/env python3
"""Record the installed Claude Code CLI with an isolated home and a loopback mock.

python3 tool/claude/record_claude.py --out <new directory> [scenario ...]
"""

import argparse
from contextlib import contextmanager
import errno
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import socket
import stat
import subprocess
import tempfile
import threading
import time
from uuid import uuid4

from mock_messages import MessagesServer, QUESTION


ROOT = Path("/tmp/opencode/cc-rec")
MODEL = "claude-sonnet-5-5"
SCENARIOS = {}

SIGNED_IN_ROOT = Path("/tmp/opencode")
SIGNED_IN_MODEL = "haiku"
SIGNED_IN_MAX_TURNS = 3
SIGNED_IN_RUN_LIMIT = 115
SIGNED_IN_TURN_LIMIT = 6
SIGNED_IN_SCENARIOS = {}
ACCOUNT_KEEP = ("apiKeySource", "tokenSource", "apiProvider")
AUTH_KEEP = ("loggedIn", "authMethod", "apiProvider")
TEXT_PROMPT = "What is 17 times 23? Reply with just the number."
ALLOW_PROMPT = (
    "Use the Bash tool to run exactly: echo signed-ok. Then reply with the output."
)
DENY_PROMPT = "Use the Bash tool to run exactly: ls. Then reply with the output."
QUESTION_PROMPT = (
    "Before answering, use the AskUserQuestion tool to ask me one question "
    "with exactly two options: Blue and Red. Then reply with the option I chose."
)
INTERRUPT_PROMPT = (
    "Write a numbered list from 1 to 500, one item per line, with no other "
    "text. Do not use tools."
)
DENY_MESSAGE = "The signed-in capture does not allow this command."


def scenario(run):
    SCENARIOS[run.__name__.replace("_", "-")] = run
    return run


def signed_in_scenario(run):
    SIGNED_IN_SCENARIOS[run.__name__.replace("_", "-")] = run
    return run


def kind(frame):
    return frame.get("subtype") or frame["type"]


def lifecycle(command, state):
    return lambda frame: (
        frame["type"] == "command_lifecycle"
        and frame["command_uuid"] == command
        and frame["state"] == state
    )


class Session:
    def __init__(
        self,
        cli,
        root,
        project,
        env,
        session_id,
        record,
        resume,
        *,
        model=MODEL,
        max_turns=None,
        timeout=None,
    ):
        self.connection = "b" if resume else "a"
        self.session_id = session_id
        self.record = record
        self.frames = []
        self.deadline = time.monotonic() + timeout if timeout is not None else None
        self.fifo = root / f"in-{self.connection}"
        self.stdout = root / f"out-{self.connection}"
        self.stderr = root / f"err-{self.connection}"
        os.mkfifo(self.fifo, mode=0o600)
        self.stdout.touch()
        self.output = self.stdout.open("rb")
        arguments = [
            cli,
            "-p",
            "--input-format",
            "stream-json",
            "--output-format",
            "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--replay-user-messages",
            "--permission-prompt-tool",
            "stdio",
            "--permission-mode",
            "default",
            "--resume" if resume else "--session-id",
            session_id,
            "--model",
            model,
        ]
        if max_turns is not None:
            arguments.extend(["--max-turns", str(max_turns)])
        try:
            self.process = subprocess.Popen(
                [
                    "/bin/sh",
                    "-c",
                    'exec 3<>"$1"; shift; exec "$@" <&3 >>"$STDOUT" 2>>"$STDERR"',
                    "claude-recorder",
                    str(self.fifo),
                    *arguments,
                ],
                cwd=project,
                env={**env, "STDOUT": str(self.stdout), "STDERR": str(self.stderr)},
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
        except BaseException:
            self.output.close()
            raise

    def capture(self, direction, frame):
        self.record.append({"c": self.connection, "d": direction, "m": frame})

    def read(self):
        while True:
            offset = self.output.tell()
            line = self.output.readline()
            if not line.endswith(b"\n"):
                self.output.seek(offset)
                return
            frame = json.loads(line)
            self.frames.append(frame)
            self.capture("<", frame)

    def ensure_running(self):
        if self.process.poll() is not None:
            raise RuntimeError(f"CLI exited with {self.process.returncode}")

    def send(self, frame):
        line = (json.dumps(frame) + "\n").encode()
        deadline = time.monotonic() + 10
        while True:
            self.ensure_running()
            try:
                fd = os.open(self.fifo, os.O_WRONLY | os.O_NONBLOCK)
                break
            except OSError as error:
                if error.errno != errno.ENXIO or time.monotonic() >= deadline:
                    raise
                time.sleep(0.01)
        try:
            if len(line) > os.fpathconf(fd, "PC_PIPE_BUF"):
                raise ValueError("fixture input exceeds the FIFO atomic write limit")
            self.read()
            self.capture(">", frame)
            os.write(fd, line)
        finally:
            os.close(fd)

    def remaining(self, timeout):
        if self.deadline is None:
            return timeout
        left = self.deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError("signed-in run time limit reached")
        return min(timeout, left)

    def until(self, test, since=0, label="expected event", timeout=25):
        deadline = time.monotonic() + self.remaining(timeout)
        while True:
            self.read()
            for frame in self.frames[since:]:
                if test(frame):
                    return frame
            self.ensure_running()
            if time.monotonic() >= deadline:
                observed = ", ".join(kind(frame) for frame in self.frames[since:][-12:])
                raise TimeoutError(f"{label}; last events: {observed}")
            time.sleep(0.005)

    def control(self, subtype, *, expect="success", timeout=25, **params):
        request_id = str(uuid4())
        self.send(
            {
                "type": "control_request",
                "request_id": request_id,
                "request": {"subtype": subtype, **params},
            }
        )
        answer = self.until(
            lambda frame: (
                frame["type"] == "control_response"
                and frame["response"]["request_id"] == request_id
            ),
            label=subtype,
            timeout=timeout,
        )
        response = answer["response"]
        if response["subtype"] != expect:
            raise RuntimeError(
                f"{subtype}: {response.get('error', response['subtype'])}"
            )
        return response

    def prompt(self, text, command=None):
        command = command or str(uuid4())
        self.send(
            {
                "type": "user",
                "session_id": self.session_id,
                "uuid": command,
                "message": {"role": "user", "content": text},
                "parent_tool_use_id": None,
            }
        )
        return command

    def turn(self, text):
        start = len(self.frames)
        command = self.prompt(text)
        self.until(lifecycle(command, "completed"), start, label=text)
        return self.until(lambda frame: frame["type"] == "result", start, label=text)

    def permission(self, tool, since=0):
        request = self.until(
            lambda frame: (
                frame["type"] == "control_request"
                and frame["request"].get("tool_name") == tool
            ),
            since,
            label=tool,
        )
        self.until(
            lambda frame: (
                frame["type"] == "stream_event"
                and frame["event"]["type"] == "message_stop"
            ),
            since,
            label="end of tool-use stream",
        )
        return request

    def answer(self, request, **decision):
        self.send(
            {
                "type": "control_response",
                "response": {
                    "subtype": "success",
                    "request_id": request["request_id"],
                    "response": decision,
                },
            }
        )

    def slow(self):
        command = self.prompt("SCRIPT:slow")
        self.until(
            lambda frame: (
                frame["type"] == "stream_event"
                and frame["event"]["type"] == "content_block_delta"
            ),
            label="first slow delta",
        )
        return command

    def close(self):
        try:
            try:
                os.killpg(self.process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                self.process.wait(timeout=3)
            finally:
                # Stop any descendants that survived the shell or CLI.
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                self.process.wait()
            self.read()
        finally:
            self.output.close()


@scenario
def text(session, _project):
    session.turn("SCRIPT:text")


@scenario
def interrupt(session, _project):
    command = session.slow()
    session.control("interrupt")
    session.until(lifecycle(command, "cancelled"))


@scenario
def queue(session, _project):
    first = session.slow()
    second = session.prompt("SCRIPT:text queued")
    session.until(lifecycle(second, "queued"))
    third = session.prompt("SCRIPT:text cancelled")
    session.until(lifecycle(third, "queued"))
    response = session.control("cancel_async_message", message_uuid=third)
    if not response.get("response", {}).get("cancelled"):
        raise RuntimeError(f"queued message was not cancelled: {response}")
    session.until(lifecycle(third, "cancelled"))
    session.until(lifecycle(first, "completed"))
    session.until(lifecycle(second, "completed"))


def approved_turn(session, script, tool, decide):
    start = len(session.frames)
    command = session.prompt(f"SCRIPT:{script}")
    request = session.permission(tool, start)
    session.answer(request, **decide(request["request"]["input"]))
    session.until(lifecycle(command, "completed"), start, label=script)


def allow(arguments):
    return {"behavior": "allow", "updatedInput": arguments}


@scenario
def approval_allow(session, project):
    approved_turn(session, "sh", "Bash", allow)
    if not (project / "made.txt").is_file():
        raise RuntimeError("approved command did not create the file")


@scenario
def approval_deny(session, project):
    approved_turn(
        session,
        "deny",
        "Bash",
        lambda _: {"behavior": "deny", "message": "Keep the project unchanged."},
    )
    if (project / "denied.txt").exists():
        raise RuntimeError("denied command created a file")


@scenario
def question(session, _project):
    approved_turn(
        session,
        "ask",
        "AskUserQuestion",
        lambda arguments: allow({**arguments, "answers": {QUESTION: "Blue"}}),
    )


@scenario
def plan(session, _project):
    session.control("set_permission_mode", mode="plan")
    approved_turn(session, "plan", "ExitPlanMode", allow)


@scenario
def interrupt_pending(session, _project):
    command = session.prompt("SCRIPT:sh")
    request = session.permission("Bash")
    session.control("interrupt")
    session.until(
        lambda frame: (
            frame["type"] == "control_cancel_request"
            and frame["request_id"] == request["request_id"]
        )
    )
    session.until(lifecycle(command, "cancelled"))


@scenario
def initialize_pending(session, _project):
    command = session.prompt("SCRIPT:sh")
    request = session.permission("Bash")
    initialized = session.control("initialize")
    if not any(
        item["request_id"] == request["request_id"]
        for item in initialized["pending_permission_requests"]
    ):
        raise RuntimeError("initialize did not surface the pending permission")
    session.answer(request, **allow(request["request"]["input"]))
    session.until(lifecycle(command, "completed"))


@scenario
def resume(session, _project):
    session.turn("SCRIPT:text")
    return next(
        frame["uuid"]
        for frame in session.frames
        if frame["type"] == "user" and frame.get("isReplay")
    )


@scenario
def controls(session, _project):
    session.control("set_model", model="claude-haiku-5-5")
    session.control("set_permission_mode", mode="plan")
    session.control("get_context_usage")
    session.control("codewalk_unknown_request", expect="error")


@scenario
def write_edit(session, project):
    session.control("set_permission_mode", mode="acceptEdits")
    session.turn("SCRIPT:write")
    # Writing the file also establishes the state Claude needs to edit it.
    session.turn("SCRIPT:edit")
    if (project / "sample.txt").read_text() != "after\n":
        raise RuntimeError("the mock Edit did not update the file")


@scenario
def todo(session, _project):
    session.turn("SCRIPT:todo")


@scenario
def task(session, _project):
    session.turn("SCRIPT:task")
    session.until(
        lambda frame: frame["type"] == "assistant" and frame.get("parent_tool_use_id"),
        label="subagent assistant message",
    )
    completed = next(
        i
        for i, frame in enumerate(session.frames)
        if frame["type"] == "command_lifecycle" and frame["state"] == "completed"
    )
    # The background-task notification can wake a follow-up model turn.
    session.until(
        lambda frame: frame["type"] == "result",
        completed + 1,
        label="task notification follow-up result",
    )


@scenario
def compact(session, _project):
    session.turn("SCRIPT:text")
    session.turn("/compact")


@scenario
def goal(session, _project):
    session.turn("/goal Say that 17 times 23 is 391.")


@scenario
def error(session, _project):
    session.turn("SCRIPT:error")
    session.until(lambda frame: frame.get("subtype") == "api_retry", label="api_retry")


def isolated_environment(root, port):
    config = root / "home"
    config.mkdir(mode=0o700)
    system_home = root / "user"
    system_home.mkdir(mode=0o700)
    temp = root / "temp"
    temp.mkdir(mode=0o700)
    # Allowlist the environment: no inherited credentials, auth overrides or proxies.
    return {
        "HOME": str(system_home),
        "XDG_CONFIG_HOME": str(system_home / "config"),
        "XDG_CACHE_HOME": str(system_home / "cache"),
        "XDG_RUNTIME_DIR": str(system_home),
        "PATH": os.defpath,
        "LANG": "C.UTF-8",
        "SHELL": "/bin/sh",
        "TMPDIR": str(temp),
        "CLAUDE_CONFIG_DIR": str(config),
        "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{port}",
        "ANTHROPIC_API_KEY": "sk-ant-fake",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        "DISABLE_AUTOUPDATER": "1",
        "CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING": "true",
    }


@contextmanager
def mock(root, project):
    with MessagesServer(0, root / "requests.log", project) as server:
        worker = threading.Thread(target=server.serve_forever)
        worker.start()
        try:
            yield server.server_port
        finally:
            server.shutdown()
            worker.join()


MAX_SLUG = 200
_SLUG_RE = re.compile(r"[^a-zA-Z0-9]")
LOCAL_OR_SECRET = re.compile(
    r'(?<!/recording)/home(?:/|")|/tmp/|[^a-z0-9/]-tmp-[a-z0-9-]+'
    r"|-tmp-[a-z0-9-]+-project|claude-\d+/"
    r"|/Users/|sk-ant-|(?<![\w.+-])(?!noreply@anthropic\.com\b)[\w.+-]+@[\w.-]+\.[a-z]{2,}",
    re.IGNORECASE,
)


def _simple_hash(text):
    """The CLI's hash suffix for project directory names over 200 chars."""
    value = 0
    for char in text:
        value = ((value << 5) - value + ord(char)) & 0xFFFFFFFF
        if value >= 0x80000000:
            value -= 0x100000000
    value = abs(value)
    if value == 0:
        return "0"
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    out = []
    while value:
        out.append(digits[value % 36])
        value //= 36
    return "".join(reversed(out))


def claude_project_slug(path):
    """The directory name Claude Code gives a project: every non-alphanumeric
    character becomes a hyphen, truncated with a hash past 200 characters."""
    full = _SLUG_RE.sub("-", str(path))
    if len(full) <= MAX_SLUG:
        return full
    return f"{full[:MAX_SLUG]}-{_simple_hash(str(path))}"


def placeholders(root, project, config, system_home, temp):
    slug = claude_project_slug(project)
    return [
        (str(config), "/recording/config"),
        (str(project), "/recording/project"),
        (str(system_home), "/recording/home"),
        (str(temp), "/recording/temp"),
        (str(root), "/recording"),
        (slug, "-recording-project"),
    ]


TASK_OUTPUT = re.compile(r"/(?:tmp|recording/temp)/claude-\d+/(?:-recording-project/)?")
TASK_OUTPUT_LEFTOVER = re.compile(r"/(?:tmp|recording/temp)/claude-\d+/")


def clean_text(value, pairs):
    for old, new in pairs:
        value = value.replace(old, new)
    value = TASK_OUTPUT.sub("/recording/task-output/", value)
    return TASK_OUTPUT_LEFTOVER.sub("/recording/temp/", value)


def sanitize(record, root, project):
    pairs = placeholders(
        root,
        project,
        root / "home",
        root / "user",
        root / "temp",
    )

    def clean(value):
        if isinstance(value, dict):
            return {
                key: (
                    0
                    if key == "pid"
                    else "/recording/socket"
                    if key == "messaging_socket_path"
                    else clean(child)
                )
                for key, child in value.items()
            }
        if isinstance(value, list):
            return [clean(item) for item in value]
        if isinstance(value, str):
            return clean_text(value, pairs)
        return value

    serial = (
        "\n".join(
            json.dumps(clean(line), ensure_ascii=False, separators=(",", ":"))
            for line in record
        )
        + "\n"
    )
    if LOCAL_OR_SECRET.search(serial):
        raise RuntimeError("a local path or credential survived the sanitizer")
    return serial


def copy_transcripts(env, root, project, out):
    """Copy one run's project transcripts, with local paths replaced."""
    config = Path(env["CLAUDE_CONFIG_DIR"])
    system_home = Path(env["HOME"])
    temp = Path(env["TMPDIR"])
    projects = config / "projects"
    if not projects.is_dir():
        return 0
    pairs = [
        (old.encode(), new.encode())
        for old, new in placeholders(root, project, config, system_home, temp)
    ]
    copied = 0
    for source in sorted(projects.rglob("*")):
        if not source.is_file():
            continue
        relative = source.relative_to(config).as_posix()
        for old, new in placeholders(root, project, config, system_home, temp):
            relative = relative.replace(old, new)
        raw = source.read_bytes()
        for old, new in pairs:
            raw = raw.replace(old, new)
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            raise RuntimeError(f"transcript is not UTF-8: {source.name}")
        text = clean_text(text, [])
        match = LOCAL_OR_SECRET.search(text)
        if match:
            start = max(0, match.start() - 60)
            raise RuntimeError(
                f"a local path survived in {source.name}: "
                f"{match.group(0)!r} in {text[start : match.end() + 80]!r}"
            )
        destination = out / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(text, encoding="utf-8")
        copied += 1
    return copied


def record(cli, name, out, transcripts_out):
    with tempfile.TemporaryDirectory(prefix=f"{name}-", dir=ROOT) as directory:
        root = Path(directory)
        project = root / "project"
        project.mkdir()
        frames = []
        session_id = str(uuid4())
        with mock(root, project) as port:
            env = isolated_environment(root, port)
            try:
                session = Session(
                    cli, root, project, env, session_id, frames, resume=False
                )
                try:
                    session.control("initialize")
                    duplicate = SCENARIOS[name](session, project)
                finally:
                    session.close()
                if name == "resume":
                    session = Session(
                        cli, root, project, env, session_id, frames, resume=True
                    )
                    try:
                        session.control("initialize")
                        requests = (root / "requests.log").read_text()
                        session.prompt("SCRIPT:text", duplicate)
                        session.until(
                            lifecycle(duplicate, "completed"), label="duplicate command"
                        )
                        if (root / "requests.log").read_text() != requests:
                            raise RuntimeError("duplicate prompt called the mock again")
                    finally:
                        session.close()
            except Exception:
                for path in sorted(root.glob("err-*")) + list(
                    root.glob("requests.log")
                ):
                    print(f"{name}: {path.name}:\n{path.read_text()}", flush=True)
                raise
        (out / f"{name}.jsonl").write_text(
            sanitize(frames, root, project), encoding="utf-8"
        )
        copied = copy_transcripts(env, root, project, transcripts_out / name)
        return len(frames), copied


class TurnBudget:
    def __init__(self, limit):
        self.limit = limit
        self.count = 0
        self.prompts = []

    def spend(self, label):
        if self.count >= self.limit:
            raise RuntimeError(
                f"signed-in capture user-turn limit ({self.limit}) reached"
            )
        self.count += 1
        self.prompts.append(label)


EMAIL_RE = re.compile(
    r"(?<![\w.+-])(?!noreply@anthropic\.com\b)[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}"
)
TOKEN_RE = re.compile(
    r"sk-ant-[A-Za-z0-9_-]+"
    r"|(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}"
    r"|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"
)
BEARER_RE = re.compile(r"(?i)\b(bearer\s+)[A-Za-z0-9._~+/=-]{16,}")
SECRET_FIELD_RE = re.compile(
    r"(?i)((?:access[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key"
    r"|secret|password)[\"']?\s*[:=]\s*[\"']?)[A-Za-z0-9._~+/=-]{16,}"
)
SENSITIVE_KEY_RE = re.compile(
    r"(?i)^(email|e_mail|org_?name|organization_?name|org_?id|organization_?id"
    r"|org_?uuid|organization_?uuid|stored_?login_?organization_?uuid"
    r"|account_?id|account_?uuid|user_?id|user_?uuid)$"
)
LOCAL_CHECKS = [
    ("home path remaining", re.compile(r'(?<!/recording)/home(?:/|")', re.I)),
    ("tmp path remaining", re.compile(r"/tmp/", re.I)),
    (
        "tmp slug pattern remaining",
        re.compile(r"[^a-z0-9/]-tmp-[a-z0-9-]+", re.I),
    ),
    (
        "tmp project pattern remaining",
        re.compile(r"-tmp-[a-z0-9-]+-project", re.I),
    ),
    ("claude dir pattern remaining", re.compile(r"claude-\d+/", re.I)),
    ("Users path remaining", re.compile(r"/Users/", re.I)),
    ("anthropic key pattern remaining", re.compile(r"sk-ant-", re.I)),
]


class SignedInRedactor:
    def __init__(self, home, config, hostnames, auth):
        self.home = str(home)
        self.config = str(config)
        self.literal = {}
        self.sensitive = []
        self.slug = None
        self.root = None
        self.project = None
        for host in sorted(set(hostnames)):
            if host:
                self.add_literal(host, "recording-host", "hostname")
        self.add_auth(auth)

    def add_literal(self, old, placeholder, kind):
        if not isinstance(old, str) or not old:
            return
        if old not in self.literal:
            self.literal[old] = placeholder
            if len(old) >= 2:
                self.sensitive.append((kind, old))

    def add_auth(self, auth):
        for key, value in auth.items():
            if key in AUTH_KEEP or not isinstance(value, str) or not value:
                continue
            lower = key.lower()
            if "email" in lower:
                self.add_literal(value, "redacted-email", "owner email")
            elif "org" in lower:
                if "name" in lower:
                    self.add_literal(value, "redacted-org-name", "organization name")
                else:
                    self.add_literal(value, "redacted-org-id", "organization id")
            elif "uuid" in lower or "account" in lower or "user" in lower:
                self.add_literal(value, "redacted-account-uuid", "account uuid")

    def bind(self, root, project):
        self.root = str(root)
        self.project = str(project)
        self.slug = claude_project_slug(project)
        for old, placeholder, kind in [
            (self.config, "/recording/config", "config path"),
            (self.project, "/recording/project", "project path"),
            (self.home, "/recording/home", "home path"),
            (self.root, "/recording", "project directory"),
            (self.slug, "-recording-project", "project slug"),
        ]:
            self.add_literal(old, placeholder, kind)

    def add_account(self, value, path=()):
        if isinstance(value, dict):
            for key, child in value.items():
                if not path and key in ACCOUNT_KEEP:
                    continue
                self.add_account(child, (*path, str(key)))
            return
        if isinstance(value, list):
            for child in value:
                self.add_account(child, path)
            return
        if not isinstance(value, str) or not value:
            return
        joined = " ".join(path).lower()
        if "email" in joined:
            self.add_literal(value, "redacted-email", "owner email")
        elif "org" in joined:
            if "name" in joined:
                self.add_literal(value, "redacted-org-name", "organization name")
            else:
                self.add_literal(value, "redacted-org-id", "organization id")
        elif "user" in joined and ("uuid" in joined or "id" in joined):
            self.add_literal(value, "redacted-user-uuid", "user uuid")
        elif "uuid" in joined or "account" in joined:
            self.add_literal(value, "redacted-account-uuid", "account uuid")

    def harvest_frames(self, entries):
        def visit(value, key=None):
            if isinstance(value, dict):
                for name, child in value.items():
                    if name == "account" and isinstance(child, dict):
                        self.add_account(child)
                        continue
                    if isinstance(child, str) and SENSITIVE_KEY_RE.match(name):
                        self.add_auth({name: child})
                    visit(child, name)
            elif isinstance(value, list):
                for item in value:
                    visit(item, key)

        for entry in entries:
            visit(entry.get("m"))

    @staticmethod
    def _replace_email(match):
        value = match.group(0)
        return "redacted-email" if value.lower() != "noreply@anthropic.com" else value

    def redact(self, text):
        if not isinstance(text, str) or not text:
            return text
        keys = sorted(self.literal, key=len, reverse=True)
        if keys:
            pattern = re.compile("|".join(re.escape(key) for key in keys))
            text = pattern.sub(lambda match: self.literal[match.group(0)], text)
        text = clean_text(text, [])
        text = text.replace("/tmp/", "/recording/temp/")
        text = re.sub(r"claude-\d+/", "recording-output/", text)
        text = EMAIL_RE.sub(self._replace_email, text)
        text = TOKEN_RE.sub("redacted-token", text)
        text = text.replace("sk-ant-", "redacted-token")
        text = BEARER_RE.sub(r"\1redacted-token", text)
        text = SECRET_FIELD_RE.sub(r"\1redacted-token", text)
        return text

    def check(self, text, label):
        problems = []
        for kind, value in self.sensitive:
            if value in text:
                problems.append(kind)
        for name, pattern in LOCAL_CHECKS:
            if pattern.search(text):
                problems.append(name)
        if EMAIL_RE.search(text):
            problems.append("email pattern")
        if TOKEN_RE.search(text):
            problems.append("token pattern")
        if BEARER_RE.search(text):
            problems.append("bearer token pattern")
        if SECRET_FIELD_RE.search(text):
            problems.append("secret field pattern")
        unique = list(dict.fromkeys(problems))
        if unique:
            raise RuntimeError(
                f"redaction check failed in {label}: {', '.join(unique[:12])}"
            )

    def clean_value(self, value, key=None):
        if isinstance(value, dict):
            out = {}
            for name, child in value.items():
                if name == "pid":
                    out[name] = 0
                elif name == "messaging_socket_path":
                    out[name] = "/recording/socket"
                elif name == "account" and isinstance(child, dict):
                    out[name] = {
                        account_key: self.clean_value(account_value)
                        for account_key, account_value in child.items()
                        if account_key in ACCOUNT_KEEP
                    }
                else:
                    out[name] = self.clean_value(child, name)
            return out
        if isinstance(value, list):
            return [self.clean_value(item) for item in value]
        if isinstance(value, str):
            return self.redact(value)
        return value

    def sanitize_frames(self, entries):
        self.harvest_frames(entries)
        lines = []
        for entry in entries:
            cleaned = {
                "c": entry["c"],
                "d": entry["d"],
                "m": self.clean_value(entry["m"]),
            }
            lines.append(json.dumps(cleaned, ensure_ascii=False, separators=(",", ":")))
        serial = "\n".join(lines) + "\n"
        self.check(serial, "stream")
        return serial


def signed_in_base_environment():
    env = dict(os.environ)
    for key in (
        "CLAUDE_CONFIG_DIR",
        "ANTHROPIC_BASE_URL",
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_AUTH_TOKEN",
        "CLAUDE_CODE_OAUTH_TOKEN",
    ):
        env.pop(key, None)
    return env


def signed_in_environment(root):
    env = signed_in_base_environment()
    temp = root / "temp"
    temp.mkdir(mode=0o700, exist_ok=True)
    env["TMPDIR"] = str(temp)
    return env


def claude_auth_status(cli, env):
    result = subprocess.run(
        [cli, "auth", "status", "--json"],
        env=env,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if result.returncode != 0:
        raise RuntimeError(f"claude auth status exited with {result.returncode}")
    try:
        data = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError("claude auth status did not return JSON") from error
    if not isinstance(data, dict) or data.get("loggedIn") is not True:
        raise RuntimeError("claude is not signed in")
    return data


def auth_summary(auth):
    return {key: auth.get(key) for key in AUTH_KEEP}


def new_signed_in_root():
    SIGNED_IN_ROOT.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix="cc-signed-", dir=SIGNED_IN_ROOT))


def signed_in_transcripts(redactor, config, project, transcripts_out):
    del transcripts_out
    config = Path(config)
    slug = claude_project_slug(project)
    source = config / "projects" / slug
    files = {}
    if not source.is_dir():
        print(f"warning: no transcript directory for {slug}", flush=True)
        return files
    for path in sorted(source.rglob("*")):
        if not path.is_file():
            continue
        if path.name.startswith(".credentials"):
            continue
        relative = path.relative_to(config).as_posix()
        relative = relative.replace(slug, "-recording-project")
        try:
            text = path.read_bytes().decode("utf-8")
        except UnicodeDecodeError as error:
            raise RuntimeError(f"transcript is not UTF-8: {relative}") from error
        text = redactor.redact(text)
        redactor.check(text, f"transcript {relative}")
        files[relative] = text
    return files


class SignedInCleanup:
    def __init__(self, config):
        self.config = Path(config)
        self.before = self.snapshot()
        self.roots = []
        self.projects = []
        self.slugs = set()
        self.session_ids = set()

    def snapshot(self):
        paths = set()
        if not self.config.is_dir():
            return paths
        for root, dirs, files in os.walk(self.config):
            base = Path(root).relative_to(self.config)
            for name in dirs + files:
                paths.add((base / name).as_posix())
        return paths

    def register(self, root, project, session_id):
        self.roots.append(Path(root))
        self.projects.append(Path(project))
        self.slugs.add(claude_project_slug(project))
        self.session_ids.add(session_id)

    def cleanup(self):
        print("cleanup: scanning owner config", flush=True)
        after = self.snapshot()
        new_paths = sorted(after - self.before)
        projects = self.config / "projects"
        handled = set()
        for slug in sorted(self.slugs):
            source = projects / slug
            if not source.exists():
                continue
            print(f"cleanup: deleting transcript directory {source}", flush=True)
            for path in sorted(source.rglob("*")):
                print(f"cleanup: {path}", flush=True)
            shutil.rmtree(source)
            handled.add(f"projects/{slug}")
        for relative in new_paths:
            if relative in handled or any(
                relative.startswith(f"projects/{slug}/") for slug in self.slugs
            ):
                continue
            if any(token in relative for token in self.session_ids):
                path = self.config / relative
                if not path.exists() and not path.is_symlink():
                    continue
                if path.is_dir() and not path.is_symlink():
                    for child in sorted(path.rglob("*")):
                        print(f"cleanup: {child}", flush=True)
                    print(f"cleanup: {path}", flush=True)
                    shutil.rmtree(path)
                else:
                    print(f"cleanup: {path}", flush=True)
                    path.unlink()
            elif relative.startswith("shell-snapshots/"):
                path = self.config / relative
                if path.is_file() or path.is_symlink():
                    print(f"cleanup: {path}", flush=True)
                    path.unlink()
            else:
                print(f"cleanup: left unrelated new path {relative}", flush=True)
        for root in self.roots:
            if root.exists():
                print(
                    f"cleanup: deleting disposable project directory {root}", flush=True
                )
                shutil.rmtree(root)
        print("cleanup: done", flush=True)


def send_signed_in_prompt(session, state, text, command=None):
    state["budget"].spend(text[:32])
    return session.prompt(text, command)


def wait_signed_in_completed(session, command, start, label):
    session.until(lifecycle(command, "completed"), start, label=label, timeout=90)
    session.until(
        lambda frame: frame["type"] == "result",
        start,
        label=f"{label} result",
        timeout=30,
    )


@signed_in_scenario
def text(session, project, state):
    start = len(session.frames)
    command = send_signed_in_prompt(session, state, TEXT_PROMPT)
    wait_signed_in_completed(session, command, start, "text")
    session.control("get_context_usage", timeout=30)
    return {"prompt_uuid": command, "prompt": TEXT_PROMPT}


def signed_in_approval(session, state, prompt, decide):
    start = len(session.frames)
    command = send_signed_in_prompt(session, state, prompt)
    answered = set()
    permission = None
    arguments = {}
    while True:
        session.read()
        for frame in session.frames[start:]:
            if frame.get("type") != "control_request":
                continue
            request = frame.get("request", {})
            if request.get("subtype") != "can_use_tool":
                continue
            request_id = frame["request_id"]
            if request_id in answered:
                continue
            answered.add(request_id)
            if request.get("tool_name") == "Bash" and permission is None:
                permission = frame
                arguments = request.get("input", {})
                session.answer(frame, **decide(arguments))
            else:
                session.answer(
                    frame,
                    **{
                        "behavior": "deny",
                        "message": "Only the intended Bash call is allowed in this capture.",
                    },
                )
        completed = any(
            lifecycle(command, "completed")(frame) for frame in session.frames[start:]
        )
        result = any(frame.get("type") == "result" for frame in session.frames[start:])
        if completed and result:
            break
        session.ensure_running()
        if session.deadline is not None and time.monotonic() >= session.deadline:
            raise RuntimeError("approval turn exceeded the run time limit")
        time.sleep(0.01)
    if permission is None:
        init = next(
            (
                frame
                for frame in session.frames
                if frame.get("type") == "system" and frame.get("subtype") == "init"
            ),
            {},
        )
        observed = [kind(frame) for frame in session.frames[start:]]
        raise RuntimeError(
            "no Bash permission request; "
            f"permissionMode={init.get('permissionMode')}; "
            f"observed={', '.join(observed[:12])}"
        )
    return {
        "tool": permission["request"].get("tool_name"),
        "command": arguments.get("command"),
    }


@signed_in_scenario
def approval_allow(session, project, state):
    return signed_in_approval(
        session,
        state,
        ALLOW_PROMPT,
        lambda arguments: {"behavior": "allow", "updatedInput": arguments},
    )


@signed_in_scenario
def approval_deny(session, project, state):
    return signed_in_approval(
        session,
        state,
        DENY_PROMPT,
        lambda _arguments: {"behavior": "deny", "message": DENY_MESSAGE},
    )


@signed_in_scenario
def question(session, project, state):
    start = len(session.frames)
    command = send_signed_in_prompt(session, state, QUESTION_PROMPT)
    answered = set()
    called = False
    answers = {}
    while True:
        session.read()
        for frame in session.frames[start:]:
            if (
                frame.get("type") != "control_request"
                or frame.get("request", {}).get("subtype") != "can_use_tool"
            ):
                continue
            request_id = frame["request_id"]
            if request_id in answered:
                continue
            answered.add(request_id)
            request = frame["request"]
            if request.get("tool_name") == "AskUserQuestion":
                called = True
                arguments = request.get("input", {})
                for item in arguments.get("questions", []):
                    if not isinstance(item, dict):
                        continue
                    title = item.get("question") or item.get("header")
                    options = item.get("options")
                    if not isinstance(title, str) or not isinstance(options, list):
                        continue
                    if not options or not isinstance(options[0], dict):
                        continue
                    label = options[0].get("label")
                    if isinstance(label, str):
                        answers[title] = label
                session.answer(
                    frame,
                    **{
                        "behavior": "allow",
                        "updatedInput": {**arguments, "answers": answers},
                    },
                )
            else:
                session.answer(
                    frame,
                    **{
                        "behavior": "deny",
                        "message": "Only AskUserQuestion is allowed in this capture.",
                    },
                )
        completed = any(
            lifecycle(command, "completed")(f) for f in session.frames[start:]
        )
        result = any(f.get("type") == "result" for f in session.frames[start:])
        if completed and result:
            break
        session.ensure_running()
        if session.deadline is not None and time.monotonic() >= session.deadline:
            raise TimeoutError("question turn exceeded the run time limit")
        time.sleep(0.01)
    observed = [kind(frame) for frame in session.frames[start:]]
    return {"called": called, "answers": answers, "observed": observed}


@signed_in_scenario
def interrupt(session, project, state):
    start = len(session.frames)
    command = send_signed_in_prompt(session, state, INTERRUPT_PROMPT)
    session.until(
        lambda frame: (
            frame["type"] == "stream_event"
            and frame["event"].get("type") == "content_block_delta"
        ),
        start,
        label="first streamed delta",
        timeout=90,
    )
    session.control("interrupt", timeout=30)
    session.until(
        lifecycle(command, "cancelled"), start, label="interrupted command", timeout=30
    )
    got_result = True
    try:
        session.until(
            lambda frame: frame["type"] == "result",
            start,
            label="interrupt result",
            timeout=20,
        )
    except TimeoutError:
        got_result = False
    return {"prompt": INTERRUPT_PROMPT, "result": got_result}


@signed_in_scenario
def resume(session, project, state):
    raise RuntimeError("signed-in resume is recorded by record_signed_in")


def record_signed_in(cli, name, out, transcripts_out, state, auth, cleanup):
    home = Path(os.environ.get("HOME", str(Path.home())))
    config = Path(auth.get("configDirectory") or (home / ".claude"))
    hostnames = {
        socket.gethostname(),
        platform.node(),
        os.environ.get("HOSTNAME", ""),
    }
    if name == "resume":
        text_state = state.get("text")
        if not text_state:
            raise RuntimeError("signed-in resume requires text to run first")
        root = text_state["root"]
        project = text_state["project"]
        session_id = text_state["session_id"]
        frames = [dict(entry) for entry in text_state["entries"]]
        redactor = SignedInRedactor(home, config, hostnames, auth)
        redactor.bind(root, project)
        session = Session(
            cli,
            root,
            project,
            signed_in_environment(root),
            session_id,
            frames,
            True,
            model=SIGNED_IN_MODEL,
            max_turns=SIGNED_IN_MAX_TURNS,
            timeout=SIGNED_IN_RUN_LIMIT,
        )
        try:
            session.control("initialize", timeout=90)
            command = send_signed_in_prompt(
                session, state, TEXT_PROMPT, text_state["prompt_uuid"]
            )
            session.until(
                lifecycle(command, "completed"),
                label="resume acknowledgement",
                timeout=90,
            )
            session.read()
            model_frames = [
                frame
                for frame in session.frames
                if frame.get("type") in ("assistant", "stream_event", "result")
            ]
            if model_frames:
                raise RuntimeError("resume re-send produced model frames")
            meta = {"resumed": True, "acknowledged": command}
        finally:
            session.close()
        new_frames = session.frames
    else:
        root = new_signed_in_root()
        project = root / "project"
        project.mkdir()
        session_id = str(uuid4())
        cleanup.register(root, project, session_id)
        env = signed_in_environment(root)
        frames = []
        redactor = SignedInRedactor(home, config, hostnames, auth)
        redactor.bind(root, project)
        session = Session(
            cli,
            root,
            project,
            env,
            session_id,
            frames,
            False,
            model=SIGNED_IN_MODEL,
            max_turns=SIGNED_IN_MAX_TURNS,
            timeout=SIGNED_IN_RUN_LIMIT,
        )
        try:
            session.control("initialize", timeout=90)
            meta = SIGNED_IN_SCENARIOS[name](session, project, state)
        finally:
            session.close()
        new_frames = session.frames
        if name == "text":
            state["text"] = {
                "root": root,
                "project": project,
                "session_id": session_id,
                "entries": frames,
                "prompt_uuid": meta["prompt_uuid"],
            }
    for frame in new_frames:
        if frame.get("type") != "result":
            continue
        usage = frame.get("usage") if isinstance(frame.get("usage"), dict) else {}
        cost = frame.get("total_cost_usd", frame.get("cost_usd"))
        state["results"].append(
            {
                "scenario": name,
                "subtype": frame.get("subtype"),
                "usage": usage,
                "cost": cost,
                "num_turns": frame.get("num_turns"),
                "duration_ms": frame.get("duration_ms"),
            }
        )
    state["scenario_meta"][name] = meta
    serialized = redactor.sanitize_frames(frames)
    transcript_files = signed_in_transcripts(
        redactor, config, project, transcripts_out / name
    )
    (out / f"{name}.jsonl").write_text(serialized, encoding="utf-8")
    dest_root = transcripts_out / name
    dest_root.mkdir(parents=True, exist_ok=True)
    copied = 0
    for relative, text in transcript_files.items():
        destination = dest_root / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(text, encoding="utf-8")
        copied += 1
    return len(frames), copied, meta


def version(cli, signed_in=False):
    if signed_in:
        result = subprocess.run(
            [cli, "--version"],
            env=signed_in_base_environment(),
            capture_output=True,
            text=True,
            check=True,
            timeout=10,
        )
        return result.stdout.split()[0]
    with tempfile.TemporaryDirectory(prefix="version-", dir=ROOT) as directory:
        root = Path(directory)
        with mock(root, root) as port:
            result = subprocess.run(
                [cli, "--version"],
                cwd=root,
                env=isolated_environment(root, port),
                capture_output=True,
                text=True,
                check=True,
                timeout=10,
            )
            return result.stdout.split()[0]


def write_sums(out, transcripts_out):
    sums = [
        f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}"
        for path in sorted(out.iterdir())
        if path.name != "SHA256SUMS"
    ]
    (out / "SHA256SUMS").write_text("\n".join(sums) + "\n", encoding="utf-8")
    transcript_sums = [
        f"{hashlib.sha256(path.read_bytes()).hexdigest()}  "
        f"{path.relative_to(transcripts_out).as_posix()}"
        for path in sorted(transcripts_out.rglob("*"))
        if path.is_file() and path.name != "SHA256SUMS"
    ]
    (transcripts_out / "SHA256SUMS").write_text(
        "\n".join(transcript_sums) + "\n", encoding="utf-8"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--transcripts-out", type=Path)
    parser.add_argument("--signed-in", action="store_true")
    parser.add_argument("scenarios", nargs="*")
    args = parser.parse_args()
    catalog = SIGNED_IN_SCENARIOS if args.signed_in else SCENARIOS
    names = args.scenarios or list(catalog)
    if set(names) - catalog.keys() or len(names) != len(set(names)):
        parser.error(f"choose distinct scenarios from: {', '.join(catalog)}")
    cli = shutil.which("claude")
    if not cli:
        parser.error("claude was not found on PATH")
    if not args.signed_in:
        ROOT.mkdir(mode=0o700, exist_ok=True)
        root = ROOT.lstat()
        if (
            root.st_uid != os.getuid()
            or not stat.S_ISDIR(root.st_mode)
            or root.st_mode & 0o077
        ):
            parser.error(
                f"{ROOT} must be a private directory owned by the current user"
            )
    else:
        if "resume" in names and "text" not in names:
            parser.error("signed-in resume requires text in the same capture")
        names = (
            [name for name in names if name == "text"]
            + [name for name in names if name not in ("text", "resume")]
            + [name for name in names if name == "resume"]
        )
    args.out.mkdir(parents=True, exist_ok=True)
    if any(path.name != "README.md" for path in args.out.iterdir()):
        parser.error("--out must be empty (an existing README.md is allowed)")
    transcripts_out = args.transcripts_out
    if transcripts_out is None:
        name = args.out.name
        siblings = {
            "scenarios": "transcripts",
        }
        for prefix, replacement in siblings.items():
            if name.startswith(prefix):
                name = replacement + name[len(prefix) :]
                break
        transcripts_out = args.out.with_name(name)
    transcripts_out.mkdir(parents=True, exist_ok=True)
    if any(path.name != "README.md" for path in transcripts_out.iterdir()):
        parser.error(
            "--transcripts-out must be empty (an existing README.md is allowed)"
        )

    if args.signed_in:
        home = Path(os.environ.get("HOME", str(Path.home())))
        default_config = home / ".claude"
        cleanup = SignedInCleanup(default_config)
        state = {
            "budget": TurnBudget(SIGNED_IN_TURN_LIMIT),
            "results": [],
            "scenario_meta": {},
            "text": None,
        }
        failed = []
        auth = None
        detected_version = None
        try:
            auth = claude_auth_status(
                os.path.abspath(cli), signed_in_base_environment()
            )
            config_dir = Path(auth.get("configDirectory") or default_config)
            if config_dir != default_config:
                cleanup = SignedInCleanup(config_dir)
            detected_version = version(os.path.abspath(cli), signed_in=True)
            for name in names:
                try:
                    frames, copied, meta = record_signed_in(
                        os.path.abspath(cli),
                        name,
                        args.out,
                        transcripts_out,
                        state,
                        auth,
                        cleanup,
                    )
                    if name == "question" and not meta.get("called"):
                        observed = ", ".join(meta.get("observed", [])[-8:])
                        print(
                            "question: model did not call AskUserQuestion; "
                            f"observed: {observed}",
                            flush=True,
                        )
                    print(f"{name}: {frames} frames, {copied} transcripts", flush=True)
                except Exception as error:
                    failed.append(name)
                    print(f"{name}: FAILED {type(error).__name__}: {error}", flush=True)
        finally:
            cleanup.cleanup()
        if failed:
            return 1
        for entry in state["results"]:
            print(
                f"result {entry['scenario']}: subtype={entry['subtype']} "
                f"cost={entry['cost']} num_turns={entry['num_turns']} "
                f"duration_ms={entry['duration_ms']} "
                f"usage={json.dumps(entry['usage'], sort_keys=True)}",
                flush=True,
            )
        tokens = {}
        total_cost = 0.0
        has_cost = False

        def add_numbers(value, prefix=""):
            if isinstance(value, dict):
                for key, child in value.items():
                    add_numbers(child, f"{prefix}.{key}" if prefix else str(key))
            elif isinstance(value, (int, float)) and not isinstance(value, bool):
                tokens[prefix] = tokens.get(prefix, 0) + value

        for entry in state["results"]:
            add_numbers(entry["usage"])
            cost = entry["cost"]
            if isinstance(cost, (int, float)) and not isinstance(cost, bool):
                total_cost += float(cost)
                has_cost = True
        print(
            f"signed-in user turns used: {state['budget'].count}/{SIGNED_IN_TURN_LIMIT}",
            flush=True,
        )
        print(
            f"signed-in token totals: {json.dumps(tokens, sort_keys=True)}",
            flush=True,
        )
        print(
            f"signed-in reported cost total: {round(total_cost, 6) if has_cost else None}",
            flush=True,
        )
        (args.out / "provenance.json").write_text(
            json.dumps(
                {
                    "claude": detected_version,
                    "os": platform.system().lower(),
                    "arch": platform.machine(),
                    "recorded": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                    "topology": "stream-json over stdio, detached process with a FIFO; signed-in CLI in its default configuration",
                    "model": f"real model via signed-in Claude Code, --model {SIGNED_IN_MODEL}, --max-turns {SIGNED_IN_MAX_TURNS}",
                    "auth": auth_summary(auth),
                    "scenarios": sorted(names),
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )
        write_sums(args.out, transcripts_out)
        return 0

    detected_version = version(os.path.abspath(cli))
    failed = []
    for name in names:
        try:
            frames, copied = record(
                os.path.abspath(cli), name, args.out, transcripts_out
            )
            print(f"{name}: {frames} frames, {copied} transcripts", flush=True)
        except Exception as error:
            failed.append(name)
            print(f"{name}: FAILED {type(error).__name__}: {error}", flush=True)
    if failed:
        return 1
    (args.out / "provenance.json").write_text(
        json.dumps(
            {
                "claude": detected_version,
                "os": platform.system().lower(),
                "arch": platform.machine(),
                "recorded": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "topology": "stream-json over stdio, detached process with a FIFO",
                "model": "mock Messages API (tool/claude/mock_messages.py); no real model was called",
                "scenarios": sorted(names),
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    write_sums(args.out, transcripts_out)
    return 0


if __name__ == "__main__":
    # Unwind the per-scenario cleanup on a conventional termination signal too.
    def terminate(_signal, _frame):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, terminate)
    raise SystemExit(main())
