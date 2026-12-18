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
from types import SimpleNamespace
from uuid import uuid4

from mock_messages import MessagesServer, QUESTION

from record_claude_signed_in import (
    SIGNED_IN_SCENARIOS,
    run_signed_in,
    signed_in_names,
    signed_in_version,
)


ROOT = Path("/tmp/opencode/cc-rec")
MODEL = "claude-sonnet-5-5"
SCENARIOS = {}



def scenario(run):
    SCENARIOS[run.__name__.replace("_", "-")] = run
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




def version(cli, signed_in=False):
    if signed_in:
        return signed_in_version(cli)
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
        try:
            names = signed_in_names(names)
        except ValueError as error:
            parser.error(str(error))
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
        shared = SimpleNamespace(
            session=Session,
            lifecycle=lifecycle,
            kind=kind,
            project_slug=claude_project_slug,
            clean_text=clean_text,
            write_sums=write_sums,
        )
        return run_signed_in(
            os.path.abspath(cli),
            names,
            args.out,
            transcripts_out,
            shared,
        )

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
