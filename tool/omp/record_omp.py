#!/usr/bin/env python3
"""Record omp (Oh My Pi) with a throwaway home and a loopback fake model.

python3 tool/omp/record_omp.py --omp <binary> --out <directory> [scenario ...]

Each fixture line is {"c": connection, "dir": "in"|"out"|"note", "msg": frame}:
"in" came from omp, "out" was sent to it, "note" is the recorder's observation.
"""

import argparse
import json
import os
from pathlib import Path
import signal
import shutil
import tempfile
import time
import traceback

from fake_model import FakeModel
from omp_process import Home, Omp, Sanitizer

SCENARIOS = {}
MODEL = ("--model", "fake/fake-1")


def scenario(run):
    SCENARIOS[run.__name__] = run
    return run


class Stage:
    def __init__(self, root, omp):
        self.root = Path(root)
        self.omp = omp
        self.model = FakeModel()
        self.record = []
        self.processes = []
        self.terminals = []
        self.home = None

    def setup(self, **options):
        self.home = Home(self.root, self.omp, options.pop("url", self.model.url), **options)
        return self.home

    def launch(self, *arguments, model=True, **options):
        process = Omp(self.home, self.record, *(MODEL if model else ()), *arguments, **options)
        self.processes.append(process)
        return process

    def note(self, value):
        self.record.append({"c": "-", "dir": "note", "msg": value})

    def finish(self):
        for terminal in self.terminals:
            terminal.close()
        for process in self.processes:
            if process.process.poll() is None:
                process.close()
        for pid, _ in self.home.daemon_pids() if self.home else []:
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        self.model.shutdown()


def shorten_commands(entries):
    """The 40 kB command catalog is recorded once, in start.jsonl."""
    for entry in entries:
        frame = entry["msg"]
        if isinstance(frame, dict) and frame.get("type") == "available_commands_update":
            entry["msg"] = {**frame, "commands": frame["commands"][:1]}


def record(name, omp, out, base, keep):
    root = Path(tempfile.mkdtemp(prefix="r", dir=base))
    stage = Stage(root, omp)
    failed = None
    try:
        SCENARIOS[name](stage)
    except Exception:
        failed = traceback.format_exc()
    finally:
        stage.finish()
    clean = Sanitizer(stage.home)
    if name != "start":
        shorten_commands(stage.record)
    lines = [json.dumps(clean.frame(entry), ensure_ascii=False) for entry in stage.record]
    target = out / (f"{name}.failed.jsonl" if failed else f"{name}.jsonl")
    target.write_text("\n".join(lines) + "\n")
    print(f"{name}: {'FAILED' if failed else 'ok'} {len(lines)} lines {target.stat().st_size} bytes", flush=True)
    if failed:
        print(clean.text(failed), flush=True)
    if not keep:
        shutil.rmtree(root, ignore_errors=True)


def main():
    import scenarios  # noqa: F401  registers through @scenario

    parser = argparse.ArgumentParser()
    parser.add_argument("--omp", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--keep", action="store_true")
    parser.add_argument("names", nargs="*")
    options = parser.parse_args()
    options.out.mkdir(parents=True, exist_ok=True)
    # Short on purpose: omp's daemon socket lives below it and has a 108 byte limit.
    base = Path(tempfile.gettempdir())
    for name in options.names or SCENARIOS:
        record(name, options.omp.resolve(), options.out, base, options.keep)


if __name__ == "__main__":
    import sys

    sys.modules["record_omp"] = sys.modules["__main__"]
    main()
