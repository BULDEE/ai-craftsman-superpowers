#!/usr/bin/env python3
"""Deduplicate a NUL-delimited path stream without splitting hostile names.

Usage: path_list.py <cwd> < input > output

Paths are bytes on disk. os.fsdecode/fsencode preserve them with surrogateescape;
only the normalised comparison key is decoded, never executed or line-serialised.
"""

import os
import sys


def normalise(path: str, cwd: str) -> str:
    prefix = cwd.rstrip(os.sep) + os.sep
    if path.startswith(prefix):
        path = path[len(prefix):]
    while path.startswith("./"):
        path = path[2:]
    while "//" in path:
        path = path.replace("//", "/")
    return path.rstrip("/")


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <cwd>", file=sys.stderr)
        return 2
    cwd = os.fsdecode(sys.argv[1])
    records = [os.fsdecode(item) for item in sys.stdin.buffer.read().split(b"\0") if item]
    records.sort(key=lambda path: (normalise(path, cwd), path))
    seen = set()
    for path in records:
        key = normalise(path, cwd)
        if key in seen:
            continue
        seen.add(key)
        sys.stdout.buffer.write(os.fsencode(path) + b"\0")
    return 0


if __name__ == "__main__":
    sys.exit(main())
