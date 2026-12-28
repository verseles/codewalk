import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock
import zipfile

import verify_play_bundle as subject

VERSION, CODE = "2.106.0", 1795202001
NATIVE_ASSETS = json.dumps({"native-assets": {
    "android_arm64": {"package:tinyasr/src/bindings.dart": ["absolute", "libtinyasr.so"]}}}).encode()
LIBAPP, LIBTINYASR = "base/lib/arm64-v8a/libapp.so", "base/lib/arm64-v8a/libtinyasr.so"


def elf(*alignments, machine=183, tail=b"", offset=0x4000, address=0x8000):
    header = bytearray(b"\x7fELF\x02\x01" + b"\0" * 58)
    header[18:20] = machine.to_bytes(2, "little")
    header[32:40] = (64).to_bytes(8, "little")
    header[54:56] = (56).to_bytes(2, "little")
    header[56:58] = (len(alignments) + 1).to_bytes(2, "little")
    # A note segment first, whose own alignment is of no account.
    segments = b"".join(kind.to_bytes(4, "little") + b"\0" * 4 + offset.to_bytes(8, "little")
                        + address.to_bytes(8, "little") + b"\0" * 24 + value.to_bytes(8, "little")
                        for kind, value in ((4, 4), *((1, value) for value in alignments)))
    return bytes(header) + segments + tail


AOT = elf(0x10000, 0x10000, tail=b"\0package:codewalk/main_v2.dart\0")


MEDIA_PERMS = "".join(f'<uses-permission android:name="{name}"/>' for name in subject.MEDIA_FGS_PERMISSIONS)
MEDIA_SERVICE = (f'<service android:name="{subject.MEDIA_FGS_SERVICE}" android:exported="false" '
                 'android:foregroundServiceType="mediaPlayback" android:stopWithTask="false"/>')


def manifest(package=subject.APPLICATION_ID, name=VERSION, code=CODE, target=36, application="", extra="", inner="",
             media_perms=MEDIA_PERMS, media_service=MEDIA_SERVICE):
    return (f'<manifest xmlns:android="http://schemas.android.com/apk/res/android" android:versionCode="{code}" '
            f'android:versionName="{name}" package="{package}">'
            f'<uses-sdk android:minSdkVersion="24" android:targetSdkVersion="{target}"/>'
            f'<uses-permission android:name="android.permission.INTERNET"/>{media_perms}{extra}'
            f"<application {application}>{media_service}{inner}</application></manifest>")


class VerifyPlayBundleTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "app-release.aab"
        self.manifest = manifest()
        self.jarsigner = "\njar verified.\n\nWarning: \nThis jar contains entries whose signer certificate is self-signed.\n"
        self.digests = [subject.PRODUCTION_SIGNER]

    def run_tool(self, command, **_):
        if command[0] == "java":
            self.assertEqual(command[3:5], ["dump", "manifest"])
            return mock.Mock(stdout=self.manifest, stderr="")
        if command[0] == "jarsigner":
            return mock.Mock(stdout=self.jarsigner, stderr="")
        return mock.Mock(stdout="".join(
            "\t SHA256: " + ":".join(digest[i:i + 2] for i in range(0, 64, 2)).upper() + "\n"
            for digest in self.digests))

    def verify(self, **files):
        entries = {"BundleConfig.pb": b"config", "BUNDLE-METADATA/x/y.map": b"map", "META-INF/KEY.RSA": b"signature",
                   "base/manifest/AndroidManifest.xml": b"proto", "base/dex/classes.dex": b"dex\n",
                   LIBAPP: AOT, LIBTINYASR: elf(0x4000),
                   "base/assets/flutter_assets/NativeAssetsManifest.json": NATIVE_ASSETS, **files.get("files", {})}
        with zipfile.ZipFile(self.path, "w") as archive:
            for name, data in entries.items():
                if data is not None:
                    archive.writestr(name, data)
        return subject.verify(self.path, VERSION, CODE, Path("bundletool.jar"), runner=self.run_tool,
                              **files.get("options", {}))

    def assert_refused(self, message, **files):
        with self.assertRaisesRegex(ValueError, message):
            self.verify(**files)

    def test_a_clean_bundle_passes(self):
        result = self.verify()
        self.assertEqual((result["version_code"], result["signer_sha256"]), (CODE, subject.PRODUCTION_SIGNER))
        self.assertEqual(result["permissions"], sorted(("android.permission.INTERNET", *subject.MEDIA_FGS_PERMISSIONS)))

    def test_missing_or_wrong_media_fgs_is_refused(self):
        for name in subject.MEDIA_FGS_PERMISSIONS:
            with self.subTest(missing=name):
                self.manifest = manifest(media_perms=MEDIA_PERMS.replace(name, "android.permission.OTHER"))
                self.assert_refused("media playback permissions")
        for bad in (
            "",
            MEDIA_SERVICE.replace('android:exported="false"', 'android:exported="true"'),
            MEDIA_SERVICE.replace('android:stopWithTask="false"', 'android:stopWithTask="true"'),
            MEDIA_SERVICE.replace('mediaPlayback', 'location'),
            MEDIA_SERVICE.replace('mediaPlayback', '0x3'),
            MEDIA_SERVICE.replace('mediaPlayback', '0xzz'),
        ):
            with self.subTest(service=bad):
                self.manifest = manifest(media_service=bad)
                self.assert_refused("MediaPlaybackService")

    def test_the_identity_version_and_code_match_the_plan(self):
        for change in ({"package": "com.example.other"}, {"name": "2.105.0"}, {"code": CODE - 1}):
            with self.subTest(change=change):
                self.manifest = manifest(**change)
                self.assert_refused("planned")

    def test_a_debuggable_or_old_target_is_refused(self):
        self.manifest = manifest(application='android:debuggable="true"')
        self.assert_refused("debuggable")
        self.manifest = manifest(target=34)
        self.assert_refused("below 35")

    def test_every_forbidden_manifest_entry_is_refused(self):
        for name in subject.FORBIDDEN_NAMES:
            for place in ({"extra": f'<uses-permission android:name="{name}" android:maxSdkVersion="32"/>'},
                          {"inner": f'<receiver><intent-filter><action android:name="{name}"/></intent-filter></receiver>'}):
                with self.subTest(name=name):
                    self.manifest = manifest(**place)
                    self.assert_refused("still declares")

    def test_every_updater_trace_is_refused_in_any_dex_and_in_the_aot(self):
        for marker in subject.UPDATER_DEX_MARKERS:
            for name in ("base/dex/classes.dex", "base/dex/classes3.dex"):
                with self.subTest(marker=marker, name=name):
                    self.assert_refused("still holds the updater", files={name: b"dex\n" + marker})
        for marker in subject.UPDATER_AOT_MARKERS:
            with self.subTest(marker=marker):
                self.assert_refused("still holds the updater", files={LIBAPP: AOT + marker})

    def test_another_entry_point_module_or_abi_is_refused(self):
        self.assert_refused("lacks the v2", files={LIBAPP: elf(0x4000)})
        self.assert_refused("only the base module", files={"extra/manifest/AndroidManifest.xml": b"proto"})
        self.assert_refused("only arm64-v8a", files={"base/lib/x86_64/libapp.so": AOT})
        self.assert_refused("no dex", files={"base/dex/classes.dex": None})
        self.assert_refused("tinyasr library is missing", files={LIBTINYASR: None})

    def test_a_library_for_4_kb_pages_is_refused(self):
        for library in (elf(0x1000), elf(0x4000, 0x1000), elf(), b"\x7fELF", elf(0xC000),
                        elf(0x4000, offset=0x5000), elf(0x4000, address=0x9000)):
            with self.subTest(library=library[:80]):
                self.assert_refused("16 KB|ELF", files={"base/lib/arm64-v8a/libother.so": library})

    def test_a_library_for_another_machine_is_refused(self):
        self.assert_refused("not an AArch64", files={"base/lib/arm64-v8a/libother.so": elf(0x4000, machine=62)})

    def test_an_unsigned_partly_signed_or_foreign_bundle_is_refused(self):
        clean = self.jarsigner
        for output in ("jar is unsigned.\n", clean + "This jar contains unsigned entries which have not been "
                       "integrity-checked.\n"):
            self.jarsigner = output
            with self.subTest(output=output):
                self.assert_refused("not wholly signed")
        self.jarsigner = clean
        for digests in ([], ["ab" * 32], [subject.PRODUCTION_SIGNER, "ab" * 32]):
            self.digests = digests
            with self.subTest(digests=digests):
                self.assert_refused("is not the expected")
        self.digests = ["ab" * 32]
        self.verify(options={"signer": "ab" * 32})

    def test_a_failing_tool_is_a_refusal(self):
        self.verify()
        failure = subprocess.CalledProcessError(1, ["jarsigner"], output="digest error", stderr="")
        with mock.patch.object(subject, "verify", side_effect=failure), mock.patch("sys.stderr"):
            self.assertEqual(subject.main(["x", "--bundle", "a", "--bundletool", "b", "--version", VERSION,
                                           "--version-code", str(CODE)]), 1)


if __name__ == "__main__":
    unittest.main()
