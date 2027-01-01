import io
import json
from pathlib import Path
import plistlib
import tarfile
import tempfile
import unittest
from unittest import mock
import zipfile

import verify_v2_artifacts as subject

V2_AOT = b"\0snapshot package:codewalk/main_v2.dart \0"
UPDATER_AOT = V2_AOT + b"\0".join(subject.UPDATER_AOT_MARKERS)
UPDATER_DEX = b"dex\n" + b"\0".join(subject.UPDATER_DEX_MARKERS)
LEGACY_AOT = b"\0snapshot package:codewalk/main.dart \0"
SIGNER = ("Signer #1 certificate DN: CN=Helio, O=Verseles\n"
          "Signer #1 certificate SHA-256 digest: " + subject.PRODUCTION_SIGNER + "\n")
NATIVE_ASSETS = json.dumps({"format-version": [1, 0, 0], "native-assets": {
    target: {"package:tinyasr/src/bindings.dart": ["absolute", path]} for target, path in (
        ("android_arm64", "libtinyasr.so"), ("linux_x64", "libtinyasr.so"), ("linux_arm64", "libtinyasr.so"),
        ("windows_x64", "tinyasr.dll"), ("macos_arm64", "tinyasr.framework/tinyasr"))}}).encode()
WRONG_TARGET = json.dumps({"native-assets": {
    "linux_riscv64": {"package:tinyasr/src/bindings.dart": ["absolute", "libtinyasr.so"]}}}).encode()
WRONG_PATH = NATIVE_ASSETS.replace(b"tinyasr.", b"other.").replace(b"/tinyasr", b"/other")
BUSYBOX = subject.ROOT / "third_party/busybox-w32"
DEBUG_SIGNER = ("Signer #1 certificate DN: C=US, O=Android, CN=Android Debug\n"
                "Signer #1 certificate SHA-256 digest: " + "cd" * 32 + "\n")
VERSION, CODE = "2.0.0-beta.1", 1792802000


def elf(machine):
    header = bytearray(b"\x7fELF\x02\x01" + b"\0" * 58)
    header[18:20] = machine.to_bytes(2, "little")
    return bytes(header)


def pe_exe(machine=subject.PE_MACHINE_AMD64, linker=(14, 52)):
    pe_offset = 0x80
    buf = bytearray(pe_offset + 28)
    buf[pe_offset + 26:pe_offset + 28] = bytes(linker)
    buf[0:2] = b"MZ"
    buf[60:64] = pe_offset.to_bytes(4, "little")
    buf[pe_offset:pe_offset + 4] = b"PE\x00\x00"
    buf[pe_offset + 4:pe_offset + 6] = machine.to_bytes(2, "little")
    return bytes(buf)


def vc_library(major=14, minor=52, **kwargs):
    fixed = b"\xbd\x04\xef\xfe" + (0x10000).to_bytes(4, "little") + (major << 16 | minor).to_bytes(4, "little")
    return pe_exe(**kwargs) + fixed + b"\0" * 40


def macho_thin(cpu=subject.MACHO_CPU_TYPE_ARM64):
    return b"\xcf\xfa\xed\xfe" + cpu.to_bytes(4, "little") + b"\0" * 24


def macho_fat(cpus=(subject.MACHO_CPU_TYPE_ARM64, subject.MACHO_CPU_TYPE_X86_64)):
    buf = bytearray(b"\xca\xfe\xba\xbe" + len(cpus).to_bytes(4, "big"))
    for cpu in cpus:
        buf += cpu.to_bytes(4, "big") + b"\0" * 16
    return bytes(buf)


class ArtifactFixture:
    def __init__(self, root: Path, version=VERSION):
        self.root = root
        self.version = version
        self.badging = (f"package: name='com.verseles.codewalk' versionCode='{CODE}' "
                        f"versionName='{version}' platformBuildVersionName='16'\n")
        self.manifest = (
            "".join(f'A: name="{name}"\n'
                    for name in (*subject.UPDATER_PERMISSIONS, *subject.UPDATER_RECEIVERS))
            + "".join(f'  E: uses-permission (line=1)\n    A: android:name(0x01010003)="{name}"\n'
                      for name in subject.MEDIA_FGS_PERMISSIONS)
            + '  E: application (line=2)\n'
            + '    E: service (line=3)\n'
            + f'      A: android:name(0x01010003)="{subject.MEDIA_FGS_SERVICE}"\n'
            + '      A: android:exported(0x01010010)=(type 0x12)0x0\n'
            + '      A: android:stopWithTask(0x0101036a)=(type 0x12)0x0\n'
            + '      A: android:foregroundServiceType(0x01010599)=(type 0x11)0x2\n'
            + '  E: queries (line=4)\n'
        )
        self.certs = SIGNER

    def apk(self, libs=None, dex=(UPDATER_DEX,)):
        path = self.root / "codewalk-android-arm64.apk"
        libs = {"lib/arm64-v8a/libapp.so": UPDATER_AOT, "lib/arm64-v8a/libflutter.so": b"engine",
                "lib/arm64-v8a/libtinyasr.so": elf(183),
                "assets/flutter_assets/NativeAssetsManifest.json": NATIVE_ASSETS} if libs is None else libs
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("AndroidManifest.xml", b"manifest")
            for index, code in enumerate(dex, 1):
                archive.writestr("classes.dex" if index == 1 else f"classes{index}.dex", code)
            for name, data in libs.items():
                archive.writestr(name, data)
        return path

    def linux(self, target, machine=None, libapp=V2_AOT, extra=None):
        path = self.root / f"codewalk-{target}.tar.gz"
        files = {"./codewalk": elf(machine or subject.ELF_MACHINE[target]),
                 "./updater/install.sh": (subject.ROOT / "install.sh").read_bytes(),
                 "./lib/libapp.so": libapp, "./lib/libflutter_linux_gtk.so": b"engine",
                 "./lib/libtinyasr.so": elf(subject.ELF_MACHINE[target]),
                 "./data/flutter_assets/NativeAssetsManifest.json": NATIVE_ASSETS,
                 "./data/flutter_assets/AssetManifest.bin": b"assets",
                 "./data/flutter_assets/version.json": json.dumps({"version": self.version}).encode(),
                 **(extra or {})}
        with tarfile.open(path, "w:gz") as archive:
            for name, data in files.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        return path

    def windows(self, exe=None, app_so=V2_AOT, extra=None, backslash=False):
        path = self.root / "codewalk-windows-x64.zip"
        sep = "\\" if backslash else "/"
        files = {
            "codewalk.exe": pe_exe() if exe is None else exe,
            "flutter_windows.dll": b"engine",
            "updater/codewalk_updater.exe": pe_exe(),
            "tinyasr.dll": pe_exe(),
            "msvcp140.dll": vc_library(),
            "vcruntime140.dll": vc_library(),
            "vcruntime140_1.dll": vc_library(),
            f"busybox{sep}busybox64u.exe": (BUSYBOX / "busybox64u.exe").read_bytes(),
            f"busybox{sep}LICENSE.txt": (BUSYBOX / "LICENSE").read_bytes(),
            f"busybox{sep}SOURCE.txt": (BUSYBOX / "README.md").read_bytes(),
            f"data{sep}flutter_assets{sep}NativeAssetsManifest.json": NATIVE_ASSETS,
            f"data{sep}icudtl.dat": b"icu",
            f"data{sep}app.so": app_so,
            f"data{sep}flutter_assets{sep}AssetManifest.bin": b"assets",
            **(extra or {}),
        }
        with zipfile.ZipFile(path, "w") as archive:
            for name, data in files.items():
                archive.writestr(name, data)
        return path

    def macos(self, binary=None, aot=V2_AOT, bundle_id=subject.APPLICATION_ID, version=None,
              plist_fmt=plistlib.FMT_XML, extra=None, symlinks=None):
        path = self.root / "codewalk-macos-arm64.tar.gz"
        plist_data = plistlib.dumps(
            {
                "CFBundleIdentifier": bundle_id,
                "CFBundleShortVersionString": self.version if version is None else version,
            },
            fmt=plist_fmt,
        )
        files = {
            "codewalk.app/Contents/MacOS/codewalk": macho_thin() if binary is None else binary,
            "codewalk.app/Contents/Info.plist": plist_data,
            "codewalk.app/Contents/Frameworks/App.framework/Versions/A/App": aot,
            "codewalk.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/AssetManifest.bin": b"a",
            "codewalk.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/NativeAssetsManifest.json":
                NATIVE_ASSETS,
            "codewalk.app/Contents/Frameworks/tinyasr.framework/Versions/A/tinyasr": macho_thin(),
            "codewalk.app/Contents/Frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS": b"engine",
            **(extra or {}),
        }
        with tarfile.open(path, "w:gz") as archive:
            for name, data in files.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
            for link_path, target in (symlinks or {"codewalk.app/Contents/Frameworks/App.framework/Versions/Current": "A"}).items():
                link = tarfile.TarInfo(link_path)
                link.type = tarfile.SYMTYPE
                link.linkname = target
                archive.addfile(link)
        return path

    def runner(self, command, **_):
        output = {"badging": self.badging, "xmltree": self.manifest}.get(command[2], self.certs)
        return mock.Mock(stdout=output)

    def paths(self, **overrides):
        build = {
            "apk": self.apk,
            "linux-x64": lambda: self.linux("linux-x64"),
            "linux-arm64": lambda: self.linux("linux-arm64"),
            "windows-x64": self.windows,
            "macos-arm64": self.macos,
        }
        return {key: overrides[key] if key in overrides else make() for key, make in build.items()}


class VerifyV2ArtifactsTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.fixture = ArtifactFixture(self.root)
        patcher = mock.patch.object(subject, "aapt2", return_value="/sdk/build-tools/36.0.0/aapt2")
        patcher.start()
        self.addCleanup(patcher.stop)

    def verify(self, paths=None, tag="v2.0.0-beta.1", version=None, kind="beta"):
        resolved_version = self.fixture.version if version is None else version
        return subject.verify(tag, resolved_version, CODE, "f" * 40, paths or self.fixture.paths(),
                              self.root / "out", kind=kind, runner=self.fixture.runner)

    def test_all_five_v2_assets_produce_a_bound_beta_manifest(self):
        manifest = self.verify()
        self.assertEqual(sorted(manifest["assets"]), sorted(subject.ASSETS.values()))
        self.assertEqual(manifest["schema"], 1)
        self.assertEqual(manifest["entry_point"], "lib/main_v2.dart")
        self.assertTrue(manifest["prerelease"])
        self.assertFalse(manifest["make_latest"])
        apk = manifest["assets"]["codewalk-android-arm64.apk"]
        self.assertEqual((apk["version_code"], apk["signer_sha256"]), (CODE, subject.PRODUCTION_SIGNER))
        self.assertEqual(manifest["assets"]["codewalk-windows-x64.zip"]["architecture"], "x64")
        self.assertEqual(manifest["assets"]["codewalk-macos-arm64.tar.gz"]["architecture"], "arm64")
        written = json.loads((self.root / "out/release-manifest.json").read_text())
        self.assertEqual(written["commit"], "f" * 40)
        sums = (self.root / "out/SHA256SUMS").read_text().splitlines()
        self.assertEqual(len(sums), 5)
        self.assertIn(f"{apk['sha256']}  codewalk-android-arm64.apk", sums)

    def test_stable_v2_0_0_sets_non_prerelease_and_latest_flags(self):
        self.fixture = ArtifactFixture(self.root, version="2.0.0")
        manifest = self.verify(tag="v2.0.0", version="2.0.0", kind="stable")
        self.assertFalse(manifest["prerelease"])
        self.assertTrue(manifest["make_latest"])
        self.assertEqual(manifest["schema"], 1)

    def test_kind_and_version_must_agree(self):
        with self.assertRaisesRegex(ValueError, "stable kind requires 2.0.0"):
            self.verify(tag="v2.0.0-beta.1", version="2.0.0-beta.1", kind="stable")
        self.fixture = ArtifactFixture(self.root, version="2.0.0")
        with self.assertRaisesRegex(ValueError, "beta kind requires"):
            self.verify(tag="v2.0.0", version="2.0.0", kind="beta")

    def test_a_legacy_or_missing_bootstrap_is_refused(self):
        for libapp, message in ((LEGACY_AOT, "lacks the v2"), (V2_AOT + LEGACY_AOT, "legacy"), (b"", "missing")):
            with self.subTest(message=message):
                with self.assertRaisesRegex(ValueError, message):
                    self.verify(self.fixture.paths(**{"linux-arm64": self.fixture.linux("linux-arm64", libapp=libapp)}))
                with self.assertRaisesRegex(ValueError, message):
                    self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(app_so=libapp)}))
                with self.assertRaisesRegex(ValueError, message):
                    self.verify(self.fixture.paths(**{"macos-arm64": self.fixture.macos(aot=libapp)}))
                with self.assertRaisesRegex(ValueError, message):
                    libs = {"lib/arm64-v8a/libflutter.so": b"engine"}
                    if libapp:
                        libs["lib/arm64-v8a/libapp.so"] = libapp
                    self.verify(self.fixture.paths(apk=self.fixture.apk(libs)))

    def test_a_missing_foreign_or_unnamed_dictation_library_is_refused(self):
        frameworks = "codewalk.app/Contents/Frameworks"
        assets = "data/flutter_assets/NativeAssetsManifest.json"
        x64_mac = macho_thin(cpu=subject.MACHO_CPU_TYPE_X86_64)
        mac_assets = f"{frameworks}/App.framework/Versions/A/Resources/flutter_assets/NativeAssetsManifest.json"
        cases = {
            "linux-x64": (lambda extra: self.fixture.linux("linux-x64", extra=extra),
                          "./lib/libtinyasr.so", elf(183), f"./{assets}"),
            "linux-arm64": (lambda extra: self.fixture.linux("linux-arm64", extra=extra),
                            "./lib/libtinyasr.so", elf(62), f"./{assets}"),
            "windows-x64": (lambda extra: self.fixture.windows(extra=extra), "tinyasr.dll", pe_exe(0x014C), assets),
            "macos-arm64": (lambda extra: self.fixture.macos(extra=extra),
                            f"{frameworks}/tinyasr.framework/Versions/A/tinyasr", x64_mac, mac_assets),
            "apk": (lambda extra: self.fixture.apk({
                "lib/arm64-v8a/libapp.so": UPDATER_AOT, "lib/arm64-v8a/libtinyasr.so": elf(183),
                "assets/flutter_assets/NativeAssetsManifest.json": NATIVE_ASSETS, **extra}),
                "lib/arm64-v8a/libtinyasr.so", elf(62), "assets/flutter_assets/NativeAssetsManifest.json"),
        }
        for key, (make, library, foreign, manifest) in cases.items():
            for extra, message in (({library: b""}, "missing"), ({library: foreign}, "another architecture"),
                                   ({manifest: b"{}"}, "does not name"),
                                   ({manifest: WRONG_TARGET}, "does not name"), ({manifest: WRONG_PATH}, "does not name")):
                with self.subTest(key=key, message=message), self.assertRaisesRegex(ValueError, message):
                    self.verify(self.fixture.paths(**{key: make(extra)}))

    def test_windows_bundle_accepts_backslash_separators_and_refuses_bad_arch_or_unsafe(self):
        manifest = self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(backslash=True)}))
        self.assertEqual(manifest["assets"]["codewalk-windows-x64.zip"]["architecture"], "x64")

        with self.assertRaisesRegex(ValueError, "Windows x64 PE"):
            self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(exe=pe_exe(machine=0x014C))}))
        with self.assertRaisesRegex(ValueError, "updater missing"):
            self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(
                extra={"updater/codewalk_updater.exe": pe_exe(machine=0x014C)})}))
        with self.assertRaisesRegex(ValueError, "runtime libraries"):
            self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(
                extra={"updater/codewalk_updater.exe": pe_exe() + b"VCRUNTIME140.dll"})}))
        with self.assertRaisesRegex(ValueError, "unsafe"):
            self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(extra={"../escape.dll": b"x"})}))

    def test_windows_bundle_carries_a_vc_runtime_as_new_as_its_toolset(self):
        newer = {name: vc_library(minor=53) for name in ("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")}
        self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(extra=newer)}))
        for extra, message in (
            ({"msvcp140.dll": b""}, "msvcp140.dll missing"),
            ({"vcruntime140_1.dll": vc_library(machine=0x014C)}, "vcruntime140_1.dll missing, or not"),
            ({"msvcp140.dll": vc_library(minor=28)}, r"msvcp140.dll 14\.28 is older than the toolset 14\.52"),
            ({"vcruntime140.dll": pe_exe()}, r"vcruntime140.dll 0\.0 is older"),
            # A plugin that needs one more than the app itself.
            ({"some_plugin.dll": pe_exe() + b"\0MSVCP140_ATOMIC_WAIT.dll\0"}, "msvcp140_atomic_wait.dll missing"),
            ({"some_plugin.dll": pe_exe() + b"\0VCOMP140.DLL\0"}, "vcomp140.dll missing"),
            # The bytes of a version resource, but not one.
            ({"msvcp140.dll": pe_exe() + b"\xbd\x04\xef\xfe" + b"\xff" * 48}, r"msvcp140.dll 0\.0 is older"),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(extra=extra)}))

    def test_windows_bundle_carries_the_exact_busybox_with_its_license_and_source(self):
        for extra, message in (
            ({"busybox/busybox64u.exe": b""}, "busybox64u.exe missing"),
            ({"busybox/busybox64u.exe": pe_exe()}, "busybox64u.exe missing, or not FRP-6354"),
            ({"busybox/LICENSE.txt": b""}, "LICENSE.txt missing"),
            ({"busybox/SOURCE.txt": b"busybox-w32-FRP-5857-g3681e397f.tgz"}, "SOURCE.txt missing, or not about"),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                self.verify(self.fixture.paths(**{"windows-x64": self.fixture.windows(extra=extra)}))

    def test_every_place_that_names_the_busybox_agrees_with_the_files(self):
        source = BUSYBOX / f"busybox-w32-{subject.BUSYBOX_VERSION}.tgz"
        self.assertEqual(subject.sha256_bytes((BUSYBOX / "busybox64u.exe").read_bytes()), subject.BUSYBOX_SHA256)
        readme = (BUSYBOX / "README.md").read_text(encoding="utf-8")
        self.assertIn(subject.sha256_bytes(source.read_bytes()), readme)
        with tarfile.open(source) as archive:
            self.assertEqual(archive.extractfile("busybox-w32/.frp_describe").read().decode().strip(),
                             subject.BUSYBOX_VERSION)
            self.assertEqual(archive.extractfile("busybox-w32/LICENSE").read().splitlines(),
                             (BUSYBOX / "LICENSE").read_bytes().splitlines())
        for name in ("third_party/busybox-w32/README.md", "windows/CMakeLists.txt",
                     "packages/codewalk_ssh/lib/src/windows_tools.dart"):
            with self.subTest(name=name):
                self.assertIn(subject.BUSYBOX_SHA256, (subject.ROOT / name).read_text(encoding="utf-8"))
        for name in ("NOTICE", "packages/codewalk_ssh/lib/src/windows_tools.dart"):
            with self.subTest(name=name):
                self.assertIn(subject.BUSYBOX_VERSION, (subject.ROOT / name).read_text(encoding="utf-8"))

    def test_macos_bundle_accepts_universal_fat_and_binary_plist_and_refuses_x64_only_or_bad_metadata(self):
        fat = self.fixture.macos(binary=macho_fat(), plist_fmt=plistlib.FMT_BINARY)
        manifest = self.verify(self.fixture.paths(**{"macos-arm64": fat}))
        self.assertEqual(manifest["assets"]["codewalk-macos-arm64.tar.gz"]["architectures"], ["arm64", "x64"])

        x64_only = self.fixture.macos(binary=macho_thin(cpu=subject.MACHO_CPU_TYPE_X86_64))
        with self.assertRaisesRegex(ValueError, "macOS arm64 Mach-O"):
            self.verify(self.fixture.paths(**{"macos-arm64": x64_only}))

        wrong_id = self.fixture.macos(bundle_id="com.example.other")
        with self.assertRaisesRegex(ValueError, "bundle id"):
            self.verify(self.fixture.paths(**{"macos-arm64": wrong_id}))

        wrong_ver = self.fixture.macos(version="1.265.1")
        with self.assertRaisesRegex(ValueError, "CFBundleShortVersionString"):
            self.verify(self.fixture.paths(**{"macos-arm64": wrong_ver}))

        escape_link = self.fixture.macos(symlinks={"codewalk.app/Contents/evil": "../../../../etc/passwd"})
        with self.assertRaisesRegex(ValueError, "unsafe link"):
            self.verify(self.fixture.paths(**{"macos-arm64": escape_link}))

    def test_an_apk_without_a_trace_of_its_updater_is_refused(self):
        # The same lists prove that the Google Play bundle has no updater, so a
        # trace that stops being one must not go unseen (#737).
        split = self.fixture.apk(dex=(b"dex", UPDATER_DEX))
        self.verify(self.fixture.paths(apk=split))
        for marker in subject.UPDATER_AOT_MARKERS:
            libs = {"lib/arm64-v8a/libapp.so": UPDATER_AOT.replace(marker, b"")}
            with self.subTest(marker=marker), self.assertRaisesRegex(ValueError, "lacks the updater"):
                self.verify(self.fixture.paths(apk=self.fixture.apk(libs)))
        for marker in subject.UPDATER_DEX_MARKERS:
            apk = self.fixture.apk(dex=(UPDATER_DEX.replace(marker, b""),))
            with self.subTest(marker=marker), self.assertRaisesRegex(ValueError, "lacks the updater"):
                self.verify(self.fixture.paths(apk=apk))
        whole = self.fixture.manifest
        for name in (*subject.UPDATER_PERMISSIONS, *subject.UPDATER_RECEIVERS):
            self.fixture.manifest = whole.replace(name, "other")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "manifest lacks"):
                self.verify()

    def test_an_apk_without_valid_media_fgs_is_refused(self):
        whole = self.fixture.manifest
        for name in subject.MEDIA_FGS_PERMISSIONS:
            self.fixture.manifest = whole.replace(name, "other")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "media playback permissions"):
                self.verify()
        self.fixture.manifest = whole.replace(subject.MEDIA_FGS_SERVICE, "other.Service")
        with self.assertRaisesRegex(ValueError, "exactly once"):
            self.verify()
        self.fixture.manifest = whole.replace("exported(0x01010010)=(type 0x12)0x0", "exported(0x01010010)=(type 0x12)0xffffffff")
        with self.assertRaisesRegex(ValueError, "exported=false"):
            self.verify()
        self.fixture.manifest = whole.replace("stopWithTask(0x0101036a)=(type 0x12)0x0", "stopWithTask(0x0101036a)=(type 0x12)0xffffffff")
        with self.assertRaisesRegex(ValueError, "stopWithTask=false"):
            self.verify()
        self.fixture.manifest = whole.replace("foregroundServiceType(0x01010599)=(type 0x11)0x2", "foregroundServiceType(0x01010599)=(type 0x11)0x8")
        with self.assertRaisesRegex(ValueError, "foregroundServiceType=mediaPlayback"):
            self.verify()
        self.fixture.manifest = whole.replace("foregroundServiceType(0x01010599)=(type 0x11)0x2", "foregroundServiceType(0x01010599)=(type 0x11)0x3")
        with self.assertRaisesRegex(ValueError, "foregroundServiceType=mediaPlayback"):
            self.verify()
        self.fixture.manifest = whole.replace("foregroundServiceType(0x01010599)=(type 0x11)0x2", "foregroundServiceType(0x01010599)=(type 0x11)0xzz")
        with self.assertRaisesRegex(ValueError, "foregroundServiceType=mediaPlayback"):
            self.verify()
        self.fixture.manifest = whole.replace(
            '  E: uses-permission (line=1)\n    A: android:name(0x01010003)="android.permission.WAKE_LOCK"\n',
            '  E: other (line=1)\n    A: android:name(0x01010003)="android.permission.WAKE_LOCK"\n',
        )
        with self.assertRaisesRegex(ValueError, "media playback permissions"):
            self.verify()
        # Child <meta-data> carrying the service name must not spoof the service element.
        self.fixture.manifest = whole.replace(
            f'      A: android:name(0x01010003)="{subject.MEDIA_FGS_SERVICE}"\n',
            '      A: android:name(0x01010003)="other.Service"\n'
            '      E: meta-data (line=5)\n'
            f'        A: android:name(0x01010003)="{subject.MEDIA_FGS_SERVICE}"\n',
        )
        with self.assertRaisesRegex(ValueError, "exactly once"):
            self.verify()
        # Service as last child inside <application> must not bleed into sibling <queries>.
        self.fixture.manifest = whole.replace(
            '  E: queries (line=4)\n',
            '  E: queries (line=4)\n    A: android:exported(0x01010010)=(type 0x12)0xffffffff\n',
        )
        self.verify()

    def test_media_fgs_xmltree_accepts_aapt2_untyped_booleans_and_flags(self):
        whole = self.fixture.manifest
        self.fixture.manifest = (
            whole.replace('=(type 0x12)0x0', '=false')
            .replace('=(type 0x11)0x2', '=0x2')
        )
        self.verify()
        for bad, msg in (
            ('=false\n', '=false_evil\n'),
            ('=0x2\n', '=0x20\n'),
        ):
            with self.subTest(bad=msg):
                self.fixture.manifest = (
                    whole.replace('=(type 0x12)0x0', '=false')
                    .replace('=(type 0x11)0x2', '=0x2')
                    .replace(bad, msg, 1)
                )
                with self.assertRaises(ValueError):
                    self.verify()

    def test_an_apk_with_other_abis_is_refused(self):
        libs = {"lib/arm64-v8a/libapp.so": V2_AOT, "lib/x86_64/libapp.so": V2_AOT}
        with self.assertRaisesRegex(ValueError, "only arm64-v8a"):
            self.verify(self.fixture.paths(apk=self.fixture.apk(libs)))

    def test_the_apk_identity_and_version_must_match_the_plan(self):
        for badging in ("package: name='com.verseles.codewalk.v2preview' versionCode='1792802000' versionName='2.0.0-beta.1'\n",
                        "package: name='com.verseles.codewalk' versionCode='1792800000' versionName='2.0.0-beta.1'\n",
                        "package: name='com.verseles.codewalk' versionCode='1792802000' versionName='1.265.0'\n",
                        "nothing\n"):
            with self.subTest(badging=badging), self.assertRaises(ValueError):
                self.fixture.badging = badging
                self.verify()

    def test_a_debug_or_ambiguous_signer_is_refused(self):
        for certs in (DEBUG_SIGNER, "", SIGNER + "Signer #2 certificate DN: CN=Other\n"
                      "Signer #2 certificate SHA-256 digest: " + "ef" * 32 + "\n"):
            with self.subTest(certs=certs), self.assertRaises(ValueError):
                self.fixture.certs = certs
                self.verify()

    def test_another_release_key_is_refused(self):
        self.fixture.certs = SIGNER.replace(subject.PRODUCTION_SIGNER, "ab" * 32)
        with self.assertRaisesRegex(ValueError, "not the production signer"):
            self.verify()

    def test_a_linux_bundle_for_the_wrong_architecture_is_refused(self):
        wrong = self.fixture.linux("linux-x64", machine=183)
        with self.assertRaisesRegex(ValueError, "linux-x64 ELF"):
            self.verify(self.fixture.paths(**{"linux-x64": wrong}))

    def test_an_incomplete_or_unsafe_bundle_is_refused(self):
        unsafe = self.fixture.linux("linux-x64", extra={"../escape": b"x"})
        with self.assertRaisesRegex(ValueError, "unsafe"):
            self.verify(self.fixture.paths(**{"linux-x64": unsafe}))

    def test_asset_names_and_the_tag_are_exact(self):
        renamed = self.root / "other.apk"
        self.fixture.apk().rename(renamed)
        with self.assertRaisesRegex(ValueError, "must be named"):
            self.verify(self.fixture.paths(apk=renamed))
        with self.assertRaisesRegex(ValueError, "does not name"):
            self.verify(tag="v2.0.0-beta.2")


if __name__ == "__main__":
    unittest.main()
