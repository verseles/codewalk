#!/usr/bin/env python3
"""Verifies the Google Play bundle before anyone may take it (#737).

Google Play updates its own build, so the bundle must hold no updater: neither
its permissions, receivers and native code nor its Dart half. It must also be
the production app, signed with the production key, for arm64 only, with the
planned versionName and versionCode and libraries that load with 16 KB pages.
The updater's traces are listed in verify_v2_artifacts.py, which requires every
one of them in the GitHub APK.

Usage:
  verify_play_bundle.py --bundle PATH --version V --version-code C
      --bundletool JAR [--signer SHA256]
--signer is for local proofs with a throwaway key; it defaults to production.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ElementTree
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_v2_artifacts import (APPLICATION_ID, ELF_MACHINE, MEDIA_FGS_PERMISSIONS, MEDIA_FGS_SERVICE,  # noqa: E402
                                 PRODUCTION_SIGNER, UPDATER_AOT_MARKERS, UPDATER_DEX_MARKERS, UPDATER_PERMISSIONS,
                                 UPDATER_RECEIVERS, _is_elf, require_tinyasr, require_v2_aot, sha256_bytes)

LIBRARIES = "base/lib/arm64-v8a/"
PAGE_SIZE = 16 * 1024
MIN_TARGET_SDK = 35
FORBIDDEN_NAMES = (
    *UPDATER_PERMISSIONS, *UPDATER_RECEIVERS,
    "android.intent.action.MY_PACKAGE_REPLACED",
    "android.permission.INSTALL_PACKAGES",
    # From open_filex; Play restricts them and CodeWalk opens only its copies.
    "android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO",
    "android.permission.READ_MEDIA_AUDIO", "android.permission.READ_EXTERNAL_STORAGE",
)
ANDROID = "{http://schemas.android.com/apk/res/android}"
ENGLISH = "-J-Duser.language=en"


def load_segments(library: bytes) -> list[tuple[int, int, int]]:
    """The offset, address and alignment of each LOAD segment of a 64-bit
    little-endian ELF."""
    if library[:6] != b"\x7fELF\x02\x01" or len(library) < 64:
        raise ValueError("not a 64-bit little-endian ELF")
    offset = int.from_bytes(library[32:40], "little")
    size, count = int.from_bytes(library[54:56], "little"), int.from_bytes(library[56:58], "little")
    headers = [library[offset + i * size:offset + (i + 1) * size] for i in range(count)]
    if size < 56 or any(len(header) < size for header in headers):
        raise ValueError("truncated ELF program headers")
    return [tuple(int.from_bytes(header[at:at + 8], "little") for at in (8, 16, 48)) for header in headers
            if int.from_bytes(header[:4], "little") == 1]


def require_16kb_pages(name: str, library: bytes) -> None:
    try:
        segments = load_segments(library)
    except ValueError as error:
        raise ValueError(f"{name}: {error}") from error
    if not _is_elf(library, ELF_MACHINE["linux-arm64"]):
        raise ValueError(f"{name}: not an AArch64 library")
    if not segments or any(align < PAGE_SIZE or align & (align - 1) or (offset - address) % PAGE_SIZE
                           for offset, address, align in segments):
        raise ValueError(f"{name}: cannot load with 16 KB pages, segments (offset, address, alignment): "
                         f"{[tuple(map(hex, segment)) for segment in segments]}")


def inspect_manifest(text: str, version: str, version_code: int) -> list[str]:
    """Checks the decoded manifest and returns the permissions left in it."""
    root = ElementTree.fromstring(text)
    found = (root.get("package"), root.get(f"{ANDROID}versionName"), root.get(f"{ANDROID}versionCode"))
    if found != (APPLICATION_ID, version, str(version_code)):
        raise ValueError(f"bundle is {found}, planned {(APPLICATION_ID, version, str(version_code))}")
    application, sdk = root.find("application"), root.find("uses-sdk")
    if application is None or sdk is None:
        raise ValueError("bundle manifest has no application or uses-sdk")
    if application.get(f"{ANDROID}debuggable", "false") != "false":
        raise ValueError("bundle is debuggable")
    target = sdk.get(f"{ANDROID}targetSdkVersion", "")
    if not target.isdigit() or int(target) < MIN_TARGET_SDK:
        raise ValueError(f"bundle targets SDK {target or 'unknown'}, below {MIN_TARGET_SDK}")
    names = {element.get(f"{ANDROID}name") for element in root.iter()}
    left = [name for name in FORBIDDEN_NAMES if name in names]
    if left:
        raise ValueError(f"bundle manifest still declares {left}")
    permissions = sorted(element.get(f"{ANDROID}name", "") for element in root
                         if element.tag.startswith("uses-permission"))
    missing = [name for name in MEDIA_FGS_PERMISSIONS if name not in permissions]
    if missing:
        raise ValueError(f"bundle manifest lacks media playback permissions {missing}")
    services = [
        element for element in application.findall("service")
        if element.get(f"{ANDROID}name") in (MEDIA_FGS_SERVICE, ".MediaPlaybackService")
    ]
    if len(services) != 1:
        raise ValueError(f"bundle manifest must declare {MEDIA_FGS_SERVICE} exactly once, found {len(services)}")
    service = services[0]
    if service.get(f"{ANDROID}exported") != "false":
        raise ValueError(f"{MEDIA_FGS_SERVICE} must set android:exported=false")
    if service.get(f"{ANDROID}stopWithTask") != "false":
        raise ValueError(f"{MEDIA_FGS_SERVICE} must set android:stopWithTask=false")
    fg_type = service.get(f"{ANDROID}foregroundServiceType", "")
    if fg_type == "mediaPlayback":
        is_media = True
    elif fg_type.startswith("0x"):
        try:
            is_media = int(fg_type, 16) == 0x2
        except ValueError:
            is_media = False
    else:
        is_media = False
    if not is_media:
        raise ValueError(f"{MEDIA_FGS_SERVICE} must declare foregroundServiceType=mediaPlayback")
    return permissions


def inspect_signature(bundle: Path, signer: str, runner) -> None:
    # jarsigner succeeds on an unsigned file, and on one with entries nobody
    # signed, so its words count as much as its exit code.
    verified = runner(["jarsigner", ENGLISH, "-verify", str(bundle)], check=True, text=True, capture_output=True)
    output = verified.stdout + verified.stderr
    if not re.search(r"^jar verified\.$", output, re.M) or "unsigned entries" in output:
        raise ValueError(f"bundle is not wholly signed: {output.strip()[:300]}")
    certificates = runner(["keytool", ENGLISH, "-printcert", "-jarfile", str(bundle)],
                          check=True, text=True, capture_output=True).stdout
    digests = {digest.replace(":", "").lower()
               for digest in re.findall(r"^\s*SHA256: ([0-9A-F:]{95})$", certificates, re.M)}
    if digests != {signer}:
        raise ValueError(f"bundle signer {sorted(digests)} is not the expected {signer}")


def verify(bundle: Path, version: str, version_code: int, bundletool: Path,
           signer: str = PRODUCTION_SIGNER, runner=subprocess.run) -> dict:
    with zipfile.ZipFile(bundle) as archive:
        names = [name for name in archive.namelist() if not name.endswith("/")]
        if len(names) != len(set(names)):
            raise ValueError("bundle repeats an entry")
        modules = {name.split("/")[0] for name in names if "/" in name} - {"META-INF", "BUNDLE-METADATA"}
        if modules != {"base"}:
            raise ValueError(f"bundle must hold only the base module, found {sorted(modules)}")
        abis = {name.split("/")[2] for name in names if name.startswith("base/lib/")}
        if abis != {"arm64-v8a"}:
            raise ValueError(f"bundle must hold only arm64-v8a libraries, found {sorted(abis)}")
        libraries = {name.removeprefix(LIBRARIES): archive.read(name) for name in names if name.startswith(LIBRARIES)}
        dex = {name: archive.read(name) for name in names if name.endswith(".dex")}
        assets = "base/assets/flutter_assets/NativeAssetsManifest.json"
        native_assets = archive.read(assets) if assets in names else b""
    if not dex:
        raise ValueError("bundle has no dex")
    libapp = libraries.get("libapp.so", b"")
    require_v2_aot(bundle.name, libapp)
    require_tinyasr(bundle.name, libraries.get("libtinyasr.so", b""),
                    lambda data: _is_elf(data, ELF_MACHINE["linux-arm64"]), native_assets,
                    "android_arm64", "libtinyasr.so")
    left = [(name, marker) for name, code in dex.items() for marker in UPDATER_DEX_MARKERS if marker in code]
    left += [("libapp.so", marker) for marker in UPDATER_AOT_MARKERS if marker in libapp]
    if left:
        raise ValueError(f"bundle still holds the updater: {left}")
    for name, library in libraries.items():
        require_16kb_pages(name, library)
    manifest = runner(["java", "-jar", str(bundletool), "dump", "manifest", "--bundle", str(bundle)],
                      check=True, text=True, capture_output=True).stdout
    permissions = inspect_manifest(manifest, version, version_code)
    inspect_signature(bundle, signer, runner)
    data = bundle.read_bytes()
    return {"version_name": version, "version_code": version_code, "signer_sha256": signer,
            "sha256": sha256_bytes(data), "size": len(data), "libraries": sorted(libraries),
            "permissions": permissions}


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("--bundle", "--bundletool"):
        parser.add_argument(flag, required=True, type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--version-code", required=True, type=int)
    parser.add_argument("--signer", default=PRODUCTION_SIGNER)
    args = parser.parse_args(argv[1:])
    try:
        result = verify(args.bundle, args.version, args.version_code, args.bundletool, args.signer)
    except subprocess.CalledProcessError as error:
        print(f"Refusing the Play bundle: {error}\n{error.stdout}{error.stderr}", file=sys.stderr)
        return 1
    except (ValueError, OSError, zipfile.BadZipFile, ElementTree.ParseError) as error:
        print(f"Refusing the Play bundle: {error}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
