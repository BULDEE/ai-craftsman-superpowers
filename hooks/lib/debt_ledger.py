#!/usr/bin/env python3
"""Debt ledger: every `(debt: why[, until: trigger])` marker in a tree.

Usage:
  debt_ledger.py <root> [path...]

Prints one JSON object: the marker count, the markers with no trigger, the
markers whose trigger is a date already past, and each marker. A trigger is
free text ("#412 merged", "PHP 8.4 upgrade"); only an ISO date can be judged
past by a machine, and the others are listed for a human to read.

The ledger informs and never decides: the rule already ruled when the marker
went in. It reads the files git tracks under the root, or every file when the
root is not a repository.
"""

import datetime
import json
import os
import re
import subprocess
import sys

MARKER = re.compile(r"craftsman-ignore:\s*([A-Z0-9_, ]+?)\s*\(debt:\s*([^)]*)\)")
TRIGGER = re.compile(r",\s*until:\s*")
ISO_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")
SKIPPED_DIRS = {".git", "node_modules", "vendor", "__pycache__"}
MAX_FILE_BYTES = 1_000_000


def _tracked_files(root: str, paths: list) -> list:
    try:
        listed = subprocess.run(
            ["git", "-C", root, "ls-files", "-z", "--", *paths],
            capture_output=True, check=True, timeout=30,
        ).stdout.decode(errors="ignore")
    except (OSError, subprocess.SubprocessError):
        return _walked_files(root, paths)
    return [
        os.path.join(root, name)
        for name in listed.split("\0")
        if name and not os.path.islink(os.path.join(root, name))
    ]


def _walked_files(root: str, paths: list) -> list:
    starts = [os.path.join(root, path) for path in paths] or [root]
    return [
        found
        for start in starts
        if not os.path.islink(start)
        for found in _walked_from(start)
    ]


def _walked_from(start: str) -> list:
    found = []
    for directory, subdirs, names in os.walk(start, followlinks=False):
        subdirs[:] = [
            name
            for name in subdirs
            if name not in SKIPPED_DIRS
            and not os.path.islink(os.path.join(directory, name))
        ]
        found.extend(
            os.path.join(directory, name)
            for name in names
            if not os.path.islink(os.path.join(directory, name))
        )
    return found


def _split_trigger(text: str) -> tuple:
    parts = TRIGGER.split(text.strip(), maxsplit=1)
    reason = parts[0].strip()
    trigger = parts[1].strip() if len(parts) > 1 else ""
    return reason, trigger


def _is_past(trigger: str, today: datetime.date) -> bool:
    if not ISO_DATE.fullmatch(trigger):
        return False
    try:
        return datetime.date.fromisoformat(trigger) < today
    except ValueError:
        return False


def _readable_lines(path: str) -> list:
    """The file's lines, none when it is too large or cannot be read."""
    try:
        if os.path.getsize(path) > MAX_FILE_BYTES:
            return []
        with open(path, encoding="utf-8", errors="ignore") as handle:
            return handle.readlines()
    except OSError:
        return []


def _marker_row(file: str, number: int, match: re.Match, today: datetime.date) -> dict:
    reason, trigger = _split_trigger(match.group(2))
    return {
        "file": file,
        "line": number,
        "rules": [rule for rule in re.split(r"[ ,]+", match.group(1)) if rule],
        "reason": reason,
        "until": trigger,
        "overdue": _is_past(trigger, today),
    }


def _markers_in(path: str, root: str, today: datetime.date) -> list:
    # A tracked symlink names the link, but open/getsize follow its target.
    # Ignore links consistently at collection and at the final read boundary.
    if os.path.islink(path):
        return []
    lines = _readable_lines(path)
    found = []
    for number, line in enumerate(lines, start=1):
        for match in MARKER.finditer(line):
            found.append(_marker_row(os.path.relpath(path, root), number, match, today))
    return found


def ledger(root: str, paths: list, today: datetime.date) -> dict:
    markers = []
    for path in sorted(_tracked_files(root, paths)):
        markers.extend(_markers_in(path, root, today))
    return {
        "debt": len(markers),
        "no_trigger": sum(1 for marker in markers if not marker["until"]),
        "overdue": sum(1 for marker in markers if marker["overdue"]),
        "markers": markers,
    }


def main() -> None:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    root = os.path.abspath(sys.argv[1])
    print(json.dumps(ledger(root, sys.argv[2:], datetime.date.today())))


if __name__ == "__main__":
    main()
