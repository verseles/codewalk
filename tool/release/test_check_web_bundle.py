from pathlib import Path
import base64
import json
import struct
import subprocess
import sys
import tempfile
import unittest

from check_web_bundle import REQUIRED, _standard_message, problems

SCRIPT = Path(__file__).with_name("check_web_bundle.py")
PUBSPEC = "name: codewalk\nversion: 2.14.1+1795896443\n"
RETIRING_WORKER = """'use strict';
self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', (event) => {
  event.waitUntil(self.registration.unregister());
});
"""


def encode(value) -> bytes:
    """Flutter's StandardMessageCodec for the strings, doubles, lists and maps of AssetManifest.bin."""
    out = bytearray()

    def size(n: int) -> None:
        if n < 254:
            out.append(n)
        elif n < 0x10000:
            out.extend(b"\xfe" + n.to_bytes(2, "little"))
        else:
            out.extend(b"\xff" + n.to_bytes(4, "little"))

    def write(item) -> None:
        if isinstance(item, str):
            raw = item.encode("utf-8")
            out.append(7)
            size(len(raw))
            out.extend(raw)
        elif isinstance(item, float):
            out.append(6)
            out.extend(b"\x00" * (-len(out) % 8))
            out.extend(struct.pack("<d", item))
        elif isinstance(item, list):
            out.append(12)
            size(len(item))
            for element in item:
                write(element)
        else:
            out.append(13)
            size(len(item))
            for key, element in item.items():
                write(key)
                write(element)

    write(value)
    return bytes(out)


def write_manifest(root: Path, manifest) -> None:
    (root / "assets/AssetManifest.bin.json").write_text(
        json.dumps(base64.b64encode(encode(manifest)).decode("ascii")), encoding="utf-8")


def write_bundle(root: Path) -> Path:
    for name in REQUIRED:
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("x", encoding="utf-8")
    (root / "version.json").write_text(json.dumps({"version": "2.14.1", "build_number": "1795896443"}),
                                       encoding="utf-8")
    (root / "flutter_service_worker.js").write_text(RETIRING_WORKER, encoding="utf-8")
    (root / "index.html").write_text('<html><head><base href="/"></head></html>', encoding="utf-8")
    (root / "assets/FontManifest.json").write_text(
        json.dumps([{"family": "MaterialIcons", "fonts": [{"asset": "fonts/MaterialIcons-Regular.otf"}]}]),
        encoding="utf-8")
    (root / "assets/fonts").mkdir(parents=True, exist_ok=True)
    (root / "assets/fonts/MaterialIcons-Regular.otf").write_bytes(b"otf")
    (root / "assets/assets/images").mkdir(parents=True, exist_ok=True)
    (root / "assets/assets/images/icon.png").write_bytes(b"png")
    write_manifest(root, {"assets/images/icon.png": [{"asset": "assets/images/icon.png"}]})
    return root


class WebBundleTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.bundle = write_bundle(Path(self.tmp.name))

    def tearDown(self):
        self.tmp.cleanup()

    def test_a_complete_bundle_passes(self):
        self.assertEqual(problems(self.bundle, PUBSPEC), [])

    def test_a_missing_or_empty_file_fails(self):
        (self.bundle / "assets/FontManifest.json").unlink()
        (self.bundle / "favicon.png").write_text("", encoding="utf-8")
        self.assertEqual(problems(self.bundle, PUBSPEC),
                         ["missing or empty: favicon.png", "missing or empty: assets/FontManifest.json"])

    def test_an_asset_the_manifest_lists_must_ship(self):
        (self.bundle / "assets/assets/images/icon.png").unlink()
        self.assertEqual(problems(self.bundle, PUBSPEC), ["missing or empty asset: assets/assets/images/icon.png"])

    def test_a_resolution_variant_the_manifest_lists_must_ship(self):
        write_manifest(self.bundle, {"assets/images/icon.png": [
            {"asset": "assets/images/icon.png"}, {"asset": "assets/images/2.0x/icon.png", "dpr": 2.0}]})
        self.assertEqual(problems(self.bundle, PUBSPEC), ["missing or empty asset: assets/assets/images/2.0x/icon.png"])

    def test_an_asset_shipped_only_as_a_variant_passes(self):
        (self.bundle / "assets/assets/images/2.0x").mkdir()
        (self.bundle / "assets/assets/images/2.0x/logo.png").write_bytes(b"png")
        write_manifest(self.bundle, {"assets/images/logo.png": [{"asset": "assets/images/2.0x/logo.png", "dpr": 2.0}]})
        self.assertEqual(problems(self.bundle, PUBSPEC), [])

    def test_an_unreadable_manifest_fails_by_name(self):
        good = encode({"a.png": [{"asset": "a.png"}]})
        for raw in (base64.b64encode(good).decode("ascii") + "!!",
                    base64.b64encode(good + b"\x00").decode("ascii"),
                    base64.b64encode(encode(["a.png"])).decode("ascii"),
                    base64.b64encode(encode({})).decode("ascii"),
                    base64.b64encode(encode({"a.png": [{"asset": "a.png", "dpr": "2.0"}]})).decode("ascii"),
                    base64.b64encode(b"\x0d\x05").decode("ascii")):
            with self.subTest(raw=raw[:16]):
                (self.bundle / "assets/AssetManifest.bin.json").write_text(json.dumps(raw), encoding="utf-8")
                self.assertRegex(problems(self.bundle, PUBSPEC)[0], "^unreadable assets/AssetManifest.bin.json")

    def test_the_manifest_decoder_reads_long_names_and_numbers(self):
        name = "packages/x/" + "a" * 300 + ".png"
        manifest = {name: [{"asset": name}, {"asset": "b/2.0x/c.png", "dpr": 2.0}]}
        self.assertEqual(_standard_message(encode(manifest)), manifest)

    def test_a_font_the_manifest_lists_must_ship(self):
        (self.bundle / "assets/fonts/MaterialIcons-Regular.otf").unlink()
        self.assertEqual(problems(self.bundle, PUBSPEC),
                         ["missing or empty font: assets/fonts/MaterialIcons-Regular.otf"])

    def test_a_prerelease_version_matches_its_pubspec(self):
        (self.bundle / "version.json").write_text(
            json.dumps({"version": "2.15.0-beta.1", "build_number": "1795900000"}), encoding="utf-8")
        self.assertEqual(problems(self.bundle, "version: 2.15.0-beta.1+1795900000\n"), [])

    def test_a_version_other_than_the_pubspec_fails(self):
        for pubspec in ("version: 2.14.2+1795896443\n", "version: 2.14.1+1\n"):
            with self.subTest(pubspec=pubspec):
                self.assertRegex(problems(self.bundle, pubspec)[0], "version.json is 2.14.1")

    def test_a_worker_that_keeps_serving_fails(self):
        for worker, reason in (
            ("self.addEventListener('install', () => self.skipWaiting());\n", "does not unregister"),
            (RETIRING_WORKER + "self.addEventListener('fetch', (e) => e.respondWith(caches.match(e.request)));\n",
             "answers fetches"),
            (RETIRING_WORKER + 'self.addEventListener( "fetch", handler);\n', "answers fetches"),
        ):
            with self.subTest(reason=reason):
                (self.bundle / "flutter_service_worker.js").write_text(worker, encoding="utf-8")
                self.assertRegex(" ".join(problems(self.bundle, PUBSPEC)), reason)

    def test_a_subpath_base_or_a_404_page_fails(self):
        (self.bundle / "index.html").write_text('<base href="/app/">', encoding="utf-8")
        (self.bundle / "404.html").write_text("missing", encoding="utf-8")
        self.assertEqual(len(problems(self.bundle, PUBSPEC)), 2)

    def test_the_command_exits_non_zero_on_a_problem(self):
        pubspec = Path(self.tmp.name) / "pubspec.yaml"
        pubspec.write_text(PUBSPEC, encoding="utf-8")
        ok = subprocess.run([sys.executable, str(SCRIPT), str(self.bundle), str(pubspec)],
                            capture_output=True, text=True)
        self.assertEqual(ok.returncode, 0, ok.stderr)
        (self.bundle / "main.dart.js").unlink()
        failed = subprocess.run([sys.executable, str(SCRIPT), str(self.bundle), str(pubspec)],
                                capture_output=True, text=True)
        self.assertEqual(failed.returncode, 1)
        self.assertIn("missing or empty: main.dart.js", failed.stderr)


if __name__ == "__main__":
    unittest.main()
