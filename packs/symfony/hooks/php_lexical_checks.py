#!/usr/bin/env python3
"""Lexical PHP002/PHP004/PHP005 checks over source with comments/strings masked."""

import re
import sys
from pathlib import Path

CORE_LIB = Path(__file__).resolve().parents[3] / "hooks" / "lib"
sys.path.insert(0, str(CORE_LIB))
from structural_metrics import clean  # noqa: E402

CLASS = re.compile(r"(?<![A-Za-z0-9_$:])class\s+([A-Za-z_][A-Za-z0-9_]*)")
DATETIME = re.compile(r"\bnew\s+\\?DateTime\s*\(\s*\)", re.IGNORECASE)
# The keyword that ends a run of source, read backwards from a `class`.
TRAILING_WORD = re.compile(r"(?<![A-Za-z0-9_$\\])[A-Za-z_]+$")
ENTITY = re.compile(r"#\[\s*ORM\\Entity|@ORM\\Entity")
# A catch whose body holds nothing once comments are masked: a body with only
# a comment is as empty as `{}`, and a one-line body that acts is not (#153).
EMPTY_CATCH = re.compile(r"\bcatch\s*\([^)]*\)\s*\{\s*\}")


def _declaration_start(source: str, position: int) -> int:
    return max(source.rfind(delimiter, 0, position) for delimiter in ";{}") + 1


def _attribute_start(source: str, end: int) -> int:
    """Start of the `#[...]` group whose `]` is `source[end - 1]`, or -1."""
    depth = 0
    for index in range(end - 1, 0, -1):
        depth += {"]": 1, "[": -1}.get(source[index], 0)
        if depth == 0:
            return index - 1 if source[index - 1] == "#" else -1
    return -1


def _is_anonymous(source: str, position: int) -> bool:
    """Whether `new` precedes the `class` at `position`, past attributes and
    `readonly`: PHP refuses `final` on an anonymous class (`new final class`)."""
    end = position
    while end > 0:
        while end > 0 and source[end - 1].isspace():
            end -= 1
        if source.endswith("]", 0, end):
            end = _attribute_start(source, end)
            continue
        word = TRAILING_WORD.search(source, max(0, end - 16), end)
        if not word or word.group() not in ("new", "readonly"):
            return False
        if word.group() == "new":
            return True
        end = word.start()
    return False


def php002(raw: str, masked: str) -> list:
    for match in CLASS.finditer(masked):
        if _is_anonymous(masked, match.start()):
            continue
        start = _declaration_start(masked, match.start())
        modifier = masked[start:match.start()]
        if re.search(r"\b(final|abstract)\s+(?:readonly\s+)?$", modifier):
            continue
        # The exemption belongs to this class's attribute/docblock, not the file.
        if ENTITY.search(raw[start:match.start()]):
            continue
        line = masked.count("\n", 0, match.start()) + 1
        # PHP002 is file-level in the baseline contract, even though the
        # decision now inspects every class instead of trusting the first one.
        return [f"line {line}: Class {match.group(1)} should be final"]
    return []


def php004(masked: str) -> list:
    # File-level, like PHP002: a mark taken before 4.22 counted one per file,
    # and per-occurrence counting read its pre-existing debt as new.
    for match in DATETIME.finditer(masked):
        line = masked.count("\n", 0, match.start()) + 1
        return [f"line {line}: new DateTime() found - inject Clock instead"]
    return []


def php005(masked: str) -> list:
    for match in EMPTY_CATCH.finditer(masked):
        line = masked.count("\n", 0, match.start()) + 1
        return [f"line {line}: Empty catch block - handle, log or rethrow the failure"]
    return []


CHECKS = {
    "php002": lambda raw, masked: php002(raw, masked),
    "php004": lambda raw, masked: php004(masked),
    "php005": lambda raw, masked: php005(masked),
}


def main() -> int:
    """`all` runs every check in one process: a python3 start costs ~45 ms per write."""
    names = list(CHECKS) if len(sys.argv) == 3 and sys.argv[1] == "all" else sys.argv[1:2]
    if len(sys.argv) != 3 or not names or any(name not in CHECKS for name in names):
        print(f"usage: {sys.argv[0]} <php002|php004|php005|all> <file>", file=sys.stderr)
        return 2
    try:
        raw = Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        print(str(error), file=sys.stderr)
        return 2
    masked = clean(raw, "php-like")
    for name in names:
        for message in CHECKS[name](raw, masked):
            print(f"{name.upper()}|{message}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
