#!/usr/bin/env python3
"""Opens the tinyasr library of a packaged build on its own system (#640).

The release bundle's own copy must load there, with whatever the packaging
did to it, and report the version the app was written for.

Usage:
  smoke_tinyasr.py LIBRARY
"""
import ctypes
from pathlib import Path
import sys

VERSION = 9


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    library = Path(argv[1]).resolve()
    try:
        version = ctypes.CDLL(str(library)).tinyasr_version()
    except (OSError, AttributeError) as error:
        print(f"{library} does not load: {error}", file=sys.stderr)
        return 1
    if version != VERSION:
        print(f"{library} is version {version}, not {VERSION}", file=sys.stderr)
        return 1
    print(f"{library.name}: version {version}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
