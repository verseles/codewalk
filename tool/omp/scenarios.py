"""The recorded scenarios, one fixture each."""

import base64
import hashlib
import json
import os
import re
import time

from omp_process import Omp, Terminal
from record_omp import MODEL, scenario

ASK_ALWAYS = ("--approval-mode", "always-ask")
YOLO = ("--approval-mode", "yolo")


@scenario
def start(stage):
    home = stage.setup()
    skill = home.agent / "skills" / "recorded"
    skill.mkdir(parents=True)
    (skill / "SKILL.md").write_text("---\nname: recorded\ndescription: A skill for the recording.\n---\nDo it.\n")
    omp = stage.launch()
    omp.ready()
    for command in ("get_state", "get_available_models", "get_available_thinking_levels", "get_available_commands"):
        omp.ask(command)
    omp.ask("set_thinking_level", level="high")
    omp.ask("set_model", provider="fake", modelId="fake-2")
    omp.ask("get_available_thinking_levels")
    omp.ask("set_model", provider="fake", modelId="nope")
    omp.ask("no_such_command")
    omp.write("{not json")
    omp.settle()
    omp.ask("get_session_stats")
    omp.close()


@scenario
def turn_plain(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.prompt("script:hello")
    omp.kind("session_settled")
    omp.ask("get_state")
    omp.close()


@scenario
def turn_stream(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.prompt("script:stream")
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    omp.prompt("script:stream")
    omp.close()


@scenario
def turn_reasoning(stage):
    stage.setup()
    omp = stage.launch("--thinking", "high").ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    omp.prompt("script:think")
    omp.ask("get_entries")
    omp.close()


@scenario
def tool_ok(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    omp.prompt("script:bash")
    omp.prompt("script:write")
    omp.close()


@scenario
def tool_fail(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    omp.prompt("script:fail")
    omp.prompt("script:read-missing")
    omp.close()


@scenario
def model_error(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.prompt("script:error")
    omp.ask("get_state")
    omp.prompt("script:hello")
    omp.close()


@scenario
def cancel(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    name = omp.start("prompt", message="script:slow")
    omp.wait(lambda f: f.get("type") == "message_update" and f["assistantMessageEvent"]["type"] == "text_delta")
    omp.ask("abort")
    omp.kind("prompt_result", id=name)
    name = omp.start("prompt", message="script:sleep")
    omp.kind("tool_execution_start")
    omp.ask("abort")
    omp.kind("prompt_result", id=name)
    omp.ask("abort")
    omp.ask("get_state")
    omp.ask("get_entries")
    omp.close()


@scenario
def queue(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    name = omp.start("prompt", message="script:sleep")
    omp.kind("tool_execution_start")
    refused = omp.start("prompt", message="script:hello without behavior")
    omp.answer(refused)
    omp.ask("follow_up", message="script:hello followed")
    omp.ask("follow_up", message="script:hello removed")
    omp.ask("get_state")
    omp.ask("remove_queued_message", message="script:hello removed", queue="followUp")
    omp.ask("remove_queued_message", message="never queued", queue="steering")
    omp.ask("steer", message="script:hello steered")
    omp.kind("prompt_result", id=name)
    omp.kind("session_settled")
    name = omp.start("prompt", message="script:sleep")
    omp.wait(lambda f: f.get("type") == "tool_execution_start", since=len(omp.frames))
    omp.ask("follow_up", message="script:hello kept back")
    omp.ask("abort_and_restore_queue")
    omp.kind("prompt_result", id=name)
    omp.close()


@scenario
def approval(stage):
    stage.setup()
    omp = stage.launch(*ASK_ALWAYS).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")

    def answered(script, **reply):
        since = len(omp.frames)
        name = omp.start("prompt", message=f"script:{script}")
        omp.reply(omp.form(since), **reply)
        omp.kind("prompt_result", id=name)

    answered("bash", value="Approve")
    answered("bash", value="Deny")
    answered("bash", cancelled=True)
    answered("bash", value="Something unknown")
    answered("bash", value="Approve bash for this session")
    omp.prompt("script:bash-again")
    answered("write", value="Approve")
    omp.close()


@scenario
def approval_two(stage):
    stage.setup()
    omp = stage.launch(*ASK_ALWAYS).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    name = omp.start("prompt", message="script:two")
    first = omp.form(0)
    omp.settle(2)
    pending = [f for f in omp.frames if f.get("method") == "select"]
    omp.note({"pendingAtOnce": len(pending)})
    if len(pending) > 1:
        omp.reply(pending[1], value="Approve")
        omp.settle(1)
        omp.reply(first, value="Deny")
    else:
        since = len(omp.frames)
        omp.reply(first, value="Approve")
        omp.reply(omp.form(since), value="Deny")
    omp.kind("prompt_result", id=name)
    # A message or an abort while a request waits.
    since = len(omp.frames)
    name = omp.start("prompt", message="script:two")
    omp.form(since)
    omp.ask("steer", message="script:hello instead")
    omp.settle(2)
    omp.ask("abort")
    omp.kind("prompt_result", id=name)
    omp.settle(2)
    omp.close()


@scenario
def approval_reattach(stage):
    stage.setup()
    omp = stage.launch(*ASK_ALWAYS).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    name = omp.start("prompt", message="script:bash")
    request = omp.form(0)
    omp.settle(1)
    since = len(omp.frames)
    omp.note("a client returns: everything it can ask for while the request waits")
    omp.ask("negotiate_protocol", protocolVersion=2)
    for command in ("get_state", "get_entries", "get_messages", "get_messages_page"):
        omp.ask(command)
    omp.ask("set_event_filter", events=None)
    omp.settle(3)
    repeated = [f for f in omp.frames[since:] if f.get("id") == request["id"] or f.get("method") == "select"]
    omp.note({"requestRepeated": len(repeated)})
    omp.reply({"id": "unknown"}, value="Approve")
    omp.settle()
    omp.reply(request, value="Approve")
    omp.kind("prompt_result", id=name)
    omp.reply(request, value="Deny")
    omp.settle()
    omp.note("the request is only in memory: a killed process leaves this file")
    name = omp.start("prompt", message="script:write")
    omp.form(len(omp.frames))
    omp.process.kill()
    omp.close()
    omp = stage.launch(*ASK_ALWAYS, "--continue", name="b").ready()
    omp.settle(2)
    omp.ask("get_state")
    omp.ask("get_entries")
    omp.close()


def asked(omp, script, **reply):
    since = len(omp.frames)
    name = omp.start("prompt", message=f"script:{script}")
    omp.reply(omp.form(since), **reply)
    return omp.kind("prompt_result", id=name)


@scenario
def ask_form(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    asked(omp, "ask-choice", data={"db": "sqlite"})
    asked(omp, "ask-choice", data={"db": "DuckDB, typed as Other"})
    full = {
        "features": ["auth", "search", "Typed as Other"],
        "ci": "yes",
        "workers": 4,
        "title": "demo",
        "notes": "two\nlines",
        "region": "us",
        "origin": "setup",
    }
    asked(omp, "ask-full", data=full)
    asked(omp, "ask-full", data={"title": "only the required one"})
    asked(omp, "ask-deck", data={"n_plus_one": True})
    omp.close()


@scenario
def ask_refused(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    asked(omp, "ask-choice", cancelled=True)
    asked(omp, "ask-full", data={"workers": 99, "title": "over the maximum"})
    asked(omp, "ask-full", data={"features": []})
    asked(omp, "ask-choice", value="the wrong reply shape")
    since = len(omp.frames)
    name = omp.start("prompt", message="script:ask-choice")
    omp.form(since)
    omp.ask("steer", message="script:hello instead of answering")
    omp.kind("prompt_result", id=name)
    omp.close()


def state(omp):
    return omp.ask("get_state")["data"]


def message_entries(omp, role):
    entries = omp.ask("get_entries")["data"]["entries"]
    return [entry["id"] for entry in entries if entry["type"] == "message" and entry["message"]["role"] == role]


@scenario
def sessions(stage):
    home = stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=[])
    omp.note({"filesBeforeAnyPrompt": len(home.sessions())})
    omp.prompt("script:hello first")
    first = state(omp)
    omp.ask("set_session_name", name="Recorded name")
    omp.ask("new_session")
    omp.note({"filesAfterNewSession": len(home.sessions())})
    omp.ask("new_session", sessionId="0a0a0a0a-0000-4000-8000-000000000001")
    omp.prompt("script:hello second")
    omp.ask("switch_session", sessionId=first["sessionId"])
    omp.ask("switch_session", sessionPath=first["sessionFile"])
    omp.ask("switch_session", sessionId="0a0a0a0a-0000-4000-8000-00000000ffff")
    omp.ask("open_session", sessionId="0a0a0a0a-0000-4000-8000-000000000001")
    omp.ask("open_session", sessionId="0a0a0a0a-0000-4000-8000-000000000002")
    state(omp)
    omp.close()


@scenario
def tree(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=[])
    omp.prompt("script:hello one")
    omp.prompt("script:hello two")
    since = omp.ask("get_entries")["data"]["leafId"]
    omp.prompt("script:hello three")
    omp.ask("get_entries", since=since)
    omp.ask("get_entries", since="ffffffff")
    page = omp.ask("get_messages_page", limit=2)["data"]
    omp.ask("get_messages_page", limit=2, cursor=page["nextCursor"])
    omp.prompt("script:hello four")
    omp.ask("get_messages_page", limit=2, cursor=page["nextCursor"])
    omp.ask("get_branch_messages")
    users = message_entries(omp, "user")
    omp.ask("navigate_tree", entryId=users[2])
    omp.ask("get_messages")
    omp.prompt("script:hello after the rewind")
    omp.ask("get_tree")
    last = omp.ask("get_entries")["data"]["leafId"]
    omp.ask("navigate_tree", entryId=users[3], summarize=True)
    omp.ask("get_entries", since=last)
    omp.ask("navigate_tree", entryId="ffffffff")
    omp.close()


@scenario
def rewind_reopen(stage):
    """Where a rewind that no prompt follows lives."""
    stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=[])
    omp.prompt("script:hello one")
    omp.prompt("script:hello two")
    path = state(omp)["sessionFile"]
    before = fingerprint(path)
    omp.ask("navigate_tree", entryId=message_entries(omp, "user")[1])
    omp.note({"fileChangedByNavigate": before != fingerprint(path)})
    omp.ask("get_entries")
    omp.close()
    omp = stage.launch("--resume", path, name="b").ready()
    omp.ask("get_messages")
    omp.prompt("script:hello three")
    omp.ask("navigate_tree", entryId=message_entries(omp, "user")[2])
    omp.ask("get_messages")
    omp.process.kill()
    omp.close()
    omp = stage.launch("--resume", path, name="c").ready()
    omp.ask("get_messages")


@scenario
def chunks(stage):
    """A history above 1 MiB on protocol v1 and v2."""
    stage.setup()
    omp = stage.launch().ready(negotiate=False)
    omp.ask("set_event_filter", events=[])
    for _ in range(4):
        omp.prompt("script:huge", timeout=120)
    omp.ask("get_entries", timeout=120)
    omp.ask("get_messages_page", timeout=120)
    omp.ask("negotiate_protocol", protocolVersion=2)
    omp.ask("get_entries", timeout=120)


@scenario
def fork_branch(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=[])
    omp.prompt("script:hello one")
    omp.prompt("script:hello two")
    original = state(omp)
    users = message_entries(omp, "user")
    omp.ask("fork")
    state(omp)
    omp.ask("switch_session", sessionPath=original["sessionFile"])
    omp.ask("fork", entryId=message_entries(omp, "assistant")[0])
    state(omp)
    omp.ask("get_messages")
    omp.ask("switch_session", sessionPath=original["sessionFile"])
    omp.ask("branch", entryId=users[1])
    state(omp)
    omp.ask("get_messages")
    omp.close()


@scenario
def compaction(stage):
    home = stage.setup(settings="compaction:\n  methodOrder: [soft]\n  keepRecentTokens: 500\n")
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=["manual_compaction_start", "manual_compaction_end", "notice"])
    omp.prompt("script:hello before the compaction")
    omp.ask("compact")
    omp.prompt("script:long")
    omp.ask("compact", timeout=120)
    omp.prompt("script:hello after the compaction")
    omp.ask("get_messages")
    omp.ask("get_entries")
    path = state(omp)["sessionFile"]
    omp.close()
    omp.note("a new process opens the same file")
    omp = stage.launch("--resume", path, name="b").ready()
    omp.ask("get_messages")
    entries = omp.ask("get_entries")["data"]["entries"]
    kinds = {}
    for entry in entries:
        kinds[entry["type"]] = kinds.get(entry["type"], 0) + 1
    omp.note({"entryTypes": kinds})
    omp.close()


def fingerprint(path):
    stat = os.stat(path)
    with open(path, "rb") as source:
        digest = hashlib.sha256(source.read()).hexdigest()[:12]
    return {"bytes": stat.st_size, "mtimeNs": stat.st_mtime_ns, "sha256": digest}


def lease(home, *ids):
    done = home.run("session", "lease", "--json", "--", *ids)
    return json.loads(done.stdout) if done.returncode == 0 else {"error": done.stderr[-300:]}


@scenario
def read_only(stage):
    """Opening a session to read it: writes, lease, daemon and model calls."""
    home = stage.setup()
    writer = stage.launch(name="writer").ready()
    writer.ask("set_event_filter", events=[])
    writer.prompt("script:hello kept")
    saved = state(writer)
    path = saved["sessionFile"]
    writer.close()

    def look(when):
        stage.note(
            {
                "when": when,
                "file": fingerprint(path),
                "files": len(home.sessions()),
                "modelRequests": len(stage.model.requests),
                "daemon": [command for _, command in home.daemon_pids() if "rpc-ui" not in command],
            }
        )

    look("closed")
    omp = stage.launch("--resume", path, name="resume").ready()
    omp.settle(2)
    omp.ask("get_entries")
    omp.ask("get_state")
    look("after --resume, get_entries and get_state")
    omp.ask("get_session_lease", sessionIds=[saved["sessionId"]])
    look("after get_session_lease")
    omp.close()
    look("after the reader ended")
    omp = stage.launch(name="open").ready()
    omp.ask("open_session", sessionId=saved["sessionId"])
    omp.ask("get_entries")
    omp.settle(2)
    look("after open_session in a fresh process")
    omp.close()
    look("after that reader ended")
    omp = stage.launch("--resume", path, model=False, name="default").ready()
    omp.ask("get_state")
    omp.settle(2)
    look("after --resume without --model")
    omp.close()
    look("after that reader ended")
    stage.note({"lease command": lease(home, saved["sessionId"])})
    look("after omp session lease")


TUI_SETTINGS = "setupVersion: 3\n"


def terminal_turn(home, tui, message, count):
    """Type a prompt and wait until this home's sessions hold `count` assistant messages."""
    tui.type(message)
    end = time.monotonic() + 40
    while time.monotonic() < end:
        found = sum(path.read_text().count('"role":"assistant"') for path in home.sessions())
        if found >= count:
            time.sleep(0.5)
            return
        time.sleep(0.3)
    raise TimeoutError("terminal turn: " + tui.plain()[-1500:])


def files(home):
    out = []
    for path in home.sessions():
        entries = [json.loads(line) for line in path.read_text().splitlines()]
        header = next(entry for entry in entries if entry["type"] == "session")
        out.append(
            {
                "file": path.name,
                "id": header["id"],
                "parentSession": header.get("parentSession"),
                "messages": [
                    f"{entry['message']['role']}: {entry['message']['content'][0]['text']}"
                    for entry in entries
                    if entry["type"] == "message" and entry["message"]["content"]
                ],
            }
        )
    return out


@scenario
def own_two_rpc(stage):
    """Two RPC processes on one session; omp starts its daemon by itself."""
    home = stage.setup()
    one = stage.launch(name="one").ready()
    one.ask("set_event_filter", events=["notice"])
    one.prompt("script:hello from one")
    path = state(one)["sessionFile"]
    two = stage.launch("--resume", path, name="two").ready()
    two.ask("set_event_filter", events=["notice"])
    two.settle(1)
    state(two)
    two.prompt("script:hello from two")
    state(two)
    one.prompt("script:hello from one again")
    state(one)
    stage.note({"lease": lease(home, state(one)["sessionId"], state(two)["sessionId"])})
    stage.note({"files": files(home)})
    three = stage.launch(name="three").ready()
    three.ask("set_event_filter", events=[])
    three.ask("switch_session", sessionPath=path)
    state(three)
    three.prompt("script:hello from three")
    state(three)


@scenario
def own_no_daemon(stage):
    """The same with a daemon that cannot start."""
    home = stage.setup()
    # A directory where the daemon would bind its socket.
    (home.home / ".omp/run/daemon/daemon.sock").mkdir(parents=True)
    one = stage.launch(name="one").ready()
    one.ask("set_event_filter", events=["notice"])
    one.prompt("script:hello from one")
    path = state(one)["sessionFile"]
    two = stage.launch("--resume", path, name="two").ready()
    two.ask("set_event_filter", events=["notice"])
    two.prompt("script:hello from two")
    state(two)
    one.prompt("script:hello from one again")
    state(one)
    one.ask("get_session_lease", sessionIds=[state(one)["sessionId"]])
    stage.note({"lease": lease(home, state(one)["sessionId"])})
    stage.note({"files": files(home), "daemon": any("worker_daemon" in command for _, command in home.daemon_pids())})
    one.ask("get_entries")


@scenario
def own_terminal_first(stage):
    home = stage.setup(settings=TUI_SETTINGS)
    tui = Terminal(home)
    stage.terminals.append(tui)
    time.sleep(8)
    terminal_turn(home, tui, "script:hello from the terminal", 1)
    path = home.sessions()[0]
    session = files(home)[0]["id"]
    stage.note({"lease": lease(home, session)})
    omp = stage.launch("--resume", str(path), name="rpc").ready()
    omp.settle(1)
    state(omp)
    omp.prompt("script:hello from rpc")
    state(omp)
    terminal_turn(home, tui, "script:hello from the terminal again", 4)
    stage.note({"files": files(home)})
    omp.close()
    tui.close()
    stage.note({"lease after both ended": lease(home, session)})


@scenario
def own_rpc_first(stage):
    home = stage.setup(settings=TUI_SETTINGS)
    omp = stage.launch(name="rpc").ready()
    omp.prompt("script:hello from rpc")
    path = state(omp)["sessionFile"]
    omp.close()
    omp = stage.launch("--resume", path, name="reader").ready()
    omp.ask("get_entries")
    stage.note("the reader only opened the session; a terminal now continues it")
    tui = Terminal(home, "--resume", path)
    stage.terminals.append(tui)
    time.sleep(8)
    terminal_turn(home, tui, "script:hello from the terminal", 2)
    stage.note({"files": files(home)})
    screen = tui.plain()
    stage.note({"terminal notice": sorted({line.strip() for line in re.split(r"[\r\n]", screen) if "elsewhere" in line or "another" in line or "saved to" in line})[:4]})
    omp.prompt("script:hello from the reader")
    stage.note({"files": files(home)})


@scenario
def own_daemon_lost(stage):
    """The daemon is killed while a process owns a session."""
    home = stage.setup()
    one = stage.launch(name="one").ready()
    one.ask("set_event_filter", events=["notice"])
    one.prompt("script:hello from one")
    path = state(one)["sessionFile"]
    for pid, command in home.daemon_pids():
        if "worker_daemon" in command:
            os.kill(pid, 9)
    time.sleep(1)
    stage.note({"lease right after the daemon was killed": lease(home, state(one)["sessionId"])})
    one.prompt("script:hello from one again")
    two = stage.launch("--resume", path, name="two").ready()
    two.prompt("script:hello from two")
    state(two)
    stage.note({"lease": lease(home, state(one)["sessionId"]), "files": files(home)})


def spawned(omp, script, level):
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    omp.ask("set_subagent_subscription", level=level)
    name = omp.start("prompt", message=f"script:{script}")
    omp.wait(lambda f: f.get("type") == "subagent_lifecycle" and f["payload"]["status"] == "started")
    return name


@scenario
def subagent(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    name = spawned(omp, "task", "events")
    omp.ask("get_subagents")
    omp.kind("prompt_result", id=name)
    omp.kind("session_settled", timeout=90)
    omp.ask("get_subagents")
    omp.ask("get_subagent_messages", subagentId="OmpWorker")
    omp.ask("get_session_stats")
    omp.ask("get_state")


@scenario
def subagent_cancel(stage):
    stage.setup()
    omp = stage.launch(*YOLO).ready()
    name = spawned(omp, "task-slow", "progress")
    omp.kind("prompt_result", id=name)
    omp.settle(2)
    worker = omp.ask("get_subagents")["data"]["subagents"][0]["id"]
    first = omp.ask("get_subagent_messages", subagentId=worker)["data"]
    omp.ask("steer_subagent", subagentId=worker, message="script:worker-slow steered")
    omp.settle(1)
    omp.ask("get_subagent_messages", subagentId=worker, fromByte=first["nextByte"])
    omp.ask("cancel_subagent", subagentId=worker)
    omp.ask("cancel_subagent", subagentId=worker)
    omp.kind("session_settled", timeout=90)
    omp.ask("get_subagents")
    omp.ask("steer_subagent", subagentId=worker, message="too late")


@scenario
def session_file(stage):
    """The saved file itself, for a client that reads without starting omp."""
    home = stage.setup(settings="compaction:\n  methodOrder: [soft]\n  keepRecentTokens: 500\n")
    omp = Omp(home, [], *MODEL, *YOLO, name="writer")
    stage.processes.append(omp)
    omp.ready()
    omp.prompt("script:bash")
    omp.ask("set_session_name", name="Recorded name")
    omp.ask("compact")
    omp.prompt("script:hello after the compaction")
    omp.close()
    for line in home.sessions()[0].read_text().splitlines():
        stage.record.append({"c": "file", "dir": "in", "msg": shortened(json.loads(line))})


def shortened(value):
    """Prompts and tool catalogs that a session file repeats in full."""
    if isinstance(value, dict):
        return {key: shortened(item) for key, item in value.items()}
    if isinstance(value, list):
        return [shortened(item) for item in value]
    if isinstance(value, str) and len(value) > 1200:
        return f"{value[:80]}<{len(value)} characters elided>"
    return value


@scenario
def usage(stage):
    stage.setup()
    omp = stage.launch("--thinking", "high").ready()
    omp.ask("set_event_filter", events=["message_end"])
    omp.prompt("script:think")
    omp.ask("get_session_stats")
    omp.prompt("script:hello")
    omp.ask("get_session_stats")
    omp.ask("get_state")
    omp.ask("compact")
    omp.ask("get_session_stats")
    omp.ask("get_state")


PNG = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
)
PDF = base64.b64encode(
    b"%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[]/Count 0>>endobj\n"
    b"trailer<</Root 1 0 R>>\n%%EOF\n"
).decode()


def sent_images(stage):
    """What the last model request carried besides text."""
    out = []
    for message in stage.model.requests[-1]["body"]["messages"]:
        if message["role"] == "user" and isinstance(message["content"], list):
            out.append([part if part["type"] != "text" else {"type": "text", "text": part["text"][:200]} for part in message["content"]])
    return out


@scenario
def images(stage):
    stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=["message_end", "notice"])
    omp.prompt("script:hello with an image", images=[{"type": "image", "mimeType": "image/png", "data": PNG}])
    stage.note({"modelReceived": sent_images(stage)})
    omp.prompt("script:hello with a pdf", images=[{"type": "image", "mimeType": "application/pdf", "data": PDF}])
    stage.note({"modelReceived": sent_images(stage)})
    omp.prompt("script:hello with a broken image", images=[{"type": "image", "mimeType": "image/png", "data": "AAAA"}])
    stage.note({"modelReceived": sent_images(stage)})
    omp.ask("set_model", provider="fake", modelId="fake-2")
    omp.prompt("script:hello, text only model", images=[{"type": "image", "mimeType": "image/png", "data": PNG}])
    stage.note({"modelReceived": sent_images(stage)})
    omp.ask("get_entries")


def summary(frame):
    """Startup answers without the parts other fixtures already hold."""
    if frame.get("command") == "get_state":
        model = frame.get("data", {}).get("model") or {}
        return {**frame, "data": {"model": f"{model.get('provider')}/{model.get('id')}", "elided": True}}
    if frame.get("type") == "available_commands_update":
        return {"type": frame["type"], "elided": True}
    return frame


@scenario
def start_failures(stage):
    home = stage.setup()

    def attempt(label, *arguments, env=None, cwd=None, stdin="", mode=("--mode", "rpc-ui")):
        saved = dict(home.env)
        home.env.update(env or {})
        try:
            done = home.run(*mode, *arguments, stdin=stdin, cwd=cwd)
            stage.note(
                {
                    "case": label,
                    "arguments": list(arguments),
                    "exit": done.returncode,
                    "stdout": [summary(json.loads(line)) for line in done.stdout.splitlines()],
                    "stderr": done.stderr[-1500:],
                }
            )
        except Exception as error:
            stage.note({"case": label, "arguments": list(arguments), "failed": repr(error)[:600]})
        home.env.clear()
        home.env.update(saved)

    ask = json.dumps({"id": "1", "type": "get_state"}) + "\n"
    prompt = json.dumps({"id": "1", "type": "prompt", "message": "script:hello"}) + "\n"
    attempt("end of input is a clean exit", *MODEL, stdin=ask)
    attempt("a prompt just before the end of input", *MODEL, stdin=prompt)
    attempt("unknown model", "--model", "fake/nope", stdin=ask + prompt)
    attempt("unknown provider", "--model", "nobody/nope", stdin=ask + prompt)
    attempt("missing directory", *MODEL, "--cwd", str(home.root / "missing"), stdin=ask)
    attempt("unknown flag", "--no-such-flag", stdin=ask)
    attempt("unknown session", *MODEL, "--resume", "0a0a0a0a-0000-4000-8000-00000000ffff", stdin=ask)
    attempt("unknown approval mode", *MODEL, "--approval-mode", "never", stdin=ask)
    attempt("unknown thinking level", *MODEL, "--thinking", "extreme", stdin=ask)
    attempt("daemon directory that cannot be created", *MODEL, env={"OMP_DAEMON_DIR": "/dev/null/daemon"}, stdin=ask)
    first = stage.launch("--session-id", "0a0a0a0a-0000-4000-8000-000000000003", name="kept").ready()
    first.prompt("script:hello")
    first.close()
    attempt("built-in provider without a key", "--model", "anthropic/claude-sonnet-4-5", stdin=ask + prompt)
    (home.agent / "models.yml").unlink()
    attempt("no provider at all", stdin=ask + prompt)
    attempt("provider gone, resume", "--resume", "0a0a0a0a-0000-4000-8000-000000000003", stdin=ask + prompt)
    attempt("no provider, open_session", *(), stdin=json.dumps({"id": "1", "type": "open_session", "sessionId": "0a0a0a0a-0000-4000-8000-000000000003"}) + "\n")
    home.env["ANTHROPIC_API_KEY"] = "fake-key"
    attempt("provider gone, resume, another provider has a key", "--resume", "0a0a0a0a-0000-4000-8000-000000000003", stdin=ask)


@scenario
def yolo_live(stage):
    """Can the approval mode change in a live process?"""
    home = stage.setup()
    omp = stage.launch(*ASK_ALWAYS).ready()
    omp.ask("set_event_filter", events=["tool_execution_end", "notice", "config_warnings_changed"])

    def asks(label):
        since = len(omp.frames)
        name = omp.start("prompt", message="script:bash-again")
        seen = omp.wait(lambda f: f.get("method") == "select" or f.get("type") == "prompt_result", since=since)
        if seen.get("method") == "select":
            omp.reply(seen, value="Approve")
            omp.kind("prompt_result", id=name)
        omp.note({"after": label, "asked": seen.get("method") == "select"})

    asks("--approval-mode always-ask")
    omp.ask("set_approval_mode", mode="yolo")
    omp.prompt("/yolo")
    asks("the prompt /yolo")
    omp.prompt("/settings set tools.approvalMode yolo")
    asks("the prompt /settings set")
    (home.agent / "config.yml").write_text("tools:\n  approvalMode: yolo\n")
    omp.settle(4)
    asks("config.yml rewritten")
    omp.close()
    (home.agent / "config.yml").write_text("tools:\n  approvalMode: always-ask\n")
    omp = stage.launch(name="config").ready()
    omp.ask("set_event_filter", events=["tool_execution_end", "notice", "config_warnings_changed"])
    asks("started without the flag, config.yml says always-ask")
    (home.agent / "config.yml").write_text("tools:\n  approvalMode: yolo\n")
    omp.settle(4)
    asks("config.yml rewritten to yolo")
    (home.agent / "config.yml").write_text("tools:\n  approvalMode: always-ask\n")
    omp.settle(4)
    asks("config.yml rewritten to always-ask")
    omp.close()
    overlay = home.root / "overlay.yml"
    overlay.write_text("tools:\n  approvalMode: always-ask\n")
    omp = stage.launch("--config", str(overlay), name="overlay").ready()
    omp.ask("set_event_filter", events=["tool_execution_end", "notice", "config_warnings_changed"])
    asks("started with --config overlay.yml, always-ask")
    overlay.write_text("tools:\n  approvalMode: yolo\n")
    omp.settle(4)
    asks("overlay.yml rewritten to yolo")
    since = len(omp.frames)
    overlay.write_text("tools:\n  approvalMode: always-ask\n")
    omp.settle(4)
    name = omp.start("prompt", message="script:bash-again")
    seen = omp.wait(lambda f: f.get("method") == "select" or f.get("type") == "prompt_result", since=since)
    omp.note({"after": "overlay.yml back to always-ask", "asked": seen.get("method") == "select"})
    if seen.get("method") == "select":
        overlay.write_text("tools:\n  approvalMode: yolo\n")
        omp.settle(4)
        done = any(f.get("type") == "prompt_result" and f.get("id") == name for f in omp.frames)
        omp.note({"after": "overlay.yml to yolo with that request pending", "requestWentAway": done})
        omp.reply(seen, value="Approve")
        omp.kind("prompt_result", id=name)


@scenario
def acp(stage):
    """initialize and session/list, with sessions made over RPC and in a terminal."""
    home = stage.setup(settings=TUI_SETTINGS)
    tui = Terminal(home)
    stage.terminals.append(tui)
    time.sleep(8)
    terminal_turn(home, tui, "script:hello from the terminal", 1)
    tui.close()
    maker = Omp(home, [], *MODEL, name="maker")
    stage.processes.append(maker)
    maker.ready()
    for number in range(52):
        maker.prompt(f"script:hello number {number}")
        if number == 51:
            maker.ask("set_session_name", name="A name given over RPC")
        maker.ask("new_session")
    maker.ask("get_state")
    other = home.home / "other"
    other.mkdir()
    elsewhere = Omp(home, [], *MODEL, name="elsewhere", cwd=other)
    stage.processes.append(elsewhere)
    elsewhere.ready()
    elsewhere.prompt("script:hello from another directory")
    elsewhere.close()
    stage.note({"files": len(home.sessions()), "one terminal session, 52 over RPC, one empty and still open, one in another directory": True})
    before = [fingerprint(path) for path in home.sessions()]
    client = Omp(home, stage.record, name="acp", mode=("acp",))
    stage.processes.append(client)

    def call(number, method, params):
        client.send({"jsonrpc": "2.0", "id": number, "method": method, "params": params})
        return client.wait(lambda f: f.get("id") == number and "method" not in f)

    started = time.monotonic()
    call(1, "initialize", {"protocolVersion": 1, "clientCapabilities": {}, "clientInfo": {"name": "codewalk", "version": "0"}})
    stage.note({"secondsToInitialize": round(time.monotonic() - started, 1)})
    first = call(2, "session/list", {})
    call(3, "session/list", {"cursor": first["result"].get("nextCursor")})
    call(4, "session/list", {"cwd": str(other)})
    call(5, "session/list", {"cwd": str(home.root / "missing")})
    call(6, "session/list", {"cursor": "not a cursor"})
    stage.note({"filesChangedByListing": before != [fingerprint(path) for path in home.sessions()]})


def health(omp):
    with open(f"/proc/{omp.process.pid}/status") as source:
        fields = dict(line.split(":", 1) for line in source)
    with open(f"/proc/{omp.process.pid}/stat") as source:
        ticks = source.read().rsplit(")", 1)[1].split()
    return {
        "rssMiB": int(fields["VmRSS"].split()[0]) // 1024,
        "cpuSeconds": (int(ticks[11]) + int(ticks[12])) / os.sysconf("SC_CLK_TCK"),
        "outputBytes": omp.out.stat().st_size,
        "daemon": any("worker_daemon" in command for _, command in omp.home.daemon_pids()),
    }


@scenario
def detached(stage):
    """Ten minutes without a client: one idle process, one with a pending approval."""
    stage.setup()
    idle = stage.launch(name="idle").ready()
    idle.ask("set_event_filter", events=[])
    idle.prompt("script:hello")
    idle.settle(1)
    waiting = stage.launch(*ASK_ALWAYS, name="waiting").ready()
    waiting.ask("set_event_filter", events=["tool_execution_end"])
    name = waiting.start("prompt", message="script:bash")
    request = waiting.form(0)
    waiting.settle(1)
    for minute in (0, 1, 5, 10):
        if minute:
            time.sleep({1: 60, 5: 240, 10: 300}[minute])
        stage.note({"minute": minute, "idle": health(idle), "waiting": health(waiting)})
    idle.ask("get_session_lease", sessionIds=[state(idle)["sessionId"], state(waiting)["sessionId"]])
    idle.prompt("script:hello after ten minutes")
    waiting.reply(request, value="Approve")
    waiting.kind("prompt_result", id=name)


def timed_lease(home, session, since):
    began = time.monotonic()
    seen = lease(home, session)
    return {"after": round(began - since, 2), "took": round(time.monotonic() - began, 2), **seen}


@scenario
def new_lease(stage):
    """How the lease of a session reads from its start on: new and unwritten, written, resumed, copied."""
    home = stage.setup()
    session = "0a0a0a0a-0000-4000-8000-0000000000aa"
    stage.note({"before anything ran": lease(home, session)})
    omp = stage.launch("--session-id", session, name="new").ready()
    since = time.monotonic()
    state(omp)
    omp.ask("get_session_lease", sessionIds=[session])
    for wait in (0, 0, 1, 2):
        time.sleep(wait)
        stage.note({"new and unwritten": timed_lease(home, session, since)})
    stage.note({"files": files(home)})
    omp.prompt("script:hello")
    since = time.monotonic()
    for wait in (0, 1):
        time.sleep(wait)
        stage.note({"after its first turn": timed_lease(home, session, since)})
    path = state(omp)["sessionFile"]
    copy = stage.launch("--fork", path, name="copy").ready()
    copied = state(copy)["sessionId"]
    since = time.monotonic()
    for wait in (0, 1):
        time.sleep(wait)
        stage.note({"the copy, unwritten": timed_lease(home, copied, since)})
    copy.prompt("script:hello from the copy")
    stage.note({"files": files(home)})
    copy.close()
    omp.close()
    stage.note({"after it ended": lease(home, session)})
    for _ in range(3):
        again = stage.launch("--resume", path, name="again").ready()
        since = time.monotonic()
        for wait in (0, 0.2, 0.5, 1):
            time.sleep(wait)
            stage.note({"resumed": timed_lease(home, session, since)})
        again.close()


@scenario
def new_lease_no_daemon(stage):
    """The same with a daemon that cannot start, and what `omp ps` says then."""
    home = stage.setup()
    session = "0a0a0a0a-0000-4000-8000-0000000000ab"
    listed = home.run("ps", "--json", "--plain")
    stage.note({"omp ps before any daemon": [listed.returncode, listed.stdout[:300], listed.stderr[:300]]})
    (home.home / ".omp/run/daemon/daemon.sock").mkdir(parents=True)
    listed = home.run("ps", "--json", "--plain")
    stage.note({"omp ps, broken daemon": [listed.returncode, listed.stdout[:300], listed.stderr[:300]]})
    omp = stage.launch("--session-id", session, name="new").ready()
    since = time.monotonic()
    state(omp)
    omp.ask("get_session_lease", sessionIds=[session])
    for wait in (0, 1, 2, 3):
        time.sleep(wait)
        stage.note({"new and unwritten": timed_lease(home, session, since)})
    omp.prompt("script:hello")
    time.sleep(2)
    stage.note({"after its first turn": timed_lease(home, session, since)})
    omp.close()


@scenario
def config_delay(stage):
    """How soon a --config file replaced by a rename applies to the prompt sent after it."""
    home = stage.setup()
    overlay = home.root / "overlay.yml"

    def replace(mode):
        fresh = home.root / "overlay.new"
        fresh.write_text(f"tools:\n  approvalMode: {mode}\n")
        os.replace(fresh, overlay)

    replace("yolo")
    omp = stage.launch("--config", str(overlay)).ready()
    omp.ask("set_event_filter", events=["notice", "config_warnings_changed"])
    for delay in (0, 0, 0, 0.05, 0.1, 0.25, 0.5, 1, 2):
        for before, after in (("yolo", "always-ask"), ("always-ask", "yolo")):
            replace(before)
            omp.settle(4)
            since = len(omp.frames)
            replace(after)
            time.sleep(delay)
            name = omp.start("prompt", message="script:bash-again")
            seen = omp.wait(lambda f: f.get("method") == "select" or f.get("type") == "prompt_result", since=since)
            if seen.get("method") == "select":
                omp.reply(seen, value="Approve")
                omp.kind("prompt_result", id=name)
            omp.note({"to": after, "delay": delay, "asked": seen.get("method") == "select"})
    omp.close()


@scenario
def external_append(stage):
    """An idle run whose file another program wrote to, as an older omp without leases does."""
    home = stage.setup()
    omp = stage.launch().ready()
    omp.ask("set_event_filter", events=["notice"])
    omp.prompt("script:hello")
    path = home.sessions()[0]
    last = [json.loads(line) for line in path.read_text().splitlines()][-1]["id"]
    omp.ask("get_entries", since=last)
    with path.open("a") as file:
        file.write(json.dumps({
            "type": "message", "id": "feedf00d", "parentId": last, "timestamp": "2026-12-28T00:00:00.000Z",
            "message": {"role": "user", "content": [{"type": "text", "text": "from another program"}], "timestamp": 1798400000000},
        }) + "\n")
    omp.ask("get_entries", since="feedf00d")
    omp.prompt("script:hello again")
    stage.note({"files": files(home)})
    omp.close()


@scenario
def steer_prompt(stage):
    """`prompt` with `streamingBehavior`: taken back by a stop, and read by the agent. A command omp runs itself."""
    home = stage.setup()
    stage.note({"--version": home.run("--version").stdout})
    omp = stage.launch(*YOLO).ready()
    omp.ask("set_event_filter", events=None, messageUpdates="delta")
    first = omp.start("prompt", message="script:sleep")
    omp.kind("tool_execution_start")
    second = omp.start("prompt", message="script:hello steered", streamingBehavior="steer")
    omp.kind("prompt_result", id=second)
    omp.kind("prompt_result", id=first)
    omp.kind("session_settled")
    since = len(omp.frames)
    first = omp.start("prompt", message="script:slow")
    omp.wait(lambda f: f.get("type") == "message_update", since=since)
    second = omp.start("prompt", message="script:hello taken back", streamingBehavior="steer")
    omp.answer(second)
    omp.ask("abort_and_restore_queue")
    omp.kind("prompt_result", id=first)
    omp.settle(2)
    omp.ask("prompt", message="/session info")
    omp.settle(1)
    omp.prompt("script:hello after it", streamingBehavior="steer")
    omp.close()
