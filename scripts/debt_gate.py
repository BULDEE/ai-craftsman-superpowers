#!/usr/bin/env python3
"""The plugin's own debt, measured the way it measures a user's.

Usage: debt_gate.py [root]     exit 0 when production holds no debt, 1 otherwise

Production is every tracked shell and Python file outside tests/, benchmarks/,
examples/, docs/ and the packs' knowledge/ (their canonical files are teaching
material, and the benchmark repositories hold seeded defects on purpose).

Two debts, both read with the plugin's own instruments:

- a function past the limit its rule states (SH002 30 lines, PY002 25), as
  `hooks/lib/ratchet.py measure` reports it;
- a `craftsman-ignore` marker that gives no verdict. A marker records a verdict
  only in the grammar the metrics read, `(wrong: ...)`, `(right: ...)` or
  `(debt: ...)` (hooks/lib/metrics-db.sh); any other marker silences the rule
  and teaches nothing, which is what the gate tells every user not to do.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys

LIMITS = {".sh": 30, ".py": 25}
OUTSIDE = ("tests/", "benchmarks/", "examples/", "docs/")
MARKER = re.compile(r"(?:^|\s)(?:#|//)\s*craftsman-ignore:\s*([A-Z][^\n]*)")
VERDICT = re.compile(r"\((?:wrong|right|debt):[^)]*\)")


def production_files(root: str) -> list[str]:
    listed = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True).stdout
    names = [name for name in listed.decode(errors="ignore").split("\0") if name]
    return [name for name in names
            if os.path.splitext(name)[1] in LIMITS
            and not name.startswith(OUTSIDE) and "/knowledge/" not in name]


RATCHET = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hooks", "lib", "ratchet.py")


class Unmeasured(Exception):
    """The ratchet gave no figure: no verdict, never a clean one."""


def longest_function(root: str, name: str) -> int:
    measured = subprocess.run([sys.executable, RATCHET, "measure", os.path.join(root, name)],
                              capture_output=True, text=True)
    try:
        return int(json.loads(measured.stdout)["max_fn_lines"])
    except (ValueError, KeyError, TypeError) as error:
        raise Unmeasured(f"{name}: the ratchet gave no measure") from error


def bare_markers(root: str, name: str) -> list[int]:
    with open(os.path.join(root, name), encoding="utf-8", errors="ignore") as handle:
        lines = handle.read().splitlines()
    return [number for number, line in enumerate(lines, 1)
            if (found := MARKER.search(line)) and not VERDICT.search(found.group(1))]


def main(argv: list[str]) -> int:
    root = os.path.abspath(argv[1] if len(argv) > 1 else ".")
    long_functions, markers = [], []
    for name in production_files(root):
        limit = LIMITS[os.path.splitext(name)[1]]
        try:
            length = longest_function(root, name)
        except Unmeasured as error:
            print(f"debt gate: {error}, no verdict", file=sys.stderr)
            return 2
        if length > limit:
            long_functions.append(f"{name}: longest function {length} lines (limit {limit})")
        markers.extend(f"{name}:{number}: craftsman-ignore without a verdict" for number in bare_markers(root, name))
    for finding in long_functions + markers:
        print(finding)
    print(f"debt: {len(long_functions)} function(s) over their limit, {len(markers)} marker(s) without a verdict")
    return 1 if long_functions or markers else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
