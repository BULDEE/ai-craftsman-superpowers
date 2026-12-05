#!/usr/bin/env bash
# =============================================================================
# PHP and TypeScript metrics keep their exact output across the shared walk (#156).
#
# structural_metrics.py carried its own brace walk next to the one Go and Rust
# share in hooks/lib/brace_scanner.py. Moving the php-like and c-like dialects
# onto that walk must not move a single finding: the .expected files were
# written by the pre-migration structural_metrics.py and committed before any
# production line changed, so a diff here is a change of behaviour, message
# text included.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== Structural parity: php-like and c-like on the shared walk (#156) ==="

FIXTURES="$ROOT_DIR/tests/fixtures/structural-parity"
PSM="$ROOT_DIR/hooks/lib/structural_metrics.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-parity.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PAIRS=(
    "methods.php:php-like"
    "long.php:php-like"
    "hash-comment-class.php:php-like"
    "functions.ts:c-like"
    "big-class.ts:c-like"
    "arrow.ts:c-like"
    "arrow.ts:php-like"
)

for pair in "${PAIRS[@]}"; do
    fixture="${pair%%:*}"; dialect="${pair##*:}"
    actual="$WORK/$fixture.$dialect.actual"
    python3 "$PSM" "$FIXTURES/$fixture" "$dialect" > "$actual" 2>"$WORK/stderr"
    exit_code=$?
    if [[ "$exit_code" == "0" ]] && cmp -s "$actual" "$FIXTURES/$fixture.$dialect.expected"; then
        log_pass "$fixture as $dialect: byte-identical to the pre-migration output"
    else
        log_fail "$fixture as $dialect: byte-identical to the pre-migration output" \
            "exit=$exit_code $(cat "$WORK/stderr")
$(diff "$FIXTURES/$fixture.$dialect.expected" "$actual")"
    fi
done

# A `#` comment is not blanked in PHP, so `function(` in it reaches the class
# header. The class still wins: GOD001 for it, never LOC001.
HASH_OUT="$(python3 "$PSM" "$FIXTURES/hash-comment-class.php" php-like)"
assert_contains "a # comment holding function( above a class: the class is measured (GOD001)" \
    "$HASH_OUT" "GOD001|line 7: class spans"
assert_not_contains "a # comment holding function( above a class: no LOC001 for the class" \
    "$HASH_OUT" "LOC001|line 7:"

# --- The guard: one walk ------------------------------------------------------
#
# Behavioural, as for Go and Rust in test-brace-scanner.sh: analyze() must reach
# brace_scanner.walk_braces with the dialect's own profile, and that walk must
# be the one that finds the 4-parameter function.
printf '<?php\nfinal class P {\n    public function f(int $a, int $b, int $c, int $d): void {}\n}\n' > "$WORK/four.php"
printf 'export function f(a: number, b: number, c: number, d: number): number {\n    return a;\n}\n' > "$WORK/four.ts"
for case in "php-like:four.php" "c-like:four.ts"; do
    dialect="${case%%:*}"; sample="${case##*:}"
    SPY="$(python3 - "$ROOT_DIR/hooks/lib" "$WORK/$sample" "$dialect" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import structural_metrics
calls = []
real = getattr(structural_metrics, "walk_braces", None)
def spy(source, profile):
    calls.append(profile is structural_metrics.PROFILES[sys.argv[3]])
    return real(source, profile)
structural_metrics.walk_braces = spy
findings = structural_metrics.analyze(sys.argv[2], sys.argv[3])
print("walk_called_with_profile=%s findings=%d" % (all(calls) and bool(calls), len(findings)))
PY
)"
    assert_contains "$dialect reaches the shared walk with PROFILES[\"$dialect\"] (spy on walk_braces)" \
        "$SPY" "walk_called_with_profile=True findings=[1-9]"
done

test_summary
