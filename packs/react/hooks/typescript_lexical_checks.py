#!/usr/bin/env python3
"""Print original TS lines containing a real explicit-any expression."""

import re
import sys
from pathlib import Path

CORE_LIB = Path(__file__).resolve().parents[3] / "hooks" / "lib"
sys.path.insert(0, str(CORE_LIB))
from structural_metrics import clean  # noqa: E402

# `any` in a type position: after an annotation colon, a generic or cast
# bracket, a union or intersection bar, a generic or tuple comma, `as`,
# `extends`, `keyof`, or as the right side of a `type` alias. The first
# version knew `: any`, `<any>` and `as any` only, so `type Loose = any`,
# `Map<string, any>` and `string | any` passed (CR-377). Never when the word
# is a call or an object key (`any(`, `any:`).
ANY_TYPE = re.compile(
    r"(?:[:<|&]|\bas\b|\bextends\b|\bkeyof\b"
    r"|\btype\s+[\w$]+(?:\s*<[^=]*>)?\s*=)"
    r"\s*any(?![\w$])(?!\s*[(:])"
    # After a comma only inside a generic or a tuple type, so an import list
    # or a call argument named `any` is left alone.
    r"|,\s*any(?=\s*[>\]|&,])"
)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <file>", file=sys.stderr)
        return 2
    try:
        raw = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        print(str(error), file=sys.stderr)
        return 2
    masked_lines = clean(raw).splitlines()
    raw_lines = raw.splitlines()
    for masked, original in zip(masked_lines, raw_lines):
        if ANY_TYPE.search(masked):
            # The orchestrator needs the original line to see craftsman-ignore.
            print(original)
    return 0


if __name__ == "__main__":
    sys.exit(main())
