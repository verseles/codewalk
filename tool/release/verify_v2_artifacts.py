#!/usr/bin/env python3
"""Verifies CodeWalk 2 release artifacts and writes their manifest.

Exactly five binary assets ship: the Android arm64 APK, Linux x64 and ARM64
bundles, Windows x64 zip, and macOS Apple Silicon (arm64) bundle. Each must
carry the v2 app compiled from lib/main_v2.dart: its AOT library names the v2
entry library and not the legacy one. The APK must be the production package,
signed with the production key (never the debug key), arm64-only, with the
planned versionName and versionCode, and must hold every trace of the updater
that verify_play_bundle.py refuses in the Google Play bundle (#737). Desktop executables must match their
architectures. Every asset carries the tinyasr library (#640) for its
architecture, named by the bundle's native assets manifest. The manifest and
SHA256SUMS record what was verified, bound to
each digest.

Usage:
  verify_v2_artifacts.py --kind beta|stable --tag T --version V
      --apk-version-code C --commit SHA --apk PATH --linux-x64 PATH
      --linux-arm64 PATH --windows-x64 PATH --macos-arm64 PATH --out DIR
"""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tarfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_codes import LEDGER, aapt2  # noqa: E402
from release_plan import BETA_VERSION, STABLE_VERSION  # noqa: E402

ENTRY_POINT = "lib/main_v2.dart"
# Android installs an update only over an APK signed by the same key.
PRODUCTION_SIGNER = json.loads(LEDGER.read_text(encoding="utf-8"))["production_signer"]["sha256"]
APPLICATION_ID = "com.verseles.codewalk"
# Dart snapshots keep library URIs (private class names are not kept), so
# the entry library names the bootstrap: the published v1 libapp.so holds
# package:codewalk/main.dart, a v2 build holds main_v2.dart instead.
V2_MARKER = b"package:codewalk/main_v2.dart"
LEGACY_MARKER = b"package:codewalk/main.dart"
# What the self-updater leaves in a build: all of it in the GitHub APK and none
# in the Google Play bundle (#737). Requiring it here keeps the refusal there
# honest: a marker that a refactor or R8 makes meaningless fails the release.
UPDATER_PERMISSIONS = ("android.permission.REQUEST_INSTALL_PACKAGES",
                       "android.permission.UPDATE_PACKAGES_WITHOUT_USER_ACTION")
UPDATER_RECEIVERS = ("com.verseles.codewalk.ApkInstallStatusReceiver", "com.verseles.codewalk.SelfUpdateReceiver")
# What the Android mediaPlayback foreground service declares in both builds (#756).
MEDIA_FGS_PERMISSIONS = ("android.permission.FOREGROUND_SERVICE",
                         "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
                         "android.permission.WAKE_LOCK")
MEDIA_FGS_SERVICE = "com.verseles.codewalk.MediaPlaybackService"
# Strings and platform names, since R8 may rename the app's own classes.
UPDATER_DEX_MARKERS = (b"com.verseles.codewalk/v2-apk-install", b"cw2_apk_update", b"canRequestPackageInstalls",
                       b"Landroid/content/pm/PackageInstaller$SessionParams;",
                       b"android.settings.MANAGE_UNKNOWN_APP_SOURCES")
UPDATER_AOT_MARKERS = (b"com.verseles.codewalk/v2-apk-install", b"application/vnd.github+json",
                       b"package:codewalk/platform/releases/apk_installer_io.dart",
                       b"package:codewalk/platform/releases/apk_fetcher_io.dart",
                       b"package:codewalk/platform/releases/apk_file_store_io.dart",
                       b"package:codewalk/platform/releases/linux_installer_io.dart",
                       b"releases/tag/v1.265.1")
TINYASR_ASSET = "package:tinyasr/src/bindings.dart"
ASSETS = {
    "apk": "codewalk-android-arm64.apk",
    "linux-x64": "codewalk-linux-x64.tar.gz",
    "linux-arm64": "codewalk-linux-arm64.tar.gz",
    "windows-x64": "codewalk-windows-x64.zip",
    "macos-arm64": "codewalk-macos-arm64.tar.gz",
}
ELF_MACHINE = {"linux-x64": 62, "linux-arm64": 183}
PE_MACHINE_AMD64 = 0x8664
# The separate GPL program of the Windows build (third_party/busybox-w32).
BUSYBOX_VERSION = "FRP-6354-g5f09fb446"
BUSYBOX_SHA256 = "36b266923fc5765b42f5f981319f39568498fba60b53ccf26e8fc1e575e2a9a9"
VC_RUNTIME = re.compile(rb"(?i)(?<![a-z0-9_])(?:msvc[pr]|vcruntime|concrt|vccorlib|vcomp|mfcm?)\d+[a-z0-9_]*\.dll")
MACHO_CPU_TYPE_ARM64 = 0x0100000C
MACHO_CPU_TYPE_X86_64 = 0x01000007


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def require_v2_aot(name: str, libapp: bytes) -> None:
    if not libapp:
        raise ValueError(f"{name}: missing AOT library (not an AOT release build)")
    if V2_MARKER not in libapp:
        raise ValueError(f"{name}: AOT library lacks the v2 bootstrap; it was not built from {ENTRY_POINT}")
    if LEGACY_MARKER in libapp:
        raise ValueError(f"{name}: AOT library contains the legacy bootstrap")


def require_tinyasr(name: str, library: bytes, machine, native_assets: bytes, target: str, file: str) -> None:
    """The dictation library Dart opens at run time: without it the build still
    succeeds, and tinyasr would only be missing on the user's device."""
    if not library:
        raise ValueError(f"{name}: the tinyasr library is missing")
    if not machine(library):
        raise ValueError(f"{name}: the tinyasr library is for another architecture")
    try:
        path = json.loads(native_assets)["native-assets"][target][TINYASR_ASSET][-1]
    except (ValueError, KeyError, IndexError, TypeError):
        path = None
    if not isinstance(path, str) or path.replace("\\", "/").split("/")[-1] != file:
        raise ValueError(f"{name}: the native assets manifest does not name the tinyasr library for {target}")


def _is_elf(data: bytes, machine: int) -> bool:
    return (len(data) >= 20 and data[:6] == b"\x7fELF\x02\x01"
            and int.from_bytes(data[18:20], "little") == machine)


def _is_pe_amd64(data: bytes) -> bool:
    if len(data) < 64 or data[:2] != b"MZ":
        return False
    pe_offset = int.from_bytes(data[60:64], "little")
    return (len(data) >= pe_offset + 6 and data[pe_offset:pe_offset + 4] == b"PE\x00\x00"
            and int.from_bytes(data[pe_offset + 4:pe_offset + 6], "little") == PE_MACHINE_AMD64)


def _pe_linker_version(data: bytes) -> tuple[int, int]:
    """The toolset that linked a PE, as its optional header says."""
    header = int.from_bytes(data[60:64], "little") + 24
    major, minor = data[header + 2:header + 4]
    return (major, minor)


def _pe_file_version(data: bytes) -> tuple[int, int]:
    """Major and minor of the version resource, or (0, 0) without one."""
    at = data.find(b"\xbd\x04\xef\xfe\0\0\1\0")  # VS_FIXEDFILEINFO, structure 1.0
    if at < 0 or len(data) < at + 12:
        return (0, 0)
    high = int.from_bytes(data[at + 8:at + 12], "little")
    return (high >> 16, high & 0xFFFF)


def require_vc_runtime(archive_name: str, files: dict[str, bytes]) -> None:
    """Every Visual C++ runtime library that [files] name is among them, and
    none is older than the toolset that linked the executable (#780)."""
    bundled = {name.lower(): data for name, data in files.items()}
    needed = {"msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"}
    for data in bundled.values():
        needed.update(name.decode().lower() for name in VC_RUNTIME.findall(data))
    built = _pe_linker_version(bundled["codewalk.exe"])
    for name in sorted(needed):
        library = bundled.get(name, b"")
        if not _is_pe_amd64(library):
            raise ValueError(f"{archive_name}: {name} missing, or not a Windows x64 PE library")
        found = _pe_file_version(library)
        if found < built:
            raise ValueError(f"{archive_name}: {name} {found[0]}.{found[1]} is older than the toolset "
                             f"{built[0]}.{built[1]} that built the app")


def require_busybox(archive_name: str, read) -> None:
    """The exact busybox-w32, never without its license and the way to its source."""
    if sha256_bytes(read("busybox/busybox64u.exe")) != BUSYBOX_SHA256:
        raise ValueError(f"{archive_name}: busybox64u.exe missing, or not {BUSYBOX_VERSION}")
    for name, text in (("LICENSE.txt", b"GNU GENERAL PUBLIC LICENSE"),
                       ("SOURCE.txt", f"busybox-w32-{BUSYBOX_VERSION}.tgz".encode())):
        if text not in read(f"busybox/{name}"):
            raise ValueError(f"{archive_name}: busybox/{name} missing, or not about {BUSYBOX_VERSION}")


def _check_safe_relative(archive_name: str, raw_name: str) -> str:
    normalized = raw_name.replace("\\", "/")
    if normalized.startswith("./"):
        normalized = normalized[2:]
    if (
        normalized.startswith("/")
        or re.match(r"^[A-Za-z]:", normalized)
        or ".." in Path(normalized).parts
    ):
        raise ValueError(f"{archive_name}: unsafe path {raw_name!r}")
    return normalized


def _check_safe_tar_link(archive_name: str, member_name: str, linkname: str) -> None:
    if linkname.startswith("/") or re.match(r"^[A-Za-z]:", linkname):
        raise ValueError(f"{archive_name}: unsafe link {member_name!r} -> {linkname!r}")
    parent = os.path.dirname(member_name)
    resolved = os.path.normpath(os.path.join(parent, linkname))
    if resolved == ".." or resolved.startswith("../") or resolved.startswith("/"):
        raise ValueError(f"{archive_name}: unsafe link {member_name!r} -> {linkname!r}")


def _macho_architectures(data: bytes) -> set[str]:
    if len(data) < 8:
        return set()
    magic = data[:4]
    cpu_names = {MACHO_CPU_TYPE_ARM64: "arm64", MACHO_CPU_TYPE_X86_64: "x64"}
    if magic == b"\xcf\xfa\xed\xfe":
        cpu = int.from_bytes(data[4:8], "little")
        return {cpu_names[cpu]} if cpu in cpu_names else set()
    if magic == b"\xfe\xed\xfa\xcf":
        cpu = int.from_bytes(data[4:8], "big")
        return {cpu_names[cpu]} if cpu in cpu_names else set()
    if magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        stride = 20 if magic == b"\xca\xfe\xba\xbe" else 32
        nfat = int.from_bytes(data[4:8], "big")
        if nfat == 0 or len(data) < 8 + nfat * stride:
            return set()
        found = set()
        for i in range(nfat):
            off = 8 + i * stride
            cpu = int.from_bytes(data[off:off + 4], "big")
            if cpu in cpu_names:
                found.add(cpu_names[cpu])
        return found
    return set()


def inspect_apk(path: Path, version: str, version_code: int, runner=subprocess.run) -> dict:
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        abis = {name.split("/")[1] for name in names if name.startswith("lib/") and name.endswith(".so")}
        if abis != {"arm64-v8a"}:
            raise ValueError(f"APK must hold only arm64-v8a libraries, found {sorted(abis)}")

        def read(name: str) -> bytes:
            return archive.read(name) if name in names else b""

        libapp = read("lib/arm64-v8a/libapp.so")
        tinyasr = read("lib/arm64-v8a/libtinyasr.so")
        native_assets = read("assets/flutter_assets/NativeAssetsManifest.json")
        dex = [archive.read(name) for name in names if re.fullmatch(r"classes[0-9]*\.dex", name)]
    require_v2_aot(path.name, libapp)
    absent = [marker for marker in UPDATER_AOT_MARKERS if marker not in libapp]
    absent += [marker for marker in UPDATER_DEX_MARKERS if not any(marker in code for code in dex)]
    if absent:
        raise ValueError(f"APK lacks the updater or its known traces: {absent}")
    require_tinyasr(path.name, tinyasr, lambda data: _is_elf(data, ELF_MACHINE["linux-arm64"]), native_assets,
                    "android_arm64", "libtinyasr.so")
    badging = runner([aapt2(), "dump", "badging", str(path)], check=True, text=True, capture_output=True).stdout
    package = re.search(r"^package: name='([^']*)' versionCode='([0-9]+)' versionName='([^']*)'", badging, re.M)
    if not package:
        raise ValueError("APK badging has no package line")
    if package.group(1) != APPLICATION_ID:
        raise ValueError(f"APK package is {package.group(1)}, not {APPLICATION_ID}")
    if int(package.group(2)) != version_code or package.group(3) != version:
        raise ValueError(f"APK is {package.group(3)} ({package.group(2)}), planned {version} ({version_code})")
    manifest = runner([aapt2(), "dump", "xmltree", "--file", "AndroidManifest.xml", str(path)],
                      check=True, text=True, capture_output=True).stdout
    undeclared = [name for name in (*UPDATER_PERMISSIONS, *UPDATER_RECEIVERS) if f'"{name}"' not in manifest]
    if undeclared:
        raise ValueError(f"APK manifest lacks the updater's {undeclared}")
    require_media_fgs_xmltree(manifest)
    certificates = runner([str(Path(aapt2()).with_name("apksigner")), "verify", "--print-certs", str(path)],
                          check=True, text=True, capture_output=True).stdout
    signers = re.findall(r"^.*Signer.*certificate DN: (.*)$", certificates, re.M)
    digests = sorted(set(re.findall(r"^.*Signer.*certificate SHA-256 digest: ([0-9a-f]{64})$", certificates, re.M)))
    if not signers or any("CN=Android Debug" in signer for signer in signers):
        raise ValueError(f"APK must be release-signed, never with the debug key: {signers}")
    if len(digests) != 1:
        raise ValueError(f"APK must have exactly one signing certificate, found {digests}")
    if digests[0] != PRODUCTION_SIGNER:
        raise ValueError(f"APK signer {digests[0]} is not the production signer {PRODUCTION_SIGNER}")
    return {"abi": "arm64-v8a", "application_id": APPLICATION_ID, "version_name": version,
            "version_code": version_code, "signer_dn": signers[0], "signer_sha256": digests[0]}


def _xmltree_blocks(manifest: str, tag: str) -> list[str]:
    """Extracts `E: <tag>` subtrees from `aapt2 dump xmltree`, ending at any
    sibling or ancestor element (indent <= element's own indent)."""
    lines = manifest.splitlines()
    blocks: list[str] = []
    start_re = re.compile(rf"^(\s*)E: {re.escape(tag)}\b")
    elem_re = re.compile(r"^(\s*)E: \S+")
    index = 0
    while index < len(lines):
        match = start_re.match(lines[index])
        if not match:
            index += 1
            continue
        indent = len(match.group(1))
        end = index + 1
        while end < len(lines):
            elem = elem_re.match(lines[end])
            if elem and len(elem.group(1)) <= indent:
                break
            end += 1
        blocks.append("\n".join(lines[index:end]))
        index = end
    return blocks


def _direct_attrs(block: str) -> str:
    """Returns only the attribute lines belonging directly to the root element
    of an `aapt2 dump xmltree` block, stopping before the first child `E:`."""
    lines = block.splitlines()
    direct: list[str] = []
    for line in lines[1:]:
        if re.match(r"^\s*E:\s", line):
            break
        direct.append(line)
    return "\n".join(direct)


def require_media_fgs_xmltree(manifest: str) -> None:
    """Checks `aapt2 dump xmltree` output for the mediaPlayback service (#756)."""
    perm_names = set()
    for block in _xmltree_blocks(manifest, "uses-permission"):
        name_match = re.search(r'android:name(?:\([^)]*\))?="([^"]+)"', _direct_attrs(block))
        if name_match:
            perm_names.add(name_match.group(1))
    missing = [name for name in MEDIA_FGS_PERMISSIONS if name not in perm_names]
    if missing:
        raise ValueError(f"APK manifest lacks media playback permissions {missing}")
    matched = [
        block for block in _xmltree_blocks(manifest, "service")
        if re.search(
            rf'android:name(?:\([^)]*\))?="(?:{re.escape(MEDIA_FGS_SERVICE)}|\.MediaPlaybackService)"',
            _direct_attrs(block),
        )
    ]
    if len(matched) != 1:
        raise ValueError(f"APK manifest must declare {MEDIA_FGS_SERVICE} exactly once, found {len(matched)}")
    attrs = _direct_attrs(matched[0])
    if not re.search(
        r'android:exported(?:\([^)]*\))?=(?:\(type 0x12\))?(?:0x0|false|"false")\s*(?:$|\n|\()',
        attrs,
    ):
        raise ValueError(f"{MEDIA_FGS_SERVICE} must set android:exported=false")
    if not re.search(
        r'android:stopWithTask(?:\([^)]*\))?=(?:\(type 0x12\))?(?:0x0|false|"false")\s*(?:$|\n|\()',
        attrs,
    ):
        raise ValueError(f"{MEDIA_FGS_SERVICE} must set android:stopWithTask=false")
    fg_match = re.search(
        r'android:foregroundServiceType(?:\([^)]*\))?=(?:\(type 0x[0-9a-f]+\))?(0x[0-9a-fA-F]+|\d+|"[^"]+")(?:\s|$|\n|\()',
        attrs,
    )
    valid_type = False
    if fg_match:
        raw = fg_match.group(1)
        if raw.startswith('"'):
            valid_type = raw == '"mediaPlayback"'
        else:
            try:
                valid_type = int(raw, 0) == 0x2
            except ValueError:
                valid_type = False
    if not valid_type:
        raise ValueError(f"{MEDIA_FGS_SERVICE} must declare foregroundServiceType=mediaPlayback")


def inspect_linux(path: Path, target: str) -> dict:
    with tarfile.open(path, "r:gz") as archive:
        members = {}
        for member in archive.getmembers():
            name = _check_safe_relative(path.name, member.name)
            if member.issym() or member.islnk():
                _check_safe_tar_link(path.name, name, member.linkname)
                continue
            members[name] = member

        def read(name: str) -> bytes:
            member = members.get(name)
            if member is None or not member.isfile():
                return b""
            return archive.extractfile(member).read()

        executable = read("codewalk")
        if not _is_elf(executable, ELF_MACHINE[target]):
            raise ValueError(f"{path.name}: executable is not a {target} ELF")
        if "lib/libflutter_linux_gtk.so" not in members or not any(
                name.startswith("data/flutter_assets/") for name in members):
            raise ValueError(f"{path.name}: incomplete bundle (engine or Flutter assets missing)")
        require_v2_aot(path.name, read("lib/libapp.so"))
        require_tinyasr(path.name, read("lib/libtinyasr.so"), lambda data: _is_elf(data, ELF_MACHINE[target]),
                        read("data/flutter_assets/NativeAssetsManifest.json"),
                        target.replace("-", "_"), "libtinyasr.so")
        if read("updater/install.sh") != (ROOT / "install.sh").read_bytes():
            raise ValueError(f"{path.name}: bundled updater differs from the release source")
    return {"architecture": target.removeprefix("linux-"), "signature": "none (Linux bundles are not signed)"}


def inspect_windows(path: Path) -> dict:
    with zipfile.ZipFile(path) as archive:
        entries = {}
        for info in archive.infolist():
            name = _check_safe_relative(path.name, info.filename)
            if (info.external_attr >> 16) & 0o170000 == 0o120000:
                raise ValueError(f"{path.name}: unsafe symlink entry {info.filename!r}")
            if not info.is_dir():
                entries[name] = info

        def read(name: str) -> bytes:
            info = entries.get(name)
            return archive.read(info) if info is not None else b""

        if not _is_pe_amd64(read("codewalk.exe")):
            raise ValueError(f"{path.name}: codewalk.exe is not a Windows x64 PE executable")
        if (
            "flutter_windows.dll" not in entries
            or "data/icudtl.dat" not in entries
            or not any(name.startswith("data/flutter_assets/") for name in entries)
        ):
            raise ValueError(f"{path.name}: incomplete Windows bundle (engine, ICU data, or Flutter assets missing)")
        updater = read("updater/codewalk_updater.exe")
        if not _is_pe_amd64(updater):
            raise ValueError(f"{path.name}: updater missing, or not a Windows x64 PE executable")
        # It runs away from the app's folder, so it must bring its runtime.
        if b"VCRUNTIME140" in updater or b"MSVCP140" in updater:
            raise ValueError(f"{path.name}: the updater needs runtime libraries it does not carry")
        require_vc_runtime(path.name, {name: read(name) for name in entries
                                       if "/" not in name and name.lower().endswith((".exe", ".dll"))})
        require_busybox(path.name, read)
        require_v2_aot(path.name, read("data/app.so"))
        require_tinyasr(path.name, read("tinyasr.dll"), _is_pe_amd64,
                        read("data/flutter_assets/NativeAssetsManifest.json"), "windows_x64", "tinyasr.dll")
    return {"architecture": "x64", "signature": "none (Windows bundles are not signed)"}


def inspect_macos(path: Path, version: str) -> dict:
    with tarfile.open(path, "r:gz") as archive:
        members = {}
        for member in archive.getmembers():
            name = _check_safe_relative(path.name, member.name)
            if member.issym() or member.islnk():
                _check_safe_tar_link(path.name, name, member.linkname)
                continue
            members[name] = member

        def read(name: str) -> bytes:
            member = members.get(name)
            if member is None or not member.isfile():
                return b""
            return archive.extractfile(member).read()

        executable = read("codewalk.app/Contents/MacOS/codewalk")
        archs = _macho_architectures(executable)
        if "arm64" not in archs:
            raise ValueError(f"{path.name}: executable is not a macOS arm64 Mach-O")
        aot = (
            read("codewalk.app/Contents/Frameworks/App.framework/Versions/A/App")
            or read("codewalk.app/Contents/Frameworks/App.framework/App")
        )
        require_v2_aot(path.name, aot)
        has_engine = any(
            name.startswith("codewalk.app/Contents/Frameworks/FlutterMacOS.framework/")
            for name in members
        )
        has_assets = any(
            name.startswith("codewalk.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/")
            or name.startswith("codewalk.app/Contents/Frameworks/App.framework/Resources/flutter_assets/")
            for name in members
        )
        if not has_engine or not has_assets:
            raise ValueError(f"{path.name}: incomplete macOS bundle (engine or Flutter assets missing)")
        frameworks = "codewalk.app/Contents/Frameworks"
        require_tinyasr(
            path.name,
            read(f"{frameworks}/tinyasr.framework/Versions/A/tinyasr") or read(f"{frameworks}/tinyasr.framework/tinyasr"),
            lambda data: "arm64" in _macho_architectures(data),
            read(f"{frameworks}/App.framework/Versions/A/Resources/flutter_assets/NativeAssetsManifest.json")
            or read(f"{frameworks}/App.framework/Resources/flutter_assets/NativeAssetsManifest.json"),
            "macos_arm64",
            "tinyasr",
        )
        raw_plist = read("codewalk.app/Contents/Info.plist")
        if not raw_plist:
            raise ValueError(f"{path.name}: missing codewalk.app/Contents/Info.plist")
        try:
            plist = plistlib.loads(raw_plist)
        except Exception as error:
            raise ValueError(f"{path.name}: unreadable Info.plist: {error}") from error
        if plist.get("CFBundleIdentifier") != APPLICATION_ID:
            raise ValueError(
                f"{path.name}: bundle id is {plist.get('CFBundleIdentifier')!r}, not {APPLICATION_ID!r}"
            )
        if plist.get("CFBundleShortVersionString") != version:
            raise ValueError(
                f"{path.name}: CFBundleShortVersionString is {plist.get('CFBundleShortVersionString')!r}, planned {version!r}"
            )
    return {
        "architecture": "arm64",
        "architectures": sorted(archs),
        "bundle_id": APPLICATION_ID,
        "version_name": version,
        "signature": "ad-hoc (not notarized)",
    }


def verify(tag: str, version: str, version_code: int, commit: str, paths: dict, out: Path,
           kind: str = "beta", runner=subprocess.run) -> dict:
    if tag != f"v{version}":
        raise ValueError(f"tag {tag} does not name version {version}")
    if kind == "beta":
        if not BETA_VERSION.fullmatch(version):
            raise ValueError(f"beta kind requires a 2.0.0-beta.N version, not {version}")
        prerelease, make_latest = True, False
    elif kind == "stable":
        if not STABLE_VERSION.fullmatch(version):
            raise ValueError(f"stable kind requires 2.0.0, not {version}")
        prerelease, make_latest = False, True
    else:
        raise ValueError(f"unsupported release kind: {kind}")
    assets = {}
    for key, name in ASSETS.items():
        if key not in paths:
            raise ValueError(f"missing required asset input: {key}")
        path = paths[key]
        if path.name != name:
            raise ValueError(f"asset {path} must be named {name}")
        if key == "apk":
            details = inspect_apk(path, version, version_code, runner)
        elif key in ELF_MACHINE:
            details = inspect_linux(path, key)
        elif key == "windows-x64":
            details = inspect_windows(path)
        elif key == "macos-arm64":
            details = inspect_macos(path, version)
        else:
            raise ValueError(f"unexpected asset key: {key}")
        data = path.read_bytes()
        assets[name] = {"sha256": sha256_bytes(data), "size": len(data), **details}
    manifest = {
        "schema": 1, "tag": tag, "version": version, "commit": commit, "entry_point": ENTRY_POINT,
        "entry_point_sha256": sha256_bytes((ROOT / ENTRY_POINT).read_bytes()),
        "prerelease": prerelease, "make_latest": make_latest, "assets": assets,
    }
    out.mkdir(parents=True, exist_ok=True)
    (out / "release-manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    sums = io.StringIO()
    for name in sorted(assets):
        sums.write(f"{assets[name]['sha256']}  {name}\n")
    (out / "SHA256SUMS").write_text(sums.getvalue(), encoding="utf-8")
    return manifest


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", required=True, choices=("beta", "stable"))
    for flag in ("--tag", "--version", "--commit", "--apk", "--linux-x64", "--linux-arm64",
                 "--windows-x64", "--macos-arm64", "--out"):
        parser.add_argument(flag, required=True)
    parser.add_argument("--apk-version-code", required=True, type=int)
    args = parser.parse_args(argv[1:])
    paths = {
        "apk": Path(args.apk),
        "linux-x64": Path(args.linux_x64),
        "linux-arm64": Path(args.linux_arm64),
        "windows-x64": Path(args.windows_x64),
        "macos-arm64": Path(args.macos_arm64),
    }
    try:
        manifest = verify(args.tag, args.version, args.apk_version_code, args.commit, paths, Path(args.out),
                          kind=args.kind)
    except (ValueError, OSError, KeyError, zipfile.BadZipFile, tarfile.TarError,
            subprocess.CalledProcessError) as error:
        print(f"Refusing to release: {error}", file=sys.stderr)
        return 1
    print(json.dumps({name: asset["sha256"] for name, asset in manifest["assets"].items()}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
