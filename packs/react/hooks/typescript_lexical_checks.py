#!/usr/bin/env python3
"""TS001 and TS003 on masked source, printing the original lines.

Usage:
  typescript_lexical_checks.py <file>        lines with an explicit any (TS001)
  typescript_lexical_checks.py all <file>    `TS001|<line>` and `TS003|<line>`,
                                             one interpreter start for both
"""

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


# A non-null assertion: an operand (name, call, index) followed by `!` that is
# not the start of `!=` or `!==`. Read on masked source, so a `!` in a comment
# or a string is gone, and `v!.trim()`, the commonest form, is seen: the line
# grep it replaces excluded `!.` and so missed it (#152).
NON_NULL = re.compile(r"[\w$)\]]!(?!=)")

CHECKS = (("TS001", ANY_TYPE), ("TS003", NON_NULL))


def main() -> int:
    args = sys.argv[1:]
    prefixed = len(args) == 2 and args[0] == "all"
    if len(args) != 1 and not prefixed:
        print(f"usage: {sys.argv[0]} [all] <file>", file=sys.stderr)
        return 2
    try:
        raw = Path(args[-1]).read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        print(str(error), file=sys.stderr)
        return 2
    checks = CHECKS if prefixed else CHECKS[:1]
    masked_lines = clean(raw, "c-like").splitlines()
    raw_lines = raw.splitlines()
    for masked, original in zip(masked_lines, raw_lines):
        for rule, pattern in checks:
            if pattern.search(masked):
                # The orchestrator needs the original line to see craftsman-ignore.
                print(f"{rule}|{original}" if prefixed else original)
    return 0


if __name__ == "__main__":
    sys.exit(main())
