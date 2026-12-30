#!/usr/bin/env python3
"""Exercise the exact packaged native preview under an existing Xvfb display."""

import argparse
import csv
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from tool.preview import preview_linux as preview


def run(command, *, timeout=10):
    return subprocess.run(command, check=True, text=True, capture_output=True, timeout=timeout).stdout


def extract(archive_path, destination):
    with tarfile.open(archive_path) as archive:
        seen = set()
        for member in archive.getmembers():
            path = PurePosixPath(member.name)
            if (path.is_absolute() or ".." in path.parts or not path.parts
                    or path.parts[0] != preview.ARCHIVE_ROOT or member.name in seen
                    or not (member.isdir() or member.isfile())):
                raise RuntimeError("Unsafe preview archive entry.")
            seen.add(member.name)
        # Links, devices and traversal were rejected above; only this owned
        # destination is populated from the verified archive.
        archive.extractall(destination)
    bundle = destination / preview.ARCHIVE_ROOT
    preview.verify_bundle(bundle)
    return bundle


def parse_ocr(text, *, scale=1, pass_id="original"):
    result = []
    for row in csv.DictReader(io.StringIO(text), delimiter="\t"):
        label = row.get("text", "").strip()
        if label and float(row.get("conf", "-1")) >= 25:
            line = tuple(row.get(key, "") for key in ("page_num", "block_num", "par_num", "line_num"))
            result.append((label, round((int(row["left"]) + int(row["width"]) / 2) / scale),
                           round((int(row["top"]) + int(row["height"]) / 2) / scale), pass_id, line))
    return result


def locate(words, label, *, prefer_exact=False):
    tokens = label.lower().split()
    candidates = []
    for index in range(len(words) - len(tokens) + 1):
        group = words[index:index + len(tokens)]
        if any(len(word) > 3 for word in group):
            if any(len(word) != 5 or word[3:] != group[0][3:] for word in group):
                continue
        elif max(word[2] for word in group) - min(word[2] for word in group) > 12:
            continue
        if [re.sub(r"[^a-z0-9]", "", word[0].lower()) for word in group] == tokens:
            position = group[0][1], group[0][2]
            if prefer_exact and [re.sub(r"[^A-Za-z0-9]", "", word[0]) for word in group] == label.split():
                return position
            candidates.append(position)
    return candidates[0] if candidates else None


def recognize_screenshot(filename, evidence, command_runner=run):
    """Fixed OCR passes; never concatenate phrases across pass/line IDs."""
    words = parse_ocr(command_runner(["tesseract", str(filename), "stdout", "--psm", "11", "tsv"], timeout=15))
    # Disabled gray labels need more contrast, including when a release notice
    # adds a dark region to an otherwise light screen.
    for name, adjustment in (("gray-2x", []), ("gray-2x-inverted", ["-negate"]),
                             ("gray-2x-contrast", ["-level", "50%,90%"])):
        processed = evidence / f"ocr-{name}.png"
        command = ["convert", str(filename), "-colorspace", "Gray", *adjustment, "-resize", "200%"]
        command_runner([*command, str(processed)])
        text = command_runner(["tesseract", str(processed), "stdout", "--psm", "6", "tsv"], timeout=15)
        (evidence / f"ocr-{name}.tsv").write_text(text)
        words.extend(parse_ocr(text, scale=2, pass_id=name))
    # Labels between the thin borders of a segmented button (the ways to add a
    # server) are read only without gray, and as sparse text.
    processed = evidence / "ocr-threshold-2x.png"
    command_runner(["convert", str(filename), "-colorspace", "Gray", "-threshold", "60%", "-resize", "200%", str(processed)])
    text = command_runner(["tesseract", str(processed), "stdout", "--psm", "11", "tsv"], timeout=15)
    (evidence / "ocr-threshold-2x.tsv").write_text(text)
    words.extend(parse_ocr(text, scale=2, pass_id="threshold-2x"))
    # White labels on a filled button (the empty-workspace setup action) are missed at 2x; psm 4 reads them at 4x.
    processed = evidence / "ocr-gray-4x.png"
    command_runner(["convert", str(filename), "-colorspace", "Gray", "-resize", "400%", str(processed)])
    text = command_runner(["tesseract", str(processed), "stdout", "--psm", "4", "tsv"], timeout=30)
    (evidence / "ocr-gray-4x.tsv").write_text(text)
    words.extend(parse_ocr(text, scale=4, pass_id="gray-4x"))
    return words


def sanitized(text):
    return re.sub(r"https?://(?:127\.0\.0\.1|localhost):\d+/\S*", "[local debug service]", text)


def verify_dark_rendering(light, dark, restarted):
    if dark >= 0.45 or light - dark < 0.25 or abs(restarted - dark) > 0.15:
        raise RuntimeError("Rendered dark appearance was not applied and retained after restart.")


def compact_geometry(text):
    values = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
    return values.get("WIDTH") == "480" and values.get("HEIGHT") == "800"


def ui_state_matches(words, required, absent=()):
    return (all(locate(words, label) is not None for label in required)
            and all(locate(words, label) is None for label in absent))


def smoke(archive_path, evidence):
    checksum = preview.digest(archive_path)
    evidence.mkdir(parents=True, exist_ok=True)
    for program in ("xdotool", "import", "convert", "compare", "tesseract", "secret-tool"):
        if shutil.which(program) is None:
            raise RuntimeError(f"Missing native smoke runtime: {program}")
    report = {
        "archive_sha256": checksum, "target": "Ubuntu 24.04 Linux X11, default renderer",
        "checks": [], "native_visual": "fail", "release_mvp": "not-tested",
        "server_pairing": "not-tested", "gpu_wayland": "not-tested",
    }
    process = None
    with tempfile.TemporaryDirectory(prefix="cw2-smoke-") as temporary:
        root = Path(temporary)
        host = root / "synthetic-host"
        (host / ".local/share/com.verseles.codewalk").mkdir(parents=True)
        sentinel = host / ".local/share/com.verseles.codewalk/shared_preferences.json"
        sentinel.write_text('{"legacy-sentinel":"unchanged"}\n')
        before = preview.digest(sentinel)
        profile = root / "preview-profile"
        bundle = extract(archive_path, root / "extracted")
        manifest = preview.verify_bundle(bundle)
        report["source_commit"] = manifest["source_commit"]
        report["target"] = f"Ubuntu 24.04 Linux {manifest['architecture']} X11, default renderer"
        env = dict(os.environ)
        env.update({"HOME": str(host), "XDG_DATA_HOME": str(host / ".local/share"),
                    "GDK_SCALE": "1", "GDK_DPI_SCALE": "1",
                    "LANG": "C.UTF-8", "LC_ALL": "C.UTF-8", "CODEWALK_PREVIEW_ISOLATION_CHECK": "1"})
        snapshot = evidence / "current.png"

        def start():
            nonlocal process
            process = subprocess.Popen([str(bundle / "Open-preview.sh"), "--profile", str(profile)],
                                       env=env, start_new_session=True)
            deadline = time.monotonic() + 40
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError(f"Preview exited during startup: {process.returncode}")
                windows = subprocess.run(["xdotool", "search", "--onlyvisible", "--name", "^codewalk$"],
                                         text=True, capture_output=True, timeout=3)
                if windows.returncode == 0 and windows.stdout.strip():
                    window = windows.stdout.splitlines()[-1]
                    run(["xdotool", "windowfocus", "--sync", window])
                    return window
                time.sleep(0.2)
            raise RuntimeError("Native first-frame window did not appear.")

        def capture(window, filename):
            run(["import", "-silent", "-window", window, str(filename)])
            return recognize_screenshot(filename, evidence)

        def unchanged(window):
            now = evidence / "now.png"
            run(["import", "-silent", "-window", window, str(now)])
            same = subprocess.run(["compare", "-metric", "AE", str(snapshot), str(now), "null:"],
                                  capture_output=True, timeout=15).returncode == 0
            now.unlink(missing_ok=True)
            return same

        def expect(window, labels, name, *, absent=(), clicking=None):
            # The X server can drop a synthetic click under load (CI on
            # 93cc9cdc stayed on App Logs), so the control that opens this
            # state, [clicking], is clicked again, and counted, while it is
            # missing.
            deadline = time.monotonic() + (15 if clicking is None else 30)
            again = time.monotonic() + 8
            repeats = 0
            while time.monotonic() < deadline:
                if process is None or process.poll() is not None:
                    raise RuntimeError(f"Native preview exited while verifying {name}.")
                words = capture(window, snapshot)
                if ui_state_matches(words, labels, absent):
                    shutil.copyfile(snapshot, evidence / f"{name}.png")
                    report["checks"].append(name)
                    return words
                position = None if clicking is None else locate(words, clicking, prefer_exact=True)
                # Some of the state was read, so the click did land: another one
                # would close the dialog it opened.
                opened = any(ui_state_matches(words, [label], ()) for label in labels)
                # Reading a capture takes seconds, in which a slow click may open
                # it: only a window still as it was read is clicked again.
                if (position is not None and not opened and time.monotonic() >= again
                        and unchanged(window)):
                    report["repeated_clicks"] = report.get("repeated_clicks", []) + [name]
                    # Not synced: a synced move to where the pointer already is never returns.
                    run(["xdotool", "mousemove", "--window", window, str(position[0]), str(position[1])])
                    time.sleep(0.1)
                    run(["xdotool", "click", "--clearmodifiers", "1"])
                    again = time.monotonic() + 8
                    # This click gets the time to open it as well.
                    if repeats < 2:
                        repeats += 1
                        deadline = max(deadline, time.monotonic() + 15)
                time.sleep(0.2)
            shutil.copyfile(snapshot, evidence / f"{name}-failure.png")
            raise RuntimeError(f"Expected native UI state absent: {name}, {labels}")

        def click(window, label):
            words = capture(window, snapshot)
            position = locate(words, label, prefer_exact=True)
            if position is None:
                raise RuntimeError(f"Cannot locate native UI control: {label}")
            run(["xdotool", "mousemove", "--sync", "--window", window, str(position[0]), str(position[1])])
            run(["xdotool", "click", "--clearmodifiers", "1"])

        def reveal(window, label):
            # The settings rail grows with its destinations; one below the
            # window, or cut by its bottom edge where a click can miss it, is
            # scrolled into view before it is clicked.
            # It scrolls a few notches at a time until the label shows, as the
            # rail can outgrow one batch (Provider quotas, #558). The move is
            # not synced: a synced move to where the pointer already is never
            # returns.
            moved = False
            for _ in range(4):
                position = locate(capture(window, snapshot), label)
                if position is not None and position[1] <= 640:
                    return
                if not moved:
                    run(["xdotool", "mousemove", "--window", window, "160", "500"])
                    time.sleep(0.1)
                    moved = True
                for _ in range(5):
                    run(["xdotool", "click", "--clearmodifiers", "5"])
                time.sleep(0.3)
            position = locate(capture(window, snapshot), label)
            if position is None or position[1] > 640:
                name = label.lower().replace(" ", "-")
                shutil.copyfile(snapshot, evidence / f"reveal-{name}-failure.png")
                raise RuntimeError(f"Settings rail did not reveal {label!r} after scrolling.")

        def scroll_detail(window, labels):
            # The release history sits below the updates controls in the
            # same detail pane (#519); it scrolls one notch at a time so the
            # heading cannot pass out of view unseen. The pointer moves once:
            # a synced move to where it already is never returns.
            run(["xdotool", "mousemove", "--sync", "--window", window, "800", "500"])
            for _ in range(12):
                if ui_state_matches(capture(window, snapshot), labels):
                    return
                run(["xdotool", "click", "--clearmodifiers", "5"])
                time.sleep(0.3)

        def luminance(window):
            # Samples the middle of the app-drawn caption, which follows the
            # theme and, on the settings pages where it is called, holds no
            # tabs. Once a release is published, its "What's new" message
            # (with an action, so it persists) sits in the bottom end corner
            # of a fresh profile, where this probe was.
            run(["import", "-silent", "-window", window, str(snapshot)])
            return float(run(["convert", str(snapshot), "-gravity", "north", "-crop", "32x32+0+8",
                              "-colorspace", "Gray", "-format", "%[fx:mean]", "info:"]))

        def settled_luminance(window, reached):
            # The theme change animates: a fast host samples the middle of it,
            # so a value counts only once two reads in a row agree.
            deadline = time.monotonic() + 10
            value = luminance(window)
            while time.monotonic() < deadline:
                time.sleep(0.2)
                previous, value = value, luminance(window)
                if reached(value) and abs(value - previous) < 0.01:
                    break
            return value

        try:
            window = start()
            # A new profile starts with the assistant (#766), over the empty
            # workspace. It looks for no agent here: what it would find, and
            # install, depends on this machine.
            expect(window, ["Where are your agents", "Another computer or server", "Advanced setup"],
                   "01-assistant")
            # The whole form is one step away. On Linux it opens on this
            # computer (#763), with the remote ways beside it.
            click(window, "Advanced setup")
            expect(window, ["Harness", "Pairing link", "Only on this computer"], "02-local",
                   clicking="Advanced setup")
            click(window, "Pairing link")
            expect(window, ["Harness", "Confirm and pair"], "03-pairing", clicking="Pairing link")
            run(["xdotool", "key", "--clearmodifiers", "Escape"])
            expect(window, ["Where are your agents", "Skip for now"], "03b-assistant")
            # Skipping leaves the list beside the actionable no-server chat,
            # whose action opens the assistant again.
            click(window, "Skip for now")
            expect(window, ["CodeWalk", "Conversations", "No server configured yet"], "03c-empty",
                   clicking="Skip for now")
            click(window, "Set up server")
            expect(window, ["Where are your agents", "Advanced setup"], "03d-reopened",
                   absent=["Skip for now"], clicking="Set up server")
            # Without a compositor the last frame drawn can wait for the next
            # one, so the pointer goes where the settings rail reacts to it.
            run(["xdotool", "mousemove", "--window", window, "640", "690"])
            run(["xdotool", "key", "--clearmodifiers", "ctrl+comma"])
            time.sleep(1)
            run(["xdotool", "mousemove", "--window", window, "160", "500"])
            # A fresh release's What's new card tops the rail and pushes
            # Shortcuts below the window, so the page is awaited first and the
            # rail scrolled before both are checked.
            expect(window, ["Appearance", "Search settings"], "04-settings-open")
            reveal(window, "Shortcuts")
            expect(window, ["Appearance", "Shortcuts"], "04-settings-wide")
            click(window, "Light")
            light = settled_luminance(window, lambda value: value >= 0.65)
            click(window, "Dark")
            deadline = time.monotonic() + 10
            preference = None
            while time.monotonic() < deadline:
                candidates = list((profile / "data").rglob("shared_preferences.json"))
                if candidates:
                    candidate = candidates[0]
                    values = json.loads(candidate.read_text())
                    if values.get("cw2.settings.themeMode") == "dark":
                        preference = candidate
                        break
                time.sleep(0.2)
            if preference is None:
                raise RuntimeError("Dark appearance did not persist through the real plugin.")
            dark = settled_luminance(window, lambda value: value < 0.45)
            # Captured once the window has repainted, so the evidence shows dark.
            expect(window, ["Appearance", "Dark"], "05-dark")
            preview.stop_owned(process, timeout=30)
            window = start()
            # Skipped once, the assistant stays away.
            expect(window, ["No server configured yet"], "05b-restarted", absent=["Where are your agents"])
            run(["xdotool", "key", "--clearmodifiers", "ctrl+comma"])
            expect(window, ["Appearance", "Dark"], "06-restarted-dark")
            if json.loads(preference.read_text()).get("cw2.settings.themeMode") != "dark":
                raise RuntimeError("Appearance was not retained across launcher restart.")
            restarted = luminance(window)
            verify_dark_rendering(light, dark, restarted)
            report["rendered_theme_luminance"] = {"light": light, "dark": dark, "restarted_dark": restarted}
            # The restart reopens settings at the top, under the same card.
            reveal(window, "Shortcuts")
            click(window, "Shortcuts")
            expect(window, ["Search shortcuts"], "07-shortcuts", clicking="Shortcuts")
            reveal(window, "App Logs")
            click(window, "App Logs")
            expect(window, ["Enable app logging", "Logging is disabled"], "08-logs", clicking="App Logs")
            reveal(window, "Version and updates")
            click(window, "Version and updates")
            # The button label renders on screen but the OCR passes cannot read it under the
            # default renderer; "Update channel" is a control unique to this page.
            expect(window, ["Update channel"], "08b-updates", clicking="Version and updates")
            scroll_detail(window, ["Release history", "Refresh"])
            expect(window, ["Release history", "Refresh"], "09-history")
            report["public_changelog_read"] = "section shown under Version and updates; fixed public read-only source; loaded notes not claimed"
            run(["xdotool", "windowsize", window, "480", "800"])
            deadline = time.monotonic() + 10
            while not compact_geometry(run(["xdotool", "getwindowgeometry", "--shell", window])):
                if time.monotonic() >= deadline:
                    raise RuntimeError("Requested compact native window geometry was not applied.")
                time.sleep(0.2)
            report["checks"].append("compact-window-480x800")
            run(["xdotool", "key", "--clearmodifiers", "Escape"])
            # Back at the top of this list App Logs sits below the fold (Provider
            # quotas, #558); 08-logs reached it by reveal and click. Provider quotas
            # sits near the top, so the check does not depend on the fold.
            # A build older than the latest release (any branch, once another one
            # is published) shows its notice on top, which moves the list down.
            # The list may still be on its way, so look until it shows without it.
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline:
                words = capture(window, snapshot)
                if locate(words, "Update available") is not None:
                    click(window, "Dismiss")
                    report["checks"].append("update-notice-dismissed")
                elif locate(words, "Appearance") is not None:
                    break
                time.sleep(0.5)
            expect(window, ["Appearance", "Provider quotas"], "10-compact-list", absent=["Visual style"])
            click(window, "Appearance")
            expect(window, ["Dark", "Light"], "11-compact-appearance", absent=["App Logs", "Shortcuts", "Visual style", "Refined"])
            run(["xdotool", "key", "--clearmodifiers", "Escape"])
            # Back at the top of the list, as in 10: Voice input (#625) moved
            # Shortcuts below the fold of the 800 px compact window too.
            expect(window, ["Appearance", "Provider quotas"], "12-compact-back", absent=["Visual style"])
            preview.stop_owned(process, timeout=30)
            if preview.digest(sentinel) != before:
                raise RuntimeError("Synthetic v1 preferences changed.")
            allowed = {str(sentinel.relative_to(host))}
            actual = {str(path.relative_to(host)) for path in host.rglob("*") if path.is_file()}
            if actual != allowed:
                raise RuntimeError("Preview wrote into synthetic installed-v1 HOME.")
            secret_check = json.loads((profile / "state/private-credential-check.json").read_text())
            if not secret_check["synthetic_roundtrip"] or secret_check["bus_address"] == os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
                raise RuntimeError("Private credential-session proof is absent.")
            if Path(secret_check["keyring_data"]).exists():
                raise RuntimeError("Ephemeral keyring files remained after closing the launcher.")
            if preview.digest(archive_path) != checksum:
                raise RuntimeError("Delivered archive changed during smoke.")
            report["checks"].extend(["v1-sentinel-preserved", "private-credentials-roundtrip", "ephemeral-keyring-cleaned", "same-archive-bytes"])
            report["native_visual"] = "pass"
        finally:
            preview.stop_owned(process, timeout=30)
            log = profile / "state/last-launch.log"
            if log.is_file():
                (evidence / "native-launch.log").write_text(sanitized(log.read_text(errors="replace")))
            snapshot.unlink(missing_ok=True)
            (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--evidence", required=True, type=Path)
    args = parser.parse_args()
    smoke(args.archive.resolve(), args.evidence.resolve())


if __name__ == "__main__":
    main()
