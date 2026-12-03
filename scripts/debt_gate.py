#!/usr/bin/env python3
"""The plugin's own debt, evaluated per language with its own instruments.

Usage: debt_gate.py [root] [--min-coverage PERCENT]

Exit 0 when production holds no debt and, with --min-coverage, enough of it is
judged. Exit 1 on debt or low coverage, 2 when an instrument gave no figure
(no verdict is never a clean one).

Production is every tracked file a loaded pack claims, outside tests/,
benchmarks/, examples/ and docs/ and the packs' knowledge/ (canonical files are
teaching material, and the benchmark repositories hold seeded defects on
purpose).

Which language is which comes from the language registry, never from a list
here: `language_for_path`. What a language tolerates comes from its own
manifest: `debt_function_lines`. A language that states no limit is reported as
NOT JUDGED instead of being held to a borrowed number, and the share of
production files that are judged is the coverage, the one honest answer to
"how much of this code did the gate actually look at".

Two debts are read, both with the plugin's instruments:

- a function past the limit its pack states, as `hooks/lib/ratchet.py measure`
  reports it;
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

LIB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hooks", "lib")
RATCHET = os.path.join(LIB, "ratchet.py")
OUTSIDE = ("tests/", "benchmarks/", "examples/", "docs/")
MARKER = re.compile(r"(?:^|\s)(?:#|//)\s*craftsman-ignore:\s*([A-Z][^\n]*)")
VERDICT = re.compile(r"\((?:wrong|right|debt):[^)]*\)")


def registry():
    """The language registry's reader, imported when first asked for."""
    if LIB not in sys.path:
        sys.path.insert(0, LIB)
    import lang_registry_read
    return lang_registry_read


class Unmeasured(Exception):
    """The ratchet gave no figure: no verdict, never a clean one."""


def production_files(root: str) -> list[str]:
    listed = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True).stdout
    names = [name for name in listed.decode(errors="ignore").split("\0") if name]
    return [name for name in names
            if not name.startswith(OUTSIDE) and "/knowledge/" not in name
            and registry().language_for_path(name)]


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


def judge(root: str, name: str, entry: dict) -> None:
    """Add one file's debt to its language's entry."""
    if entry["limit"]:
        length = longest_function(root, name)
        if length > entry["limit"]:
            entry["long"].append(f"{name}: longest function {length} lines (limit {entry['limit']})")
    entry["markers"].extend(f"{name}:{number}: craftsman-ignore without a verdict"
                            for number in bare_markers(root, name))


def evaluate(root: str) -> dict:
    """Per language: files, its declared limit, long functions, markers without a verdict."""
    stack: dict = {}
    for name in production_files(root):
        language = registry().language_for_path(name)
        entry = stack.setdefault(language, {"limit": registry().debt_function_lines(language),
                                            "files": 0, "long": [], "markers": []})
        entry["files"] += 1
        judge(root, name, entry)
    return stack


def coverage(stack: dict) -> float:
    total = sum(entry["files"] for entry in stack.values())
    judged = sum(entry["files"] for entry in stack.values() if entry["limit"])
    return 100.0 * judged / total if total else 100.0


def report(stack: dict) -> None:
    for language, entry in sorted(stack.items()):
        for finding in entry["long"] + entry["markers"]:
            print(finding)
    print(f"{'language':12} {'files':>5} {'limit':>6} {'long fn':>8} {'bare markers':>13}")
    for language, entry in sorted(stack.items()):
        limit = entry["limit"] or "NOT JUDGED"
        print(f"{language:12} {entry['files']:>5} {limit!s:>6} {len(entry['long']):>8} {len(entry['markers']):>13}")


def main(argv: list[str]) -> int:
    args = [argument for argument in argv[1:] if not argument.startswith("--")]
    minimum = float(argv[argv.index("--min-coverage") + 1]) if "--min-coverage" in argv else 0.0
    root = os.path.abspath(args[0] if args else ".")
    try:
        stack = evaluate(root)
    except Unmeasured as error:
        print(f"debt gate: {error}, no verdict", file=sys.stderr)
        return 2
    report(stack)
    debts = sum(len(entry["long"]) + len(entry["markers"]) for entry in stack.values())
    share = coverage(stack)
    print(f"debt: {sum(len(e['long']) for e in stack.values())} function(s) over their limit, "
          f"{sum(len(e['markers']) for e in stack.values())} marker(s) without a verdict")
    print(f"coverage: {share:.1f} percent of production files are judged")
    if debts:
        return 1
    if share < minimum:
        print(f"coverage {share:.1f} is under the {minimum:.1f} required", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
