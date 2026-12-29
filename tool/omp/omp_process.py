"""Run omp with an isolated home and keep a sanitized transcript."""

import base64
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import signal
import struct
import subprocess
import termios
import threading
import time

FAKE_KEY = "fake-key"


class Home:
    """One throwaway home, project and configuration."""

    def __init__(self, root, omp, model_url, *, settings="", key=True):
        self.root = Path(root)
        self.omp = str(omp)
        self.home = self.root / "home"
        # Inside the throwaway home: omp also reads AGENTS.md, skills and settings
        # from every parent of the project, and stops only at the home directory.
        self.project = self.home / "project"
        self.agent = self.home / ".omp" / "agent"
        self.agent.mkdir(parents=True)
        self.project.mkdir()
        self.serial = 0
        if model_url:
            self.write_models(model_url, key)
        (self.agent / "config.yml").write_text(settings)
        natives = self.home / ".omp" / "natives"
        shared = self.root.parent / "natives"
        shared.mkdir(exist_ok=True)
        natives.symlink_to(shared)
        # Only loopback is reachable: a proxy that refuses takes everything else.
        self.env = {
            "HOME": str(self.home),
            "PATH": "/usr/local/bin:/usr/bin:/bin",
            "LANG": "C.UTF-8",
            "TERM": "xterm-256color",
            "TMPDIR": str(self.root / "tmp"),
            "XDG_CONFIG_HOME": str(self.home / ".config"),
            "XDG_DATA_HOME": str(self.home / ".local/share"),
            "XDG_STATE_HOME": str(self.home / ".local/state"),
            "XDG_CACHE_HOME": str(self.home / ".cache"),
            "HTTP_PROXY": "http://127.0.0.1:9",
            "HTTPS_PROXY": "http://127.0.0.1:9",
            "NO_PROXY": "127.0.0.1,localhost",
        }
        (self.root / "tmp").mkdir()

    def write_models(self, url, key):
        (self.agent / "models.yml").write_text(
            "providers:\n  fake:\n"
            f"    baseUrl: {url}\n    api: openai-completions\n"
            + (f"    apiKey: {FAKE_KEY}\n" if key else "    apiKey: OMP_FAKE_MISSING_KEY\n")
            + "    models:\n"
            + "".join(
                f"      - id: {name}\n        name: {title}\n        reasoning: {reasoning}\n"
                f"        input: [{kinds}]\n        contextWindow: 128000\n        maxTokens: 8192\n"
                "        cost: {input: 2, output: 10, cacheRead: 0.2, cacheWrite: 2.5}\n"
                for name, title, reasoning, kinds in (
                    ("fake-1", "Fake One", "true", "text, image"),
                    ("fake-2", "Fake Two", "false", "text"),
                )
            )
        )

    def run(self, *arguments, timeout=60, stdin="", cwd=None):
        done = subprocess.run(
            [self.omp, *arguments],
            cwd=cwd or self.project,
            env=self.env,
            input=stdin,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        return done

    def sessions(self):
        return sorted((self.agent / "sessions").rglob("*.jsonl"))

    def daemon_pids(self):
        """omp processes of this home other than the ones the recorder started."""
        found = []
        for entry in Path("/proc").iterdir():
            if not entry.name.isdigit():
                continue
            try:
                env = (entry / "environ").read_bytes()
                command = (entry / "cmdline").read_bytes().replace(b"\0", b" ").decode().strip()
            except OSError:
                continue
            if f"HOME={self.home}\0".encode() in env and self.omp in command:
                found.append((int(entry.name), command))
        return found


class Sanitizer:
    def __init__(self, home):
        root = str(home.root)
        self.pairs = [
            (str(home.project), "/work/project"),
            (str(home.home), "/home/user"),
            (home.omp, "omp"),
            (root, "/work"),
            (root.strip("/").replace("/", "-"), "work"),
            (os.environ.get("USER", "") or "<no user>", "user"),
            (os.uname().nodename, "host"),
        ]

    def text(self, value):
        for old, new in self.pairs:
            value = value.replace(old, new)
        value = re.sub(r"127\.0\.0\.1:\d+", "127.0.0.1:PORT", value)
        value = re.sub(r"[A-Za-z0-9+/=]{2000,}", "<base64 elided>", value)
        return value if len(value) < 20000 else f"{value[:80]}<{len(value)} characters elided>"

    def frame(self, value):
        if isinstance(value, dict):
            if value.get("customType") == "committed-head":
                value = {**value, "data": {"elided": "system prompt and tool catalog, about 55 kB"}}
            out = {}
            for key, item in value.items():
                if key == "systemPrompt":
                    out[key] = ["<elided>"]
                elif key == "dumpTools":
                    out[key] = [{"name": entry["name"]} for entry in item]
                else:
                    out[self.text(key)] = self.frame(item)
            return out
        if isinstance(value, (list, tuple)):
            return [self.frame(item) for item in value]
        return self.text(value) if isinstance(value, str) else value


class Omp:
    """A detached omp: input from a FIFO it holds open, output to a file."""

    def __init__(self, home, record, *arguments, name="a", cwd=None, env=None, mode=("--mode", "rpc-ui")):
        self.home = home
        self.record = record
        self.name = name
        self.frames = []
        self.chunks = {}
        self.count = 0
        home.serial += 1
        base = home.root / f"p{home.serial}"
        self.fifo, self.out, self.err = (base.with_suffix(end) for end in (".in", ".out", ".err"))
        os.mkfifo(self.fifo, 0o600)
        self.out.touch()
        self.reader = self.out.open("rb")
        self.process = subprocess.Popen(
            [
                "/bin/sh",
                "-c",
                'exec 3<>"$1"; o=$2; e=$3; shift 3; exec "$@" <&3 3>&- >>"$o" 2>>"$e"',
                "omp-recorder",
                str(self.fifo),
                str(self.out),
                str(self.err),
                home.omp,
                *mode,
                *arguments,
            ],
            cwd=cwd or home.project,
            env={**home.env, **(env or {})},
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )

    def note(self, value):
        self.record.append({"c": self.name, "dir": "note", "msg": value})

    def read(self):
        while True:
            offset = self.reader.tell()
            line = self.reader.readline()
            if not line.endswith(b"\n"):
                self.reader.seek(offset)
                return
            frame = json.loads(line)
            self.record.append({"c": self.name, "dir": "in", "msg": frame})
            if frame.get("type") == "rpc_chunk":
                parts = self.chunks.setdefault(frame["chunkId"], [])
                parts.append(base64.b64decode(frame["data"]))
                if len(parts) < frame["count"]:
                    continue
                frame = json.loads(b"".join(self.chunks.pop(frame["chunkId"])))
            self.frames.append(frame)

    def write(self, line):
        with open(self.fifo, "wb", buffering=0) as target:
            target.write(line.encode() + b"\n")

    def send(self, frame):
        self.record.append({"c": self.name, "dir": "out", "msg": frame})
        self.write(json.dumps(frame))

    def wait(self, match, timeout=60, since=0):
        end = time.monotonic() + timeout
        while True:
            self.read()
            for frame in self.frames[since:]:
                if match(frame):
                    return frame
            if self.process.poll() is not None:
                self.read()
                raise RuntimeError(f"omp exited {self.process.returncode}: {self.err.read_text()[-600:]}")
            if time.monotonic() > end:
                kinds = [frame.get("type", frame.get("method")) for frame in self.frames[since:]][-12:]
                raise TimeoutError(f"no match; last frames {kinds}")
            time.sleep(0.03)

    def kind(self, name, timeout=60, since=0, **fields):
        return self.wait(
            lambda frame: frame.get("type") == name
            and all(frame.get(key) == value for key, value in fields.items()),
            timeout,
            since,
        )

    def ready(self, negotiate=True):
        self.kind("ready")
        if negotiate:
            self.ask("negotiate_protocol", protocolVersion=2)
        return self

    def start(self, command, **fields):
        self.count += 1
        name = f"{self.name}{self.count}"
        self.send({"id": name, "type": command, **fields})
        return name

    def answer(self, name, timeout=60):
        return self.kind("response", timeout, id=name)

    def ask(self, command, timeout=60, **fields):
        return self.answer(self.start(command, **fields), timeout)

    def prompt(self, message, timeout=60, **fields):
        name = self.start("prompt", message=message, **fields)
        self.answer(name)
        return self.kind("prompt_result", timeout, id=name)

    def form(self, since, timeout=60):
        return self.wait(
            lambda frame: frame.get("type") == "extension_ui_request"
            and frame.get("method") in ("form", "select"),
            timeout,
            since,
        )

    def reply(self, request, **fields):
        self.send({"type": "extension_ui_response", "id": request["id"], **fields})

    def settle(self, seconds=0.6):
        time.sleep(seconds)
        self.read()

    def close(self, timeout=40):
        """Close stdin by ending the process: the FIFO keeps itself open."""
        if self.process.poll() is None:
            os.kill(self.process.pid, signal.SIGTERM)
            try:
                self.process.wait(timeout)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.read()
        self.note({"exit": self.process.returncode})
        return self.process.returncode


class Terminal:
    """The interactive omp on a pseudo terminal."""

    def __init__(self, home, *arguments, model=("--model", "fake/fake-1")):
        self.home = home
        self.output = b""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(home.project)
            os.execve(home.omp, [home.omp, *model, *arguments], home.env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
        threading.Thread(target=self._drain, daemon=True).start()

    def _drain(self):
        while True:
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return
            if not data:
                return
            self.output += data
            # Answer the cursor and device queries a real terminal would.
            if b"\x1b[6n" in data:
                os.write(self.fd, b"\x1b[1;1R")
            if b"\x1b[c" in data:
                os.write(self.fd, b"\x1b[?62;c")

    def type(self, value):
        os.write(self.fd, value.encode())
        time.sleep(0.7)
        os.write(self.fd, b"\r")

    def plain(self):
        value = re.sub(rb"\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b.", b" ", self.output)
        return value.decode(errors="replace")

    def close(self):
        try:
            os.kill(self.pid, signal.SIGTERM)
            for _ in range(100):
                if os.waitpid(self.pid, os.WNOHANG)[0]:
                    return
                time.sleep(0.1)
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except (ProcessLookupError, ChildProcessError):
            pass
