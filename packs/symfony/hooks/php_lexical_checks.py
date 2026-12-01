#!/usr/bin/env python3
"""Lexical PHP002/PHP004 checks over source with comments/strings masked."""

import re
import sys
from pathlib import Path

CORE_LIB = Path(__file__).resolve().parents[3] / "hooks" / "lib"
sys.path.insert(0, str(CORE_LIB))
from structural_metrics import clean  # noqa: E402

CLASS = re.compile(r"(?<![A-Za-z0-9_$:])class\s+([A-Za-z_][A-Za-z0-9_]*)")
DATETIME = re.compile(r"\bnew\s+\\?DateTime\s*\(\s*\)", re.IGNORECASE)
ENTITY = re.compile(r"#\[\s*ORM\\Entity|@ORM\\Entity")


def _declaration_start(source: str, position: int) -> int:
    return max(source.rfind(delimiter, 0, position) for delimiter in ";{}") + 1


def php002(raw: str, masked: str) -> list:
    for match in CLASS.finditer(masked):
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
    return [
        f"line {masked.count(chr(10), 0, match.start()) + 1}: "
        "new DateTime() found - inject Clock instead"
        for match in DATETIME.finditer(masked)
    ]


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in {"php002", "php004"}:
        print(f"usage: {sys.argv[0]} <php002|php004> <file>", file=sys.stderr)
        return 2
    try:
        raw = Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        print(str(error), file=sys.stderr)
        return 2
    masked = clean(raw)
    findings = php002(raw, masked) if sys.argv[1] == "php002" else php004(masked)
    for message in findings:
        print(f"{sys.argv[1].upper()}|{message}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
