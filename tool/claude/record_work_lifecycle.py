#!/usr/bin/env python3
"""Record work and lifecycle scenarios against the isolated Messages mock."""

import json
from pathlib import Path
import platform
import tempfile
import time
from uuid import uuid4

import record_claude as recorder


@recorder.scenario
def usage(session, _project):
    for _ in range(2):
        session.turn("SCRIPT:text")
        session.control("get_context_usage")


@recorder.scenario
def rate_limit(session, _project):
    session.turn("SCRIPT:ratelimit")
    session.until(lambda frame: frame.get("subtype") == "api_retry")


@recorder.scenario
def todo_tools(session, _project):
    session.turn("SCRIPT:taskcreate")
    session.turn("SCRIPT:taskupdate")
    results = [
        frame["tool_use_result"]
        for frame in session.frames
        if isinstance(frame.get("tool_use_result"), dict)
    ]
    if not any(result.get("task", {}).get("id") == "1" for result in results):
        raise RuntimeError("TaskCreate did not create the task")
    if not any(
        result.get("statusChange", {}).get("to") == "completed" for result in results
    ):
        raise RuntimeError("TaskUpdate did not complete the task")


@recorder.scenario
def rewind(session, project):
    session.control("set_permission_mode", mode="acceptEdits")
    session.turn("SCRIPT:write")
    checkpoint = session.prompt("SCRIPT:edit")
    session.until(recorder.lifecycle(checkpoint, "completed"))
    target = project / "sample.txt"
    if target.read_text() != "after\n":
        raise RuntimeError("mock Edit did not change the file")
    session.control("rewind_files", user_message_id=checkpoint)
    if target.read_text() != "before\n":
        raise RuntimeError("rewind did not restore the original file")


@recorder.scenario
def stop_task(session, _project):
    command = session.prompt("SCRIPT:background")
    started = session.until(lambda frame: frame.get("subtype") == "task_started")
    session.control("stop_task", task_id=started["task_id"])
    session.until(
        lambda frame: (
            frame.get("subtype") == "task_notification"
            and frame.get("task_id") == started["task_id"]
            and frame.get("status") == "stopped"
        )
    )
    session.until(recorder.lifecycle(command, "completed"))


def capture(cli, name, out, transcripts_out):
    with tempfile.TemporaryDirectory(prefix=f"{name}-", dir=recorder.ROOT) as directory:
        root = Path(directory)
        project = root / "project"
        project.mkdir()
        frames = []
        source = str(uuid4())
        with recorder.mock(root, project) as port:
            env = recorder.isolated_environment(root, port)
            if name == "todo-tools":
                env["CLAUDE_CODE_ENABLE_TODO_TOOLS"] = "1"
            session = recorder.Session(
                cli, root, project, env, source, frames, resume=False
            )
            try:
                session.control("initialize")
                recorder.SCENARIOS[name](session, project)
            finally:
                session.close()
        (out / f"{name}.jsonl").write_text(recorder.sanitize(frames, root, project))
        count = recorder.copy_transcripts(env, root, project, transcripts_out / name)
        print(f"{name}: {len(frames)} frames, {count} transcript files", flush=True)


def main():
    import argparse
    import shutil

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument(
        "scenarios",
        nargs="+",
        choices=[
            "usage",
            "rate-limit",
            "todo-tools",
            "rewind",
            "stop-task",
        ],
    )
    args = parser.parse_args()
    cli = shutil.which("claude")
    if cli is None:
        parser.error("claude was not found on PATH")
    out = args.out
    transcripts_out = out.with_name(out.name.replace("scenarios-", "transcripts-", 1))
    out.mkdir()
    transcripts_out.mkdir()
    names = sorted(set(args.scenarios))
    scratch = Path("/tmp/opencode")
    scratch.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="c9-work-", dir=scratch) as directory:
        recorder.ROOT = Path(directory)
        version = recorder.version(cli)
        for name in names:
            capture(cli, name, out, transcripts_out)
    (out / "provenance.json").write_text(
        json.dumps(
            {
                "claude": version,
                "os": platform.system().lower(),
                "arch": platform.machine(),
                "recorded": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "scenarios": names,
            },
            indent=2,
        )
        + "\n"
    )
    recorder.write_sums(out, transcripts_out)


if __name__ == "__main__":
    main()
