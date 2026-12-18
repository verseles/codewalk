"""Integrity and redaction checks for the observed Claude Code recordings (#246)."""

from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2] / "test/contract/fixtures/claude"
RECORDINGS = sorted(ROOT.glob("*/scenarios-*"))
LOCAL_OR_SECRET = re.compile(
    r'(?<!/recording)/home(?:/|")|/tmp/|/Users/|sk-ant-|[\w.+-]+@[\w.-]+\.[a-z]{2,}',
    re.IGNORECASE,
)


class ClaudeRecordings(unittest.TestCase):
    def test_there_is_one(self):
        self.assertTrue(RECORDINGS)

    def test_files_match_their_sums(self):
        for folder in RECORDINGS:
            with self.subTest(folder=folder):
                rows = (folder / "SHA256SUMS").read_text().splitlines()
                sums = dict(reversed(row.split("  ", 1)) for row in rows)
                self.assertEqual(len(rows), len(sums))
                files = {path.name for path in folder.iterdir()} - {"SHA256SUMS"}
                self.assertEqual(files, set(sums))
                for name, expected in sums.items():
                    actual = hashlib.sha256((folder / name).read_bytes()).hexdigest()
                    self.assertEqual(actual, expected, name)

    def test_provenance_matches_scenarios(self):
        for folder in RECORDINGS:
            with self.subTest(folder=folder):
                provenance = json.loads((folder / "provenance.json").read_text())
                scenarios = sorted(path.stem for path in folder.glob("*.jsonl"))
                self.assertTrue(scenarios)
                self.assertEqual(provenance["scenarios"], scenarios)
                self.assertEqual(provenance["claude"], folder.parent.name)
                self.assertEqual(
                    provenance["os"], folder.name.removeprefix("scenarios-")
                )

    def test_every_frame_is_readable_and_every_client_call_is_answered_once(self):
        for folder in RECORDINGS:
            for path in sorted(folder.glob("*.jsonl")):
                with self.subTest(path=path):
                    calls, answers = Counter(), Counter()
                    permission_answers = {}
                    lines = path.read_text().splitlines()
                    self.assertTrue(lines)
                    for line in lines:
                        entry = json.loads(line)
                        self.assertIsInstance(entry, dict)
                        self.assertEqual(set(entry), {"c", "d", "m"})
                        self.assertIsInstance(entry["c"], str)
                        self.assertTrue(entry["c"])
                        self.assertIn(entry["d"], (">", "<"))
                        frame = entry["m"]
                        self.assertIsInstance(frame, dict)
                        self.assertIsInstance(frame["type"], str)
                        if entry["d"] == ">" and frame["type"] == "control_request":
                            calls[entry["c"], frame["request_id"]] += 1
                        if entry["d"] == ">" and frame["type"] == "control_response":
                            permission_answers[
                                entry["c"], frame["response"]["request_id"]
                            ] = frame
                        if entry["d"] == "<" and frame["type"] == "control_response":
                            key = (entry["c"], frame["response"]["request_id"])
                            if key in calls:
                                answers[key] += 1
                            else:
                                # The CLI echoes the client's answer to a tool permission.
                                self.assertEqual(
                                    frame, permission_answers.pop(key, None)
                                )
                    self.assertTrue(calls)
                    self.assertEqual(calls, answers)
                    self.assertEqual(set(calls.values()), {1})

    def test_nothing_local_or_secret(self):
        for folder in RECORDINGS:
            for path in [*folder.glob("*.jsonl"), folder / "provenance.json"]:
                with self.subTest(path=path):
                    self.assertIsNone(LOCAL_OR_SECRET.search(path.read_text()))


if __name__ == "__main__":
    unittest.main()
