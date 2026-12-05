#!/usr/bin/env bash
# =============================================================================
# A profile words NEST001 and LOC001 in its own terms (#156).
#
# PHP and TypeScript have told their users "control-flow nested ... use guard
# clauses" and "extract methods" for many releases, Go and Rust "control flow
# nested ... return early" and "extract a function". Both run on one walk now,
# so the wording is a profile option, with defaults that keep the Go and Rust
# text. The `line N: ` prefix stays outside the template: drop_ignored reads it.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== Brace scanner message templates (#156) ==="

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-messages.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# A language nobody ships, as in test-brace-scanner.sh: `proc name(a) {`,
# control heads `when`, a three-line limit so LOC001 fires on a small sample.
cat > "$WORK/sample.third" <<'SRC'
proc charge(ctx) {
    when a {
        when b {
            when c {
                emit()
            }
        }
    }
}
SRC

cat > "$WORK/walk.py" <<'PY'
import re, sys
sys.path.insert(0, sys.argv[1])
from brace_scanner import Profile, walk_braces
templates = {}
if sys.argv[3] == "templated":
    templates = {"nest_message": "nested {depth} deep, split this {word}",
                 "loc_message": "{name}() spans {span} of {limit} lines, shorten this {word}"}
profile = Profile(function_re=re.compile(r"\bproc\b\s*(\w+)?\s*\("),
                  control_re=re.compile(r"\bwhen\b"), parameter_list=lambda header: [],
                  function_word="proc", loc_max=3, **templates)
for rule, message in walk_braces(open(sys.argv[2]).read(), profile).findings:
    print("%s|%s" % (rule, message))
PY

walk() {
    python3 "$WORK/walk.py" "$ROOT_DIR/hooks/lib" "$WORK/sample.third" "$1"
}

TEMPLATED="$(walk templated)"
assert_contains "NEST001 is the prefix and the profile's formatted template" \
    "$TEMPLATED" "^NEST001|line 4: nested 3 deep, split this proc$"
assert_contains "LOC001 is the prefix and the profile's formatted template" \
    "$TEMPLATED" "^LOC001|line 1: charge() spans 8 of 3 lines, shorten this proc$"

DEFAULT="$(walk default)"
assert_contains "without a template NEST001 keeps the shared text" \
    "$DEFAULT" "^NEST001|line 4: control flow nested 3 levels deep: extract a proc or return early$"
assert_contains "without a template LOC001 keeps the shared text" \
    "$DEFAULT" "^LOC001|line 1: charge() body is 8 lines (max 3): extract a proc$"

test_summary
