#!/usr/bin/env python3
"""Asks an installed `agy` whether its shared server could carry CodeWalk (#646).

Repeats, against `agy server`, what ADR-074 found with 1.6.4, so that a newer
version can be judged again: run it on a machine where `agy` is signed in and no
shared server is up. It starts the server, uses one throwaway conversation in an
empty folder (a few short messages on the cheapest model) and stops the server.
It refuses to touch a server that was already running, and never prints the
server's token.

    python3 tool/antigravity/agy_server_probe.py [model id]
"""

import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

INFO = os.path.expanduser("~/.gemini/antigravity-cli/daemon/cli-server.json")
SERVICE = "/exa.language_server_pb.LanguageServerService/"
MODEL = sys.argv[1] if len(sys.argv) > 1 else "gemini-3.5-flash-lite"


def agy(*args, cwd=None):
    done = subprocess.run(
        ["agy", *args],
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=60,
    )
    return done.stdout


class Server:
    def __init__(self):
        with open(INFO, encoding="utf-8") as file:
            info = json.load(file)
        self.base = f"http://127.0.0.1:{info['port']}{SERVICE}"
        self.token = info["csrfToken"]
        self.version = info["version"]

    def request(self, method, body, kind, timeout):
        return urllib.request.urlopen(
            urllib.request.Request(
                self.base + method,
                body,
                {"Content-Type": kind, "x-codeium-csrf-token": self.token},
            ),
            timeout=timeout,
        )

    def call(self, method, body):
        """The answer, or the error code and message as text."""
        try:
            with self.request(
                method, json.dumps(body).encode(), "application/json", 20
            ) as answer:
                return json.load(answer)
        except urllib.error.HTTPError as error:
            return error.read().decode().replace(self.token, "***")


class Conversation:
    """One conversation, followed by its stream of steps."""

    def __init__(self, server, model, folder):
        self.server, self.model = server, model
        self.steps, self.status, self.frames = {}, None, 0
        self.id = server.call(
            "StartCascade",
            {
                "source": "CORTEX_TRAJECTORY_SOURCE_CLI",
                "workspaceUris": ["file://" + folder],
            },
        )["cascadeId"]
        self.follow()

    def follow(self):
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        body = json.dumps({"conversationId": self.id}).encode()
        try:
            stream = self.server.request(
                "StreamAgentStateUpdates",
                struct.pack(">BI", 0, len(body)) + body,
                "application/connect+json",
                100,
            )
            while head := stream.read(5):
                frame = json.loads(stream.read(struct.unpack(">BI", head)[1]))
                update = frame.get("update", {})
                steps = update.get("mainTrajectoryUpdate", {}).get("stepsUpdate", {})
                for index, step in zip(steps.get("indices", []), steps.get("steps", [])):
                    self.steps[index] = step
                self.status = update.get("status", self.status)
                self.frames += 1
        except (OSError, ValueError):
            return

    def say(self, text):
        self.server.call(
            "SendUserCascadeMessage",
            {
                "cascadeId": self.id,
                "items": [{"text": text}],
                "cascadeConfig": {
                    "plannerConfig": {"requestedModel": {"model": self.model}}
                },
            },
        )
        time.sleep(0.3)

    def idle(self):
        return self.status == "CASCADE_RUN_STATUS_IDLE"

    def waiting(self):
        """The index and step that wait for the user, if any."""
        for index, step in self.steps.items():
            if "WAITING" in step.get("status", ""):
                return index, step
        return None


def until(condition, limit=40):
    start = time.time()
    while time.time() - start < limit:
        if condition():
            return f"yes, {time.time() - start:.2f} s"
        time.sleep(0.05)
    return "NO"


def probe(folder):
    server = Server()
    models = server.call("GetAvailableModels", {})["response"]["models"]
    print("version", server.version, "| models", len(models))
    talk = Conversation(server, models[MODEL]["model"], folder)
    try:
        talk.say("Reply just OK.")
        print("answers:", until(talk.idle))

        made = os.path.join(folder, "made")
        talk.say(f"Run exactly this shell command: touch {made}")
        print("asks for permission:", until(talk.waiting))
        if waiting := talk.waiting():
            index, step = waiting
            origin = step["metadata"]["sourceTrajectoryStepInfo"]
            server.call(
                "HandleCascadeUserInteraction",
                {
                    "cascadeId": talk.id,
                    "interaction": {
                        "trajectoryId": origin["trajectoryId"],
                        "stepIndex": index,
                        "permission": {"allow": True},
                    },
                },
            )
            print("runs once allowed:", until(lambda: os.path.exists(made)))
            until(talk.idle)

        talk.say("Write the numbers 1 to 200 in words, one per line.")
        server.call("CancelCascadeInvocation", {"cascadeId": talk.id})
        print("cancels:", until(talk.idle))

        preset = server.call(
            "UpdateConversationAnnotations",
            {
                "cascadeId": talk.id,
                "annotations": {"permissionPreset": "AGENT_PERMISSION_PRESET_AUTO"},
                "mergeAnnotations": True,
            },
        )
        print("permission preset of one conversation:", preset or "accepted")
    finally:
        server.call("DeleteCascadeTrajectory", {"cascadeId": talk.id})


def main():
    if shutil.which("agy") is None:
        return "agy is not installed"
    if "inactive" not in agy("server", "status"):
        return "a shared server is already running, and it is not this probe's"
    folder = tempfile.mkdtemp(prefix="agy-probe-")
    try:
        agy("server", "start", cwd=folder)
        for _ in range(50):
            if os.path.exists(INFO):
                break
            time.sleep(0.2)
        probe(folder)
    finally:
        print(agy("server", "stop").strip())
        shutil.rmtree(folder, ignore_errors=True)
    return None


if __name__ == "__main__":
    sys.exit(main())
