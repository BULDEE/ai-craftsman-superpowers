#!/usr/bin/env bash
# =============================================================================
# scripts/debt_gate.py, the instrument of the plugin's own debt, shown able to
# fail before it is trusted: a long function and a marker with no verdict in a
# throwaway repository must both be reported, and the same files paid off must
# pass. Tests, benchmarks and the packs' knowledge are outside its scope.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-debt.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/src" "$WORK/tests"
( cd "$WORK" && git init -q )

gate() { python3 "$ROOT_DIR/scripts/debt_gate.py" "$WORK" > "$WORK/out" 2>&1; echo $?; }
track() { ( cd "$WORK" && git add -A >/dev/null 2>&1 ); }

{ echo 'long() {'; for n in $(seq 1 35); do echo "    echo $n"; done; echo '}'; } > "$WORK/src/long.sh"
printf '# craftsman-ignore: SH001\necho ok\n' > "$WORK/src/bare.sh"
{ echo 'long() {'; for n in $(seq 1 35); do echo "    echo $n"; done; echo '}'; } > "$WORK/tests/long-test.sh"
track
rc=$(gate)
if [[ "$rc" == 1 ]] && grep -q "src/long.sh: longest function" "$WORK/out" && grep -q "src/bare.sh:1: craftsman-ignore without a verdict" "$WORK/out"; then
    log_pass "a long function and a marker without a verdict are both reported"
else
    log_fail "debt not reported" "rc=$rc $(cat "$WORK/out")"
fi
grep -q "tests/long-test.sh" "$WORK/out" \
    && log_fail "tests are out of scope" "tests/long-test.sh was reported" \
    || log_pass "a long test function is outside the production debt"

printf 'short() {\n    echo ok\n}\n' > "$WORK/src/long.sh"
printf '# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller set -u)\necho ok\n' > "$WORK/src/bare.sh"
track
rc=$(gate)
if [[ "$rc" == 0 ]] && grep -q "debt: 0 function(s) over their limit, 0 marker(s) without a verdict" "$WORK/out"; then
    log_pass "paid-off code passes, and a marker with a verdict is not debt"
else
    log_fail "clean code refused" "rc=$rc $(cat "$WORK/out")"
fi


# A language whose pack states no limit is reported NOT JUDGED and counted out of
# the coverage, never held to a number borrowed from another language. The
# throwaway repository holds one shell file (judged, two of them) and one TypeScript file
# (no limit declared).
printf 'export const answer = 42;\n' > "$WORK/src/answer.ts"
track
rc=$(gate)
if grep -qE "^typescript +1 +NOT JUDGED" "$WORK/out" && grep -q "coverage: 66.7 percent" "$WORK/out"; then
    log_pass "a language with no declared limit is NOT JUDGED and lowers the coverage"
else
    log_fail "unjudged language" "rc=$rc $(cat "$WORK/out")"
fi
python3 "$ROOT_DIR/scripts/debt_gate.py" "$WORK" --min-coverage 90 > "$WORK/out" 2>&1
[[ $? -eq 1 ]] && grep -q "under the 90.0 required" "$WORK/out" \
    && log_pass "--min-coverage refuses a stack that judges too little" \
    || log_fail "min coverage" "$(cat "$WORK/out")"

test_summary
