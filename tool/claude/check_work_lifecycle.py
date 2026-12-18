#!/usr/bin/env python3
"""Run the package's live checks with no inherited Claude configuration."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile

import record_claude as recorder


def main():
    cli = shutil.which("claude")
    dart = shutil.which("dart")
    if not cli or not dart:
        raise SystemExit("claude and dart must be on PATH")
    package = Path(__file__).resolve().parents[2] / "packages/harness_claude"
    scratch = Path("/tmp/opencode")
    scratch.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="c9-live-", dir=scratch) as directory:
        root = Path(directory)
        project = root / "project"
        project.mkdir()
        with recorder.mock(root, project) as port:
            env = recorder.isolated_environment(root, port)
            env.update(
                {
                    "CODEWALK_CLAUDE_LIVE_CLI": cli,
                    "CODEWALK_CLAUDE_LIVE_PROJECT": str(project),
                    "CODEWALK_CLAUDE_WATCHDOG_INTERVAL": "0.1",
                    "PUB_CACHE": os.environ.get(
                        "PUB_CACHE", str(Path.home() / ".pub-cache")
                    ),
                    "XDG_STATE_HOME": str(root / "state"),
                }
            )
            result = subprocess.run(
                [
                    dart,
                    "test",
                    "--reporter",
                    "expanded",
                    "test/claude_work_live_test.dart",
                ],
                cwd=package,
                env=env,
                timeout=110,
            )
            return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
