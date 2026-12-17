"""The Codex recordings are whole, unedited and free of local data (#245)."""
import hashlib
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2] / "test/contract/fixtures/codex"
RECORDINGS = sorted(path.parent for path in ROOT.glob("*/scenarios-*/provenance.json"))


class CodexRecordings(unittest.TestCase):
    def test_there_is_one(self):
        self.assertTrue(RECORDINGS)

    def test_files_match_their_sums(self):
        for folder in RECORDINGS:
            sums = dict(reversed(line.split("  ", 1)) for line in
                        (folder / "SHA256SUMS").read_text().splitlines())
            files = {path.name for path in folder.iterdir()} - {"SHA256SUMS", "README.md"}
            self.assertEqual(files, set(sums))
            for name, expected in sums.items():
                self.assertEqual(hashlib.sha256((folder / name).read_bytes()).hexdigest(), expected, name)

    def test_every_frame_is_readable_and_every_call_is_answered(self):
        for folder in RECORDINGS:
            scenarios = json.loads((folder / "provenance.json").read_text())["scenarios"]
            self.assertEqual(scenarios, sorted(path.stem for path in folder.glob("*.jsonl")))
            for name in scenarios:
                calls, answers = set(), set()
                for line in (folder / f"{name}.jsonl").read_text().splitlines():
                    entry = json.loads(line)
                    self.assertEqual(set(entry), {"c", "d", "m"})
                    frame = entry["m"]
                    if "id" in frame and entry["d"] == ">" and "method" in frame:
                        calls.add((entry["c"], frame["id"]))
                    elif "id" in frame and entry["d"] == "<" and "method" not in frame:
                        answers.add((entry["c"], frame["id"]))
                self.assertEqual(calls, answers, name)

    def test_nothing_local_or_secret(self):
        for folder in RECORDINGS:
            for path in folder.glob("*.jsonl"):
                text = path.read_text()
                self.assertIsNone(re.search(r"(?<!/recording)/home/(?!user\b)|/Users/|/tmp/", text), path.name)
                self.assertIsNone(re.search(r"sk-[A-Za-z0-9]{16,}|eyJ[A-Za-z0-9_-]{20,}\.", text), path.name)


if __name__ == "__main__":
    unittest.main()
