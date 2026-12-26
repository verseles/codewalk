#!/usr/bin/env python3
"""Refuses to deploy a CodeWalk 2 Web bundle that would break the live site.

Checks the output of `make v2-web` before the Pages upload:
- the files the page starts from are present and non-empty, and so is every
  asset AssetManifest.bin.json lists (resolution variants included, the
  manifest itself well formed) and every font FontManifest.json lists
  (a bundle once came out without its assets, so every icon rendered as an
  empty box);
- version.json carries the pubspec version, so the deploy is the code it claims;
- flutter_service_worker.js retires the worker a returning v1 visitor still
  has: it unregisters itself and serves nothing (no fetch handler), so the
  browser stops answering from the v1 cache and loads v2 from the network;
- the base href is the site root and there is no top-level 404.html, so Pages
  answers deep links such as /settings with index.html.

Usage: check_web_bundle.py <bundle-dir> <pubspec.yaml>
"""
import base64
import json
from pathlib import Path
import re
import struct
import sys

REQUIRED = ("index.html", "flutter_bootstrap.js", "flutter.js", "main.dart.js", "version.json",
            "flutter_service_worker.js", "manifest.json", "favicon.png",
            "assets/FontManifest.json", "assets/AssetManifest.bin", "assets/AssetManifest.bin.json",
            # The conversation's fonts, loaded after the first frame (#714): without
            # them the app would quietly keep the system's.
            "assets/assets/fonts/roboto_flex/RobotoFlex.ttf",
            "assets/assets/fonts/monaspace_neon/MonaspaceNeonNF-Regular.otf")
PUBSPEC_VERSION = re.compile(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\+([0-9]+)\s*$", re.M)


def _standard_message(data: bytes):
    """Decodes Flutter's StandardMessageCodec, the format of AssetManifest.bin."""
    position = 0

    def size() -> int:
        nonlocal position
        first = data[position]
        position += 1
        if first < 254:
            return first
        width = 2 if first == 254 else 4
        value = int.from_bytes(data[position:position + width], "little")
        position += width
        return value

    def value():
        nonlocal position
        kind = data[position]
        position += 1
        if kind in (0, 1, 2):
            return (None, True, False)[kind]
        if kind in (3, 4):
            width = 4 if kind == 3 else 8
            position += width
            return int.from_bytes(data[position - width:position], "little", signed=True)
        if kind == 6:
            position += -position % 8 + 8
            return struct.unpack("<d", data[position - 8:position])[0]
        if kind == 7:
            length = size()
            position += length
            return data[position - length:position].decode("utf-8")
        if kind == 12:
            return [value() for _ in range(size())]
        if kind == 13:
            return {value(): value() for _ in range(size())}
        raise ValueError(f"unsupported StandardMessageCodec type {kind}")

    decoded = value()
    if position != len(data):
        raise ValueError("trailing bytes after the manifest")
    return decoded


def _listed_assets(bundle: Path) -> list[str]:
    """Every asset path AssetManifest.bin.json lists, resolution variants included."""
    encoded = json.loads((bundle / "assets/AssetManifest.bin.json").read_text(encoding="utf-8"))
    manifest = _standard_message(base64.b64decode(encoded, validate=True))
    if not isinstance(manifest, dict):
        raise ValueError("the manifest is not a map")
    if not manifest:
        raise ValueError("the manifest lists no asset")
    paths = []
    # A key names the asset; the files are its variants, so a key whose only
    # file is a resolution variant (2.0x/) is valid.
    for key, variants in manifest.items():
        if not isinstance(key, str) or not isinstance(variants, list) or not variants:
            raise ValueError(f"unexpected entry for {key!r}")
        for variant in variants:
            if (not isinstance(variant, dict) or not isinstance(variant.get("asset"), str)
                    or set(variant) - {"asset", "dpr"}
                    or ("dpr" in variant and not isinstance(variant["dpr"], float))):
                raise ValueError(f"unexpected variant of {key!r}: {variant!r}")
            paths.append(variant["asset"])
    return list(dict.fromkeys(paths))


def problems(bundle: Path, pubspec: str) -> list[str]:
    found = [f"missing or empty: {name}" for name in REQUIRED
             if not (bundle / name).is_file() or (bundle / name).stat().st_size == 0]
    if found:
        return found
    try:
        listed = _listed_assets(bundle)
    except (ValueError, IndexError, TypeError, UnicodeDecodeError, RecursionError, struct.error) as error:
        return [f"unreadable assets/AssetManifest.bin.json: {error}"]
    for asset in listed:
        path = bundle / "assets" / asset
        if not path.is_file() or path.stat().st_size == 0:
            found.append(f"missing or empty asset: assets/{asset}")
    fonts = json.loads((bundle / "assets/FontManifest.json").read_text(encoding="utf-8"))
    for family in fonts:
        for font in family.get("fonts", []):
            path = bundle / "assets" / font["asset"]
            if not path.is_file() or path.stat().st_size == 0:
                found.append(f"missing or empty font: assets/{font['asset']}")
    match = PUBSPEC_VERSION.search(pubspec)
    if not match:
        return ["pubspec.yaml has no `version: X.Y.Z+BUILD` line"]
    version = json.loads((bundle / "version.json").read_text(encoding="utf-8"))
    if (version.get("version"), version.get("build_number")) != match.groups():
        found.append(f"version.json is {version.get('version')}+{version.get('build_number')}, "
                     f"pubspec is {match.group(1)}+{match.group(2)}")
    worker = (bundle / "flutter_service_worker.js").read_text(encoding="utf-8")
    if "registration.unregister()" not in worker:
        found.append("flutter_service_worker.js does not unregister itself")
    if re.search(r"""addEventListener\(\s*['"]fetch['"]""", worker):
        found.append("flutter_service_worker.js answers fetches, so it would keep serving a cache")
    if '<base href="/">' not in (bundle / "index.html").read_text(encoding="utf-8"):
        found.append('index.html has no <base href="/">')
    if (bundle / "404.html").exists():
        found.append("404.html would stop Pages from answering deep links with index.html")
    return found


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    found = problems(Path(argv[1]), Path(argv[2]).read_text(encoding="utf-8"))
    for problem in found:
        print(f"check_web_bundle: {problem}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
