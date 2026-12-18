"""Signed-in Claude Code capture mode for record_claude.py."""

import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import tempfile
import time
from uuid import uuid4

_SHARED = None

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


def signed_in_scenario(run):
    SIGNED_IN_SCENARIOS[run.__name__.replace("_", "-")] = run
    return run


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
        self.slug = _SHARED.project_slug(project)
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
        text = _SHARED.clean_text(text, [])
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
    slug = _SHARED.project_slug(project)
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
        self.slugs.add(_SHARED.project_slug(project))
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
    session.until(
        _SHARED.lifecycle(command, "completed"), start, label=label, timeout=90
    )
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
            _SHARED.lifecycle(command, "completed")(frame)
            for frame in session.frames[start:]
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
        observed = [_SHARED.kind(frame) for frame in session.frames[start:]]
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
            _SHARED.lifecycle(command, "completed")(f) for f in session.frames[start:]
        )
        result = any(f.get("type") == "result" for f in session.frames[start:])
        if completed and result:
            break
        session.ensure_running()
        if session.deadline is not None and time.monotonic() >= session.deadline:
            raise TimeoutError("question turn exceeded the run time limit")
        time.sleep(0.01)
    observed = [_SHARED.kind(frame) for frame in session.frames[start:]]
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
        _SHARED.lifecycle(command, "cancelled"),
        start,
        label="interrupted command",
        timeout=30,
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
        session = _SHARED.session(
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
                _SHARED.lifecycle(command, "completed"),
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
        session = _SHARED.session(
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


def signed_in_names(names):
    if "resume" in names and "text" not in names:
        raise ValueError("signed-in resume requires text in the same capture")
    return (
        [name for name in names if name == "text"]
        + [name for name in names if name not in ("text", "resume")]
        + [name for name in names if name == "resume"]
    )


def signed_in_version(cli):
    result = subprocess.run(
        [cli, "--version"],
        env=signed_in_base_environment(),
        capture_output=True,
        text=True,
        check=True,
        timeout=10,
    )
    return result.stdout.split()[0]


def run_signed_in(cli, names, out, transcripts_out, shared):
    global _SHARED
    _SHARED = shared
    names = signed_in_names(names)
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
        auth = claude_auth_status(os.path.abspath(cli), signed_in_base_environment())
        config_dir = Path(auth.get("configDirectory") or default_config)
        if config_dir != default_config:
            cleanup = SignedInCleanup(config_dir)
        detected_version = signed_in_version(os.path.abspath(cli))
        for name in names:
            try:
                frames, copied, meta = record_signed_in(
                    os.path.abspath(cli),
                    name,
                    out,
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
    (out / "provenance.json").write_text(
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
    _SHARED.write_sums(out, transcripts_out)
    return 0
