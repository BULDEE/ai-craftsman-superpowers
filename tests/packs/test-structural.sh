#!/usr/bin/env bash
# Tests for the structural rules NEST001/LOC001/GOD001/PARAM001/CTRL001
# (brace-aware metrics + controller leak + warn-first severity routing).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== Structural Rules Tests ==="

# Mock orchestrator helpers, then source the validators + structural bridge.
VIOLATIONS=""
add_violation() { VIOLATIONS="${VIOLATIONS}$1:$2\n"; }
add_warning() { VIOLATIONS="${VIOLATIONS}WARN:$1:$2\n"; }
line_has_ignore() { return 1; }
metrics_record_violation() { true; }
FILE_PATTERN="test"

source "$ROOT_DIR/hooks/lib/structural.sh"
source "$ROOT_DIR/packs/symfony/hooks/php-validator.sh"
source "$ROOT_DIR/packs/react/hooks/typescript-validator.sh"
source "$ROOT_DIR/hooks/lib/rules-engine.sh"

if ! command -v python3 >/dev/null 2>&1; then
    log_pass "python3 absent - structural checks fail-open (skipping detection asserts)"
else
    TMPD=$(mktemp -d)
    # PARAM001: method with > 3 params (constructor exempt)
    f_param="$TMPD/Param.php"
    cat > "$f_param" << 'PHP'
<?php
declare(strict_types=1);
final class Foo
{
    public function doIt(int $a, int $b, int $c, int $d): void {}
    public function __construct(int $a, int $b, int $c, int $d, int $e) {}
}
PHP
    VIOLATIONS=""; pack_validate_php "$f_param"
    echo -e "$VIOLATIONS" | grep -q "PARAM001:.*doIt" \
        && log_pass "PARAM001: flags 4-param method" \
        || log_fail "PARAM001: flags 4-param method" "got: $(echo -e "$VIOLATIONS")"
    echo -e "$VIOLATIONS" | grep -q "PARAM001:.*__construct" \
        && log_fail "PARAM001: constructor exempt" "constructor was flagged" \
        || log_pass "PARAM001: constructor exempt from param limit"

    # #150: a trailing comma is no parameter, and a generic is one type.
    PSM="$ROOT_DIR/hooks/lib/structural_metrics.py"
    printf '<?php\nfinal class T {\n    public function f(\n        int $a,\n        int $b,\n        int $c,\n    ): void {}\n}\n' > "$TMPD/Trail.php"
    python3 "$PSM" "$TMPD/Trail.php" php-like 2>/dev/null | grep -q PARAM001 \
        && log_fail "PARAM001: a trailing comma is no parameter (PHP)" "3 params + comma flagged" \
        || log_pass "PARAM001: a trailing comma is no parameter (PHP)"
    printf 'export function f(\n    a: string,\n    b: string,\n    c: string,\n): string {\n    return a;\n}\n' > "$TMPD/trail.ts"
    python3 "$PSM" "$TMPD/trail.ts" c-like 2>/dev/null | grep -q PARAM001 \
        && log_fail "PARAM001: a trailing comma is no parameter (TS)" "3 params + comma flagged" \
        || log_pass "PARAM001: a trailing comma is no parameter (TS)"
    printf 'export function g(a: Map<string, number>, b: string, c: string): string {\n    return b;\n}\n' > "$TMPD/gen.ts"
    python3 "$PSM" "$TMPD/gen.ts" c-like 2>/dev/null | grep -q PARAM001 \
        && log_fail "PARAM001: a generic argument list is one type" "Map<string, number> counted twice" \
        || log_pass "PARAM001: a generic argument list is one type"
    printf 'export function h(a: string, b: string, c: string, d: string,): string {\n    return a;\n}\n' > "$TMPD/four.ts"
    python3 "$PSM" "$TMPD/four.ts" c-like 2>/dev/null | grep -q PARAM001 \
        && log_pass "PARAM001: four parameters and a trailing comma still fire" \
        || log_fail "PARAM001: four parameters still fire" "not flagged"

    # #154: PARAM001 is the one parameter-count rule. The two advisory regexes
    # (WARN-PHP001, WARN-TS001) counted the same thing a second time, and the
    # TypeScript one read the text after `=>`: it fired on a call and never on
    # an arrow function.
    VIOLATIONS=""; pack_validate_php "$f_param"
    echo -e "$VIOLATIONS" | grep -q "WARN-PHP001" \
        && log_fail "no second parameter-count rule (PHP)" "WARN-PHP001 still fires" \
        || log_pass "PARAM001 is the only parameter-count rule for PHP"
    printf 'export const run = (a: string, b: string, c: string, d: string): void => {\n    a;\n};\nconst x = call(() => (a, b, c, d));\n' > "$TMPD/arrow.ts"
    python3 "$ROOT_DIR/hooks/lib/structural_metrics.py" "$TMPD/arrow.ts" c-like 2>/dev/null | grep -q "PARAM001.*closure\|PARAM001.*run" \
        && log_pass "PARAM001 sees a 4-parameter arrow function with a body" \
        || log_fail "PARAM001 arrow function" "not flagged"

    # NEST001: 3 nested control blocks
    f_nest="$TMPD/Nest.php"
    cat > "$f_nest" << 'PHP'
<?php
declare(strict_types=1);
final class Foo
{
    public function deep(array $rows): void
    {
        foreach ($rows as $r) {
            if ($r) {
                while ($r > 0) {
                    $r--;
                }
            }
        }
    }
}
PHP
    VIOLATIONS=""; pack_validate_php "$f_nest"
    echo -e "$VIOLATIONS" | grep -q "NEST001" \
        && log_pass "NEST001: flags 3-deep nesting" \
        || log_fail "NEST001: flags 3-deep nesting" "got: $(echo -e "$VIOLATIONS")"

    # GOD001: class span > 300 lines
    f_god="$TMPD/Big.php"
    {
        echo "<?php"; echo "declare(strict_types=1);"; echo "final class Big"; echo "{"
        for i in $(seq 1 320); do echo "    private int \$p${i} = 0;"; done
        echo "}"
    } > "$f_god"
    VIOLATIONS=""; pack_validate_php "$f_god"
    echo -e "$VIOLATIONS" | grep -q "GOD001" \
        && log_pass "GOD001: flags 320-line class" \
        || log_fail "GOD001: flags 320-line class" "got: $(echo -e "$VIOLATIONS")"

    # CTRL001: persistence inside a Controller
    f_ctrl="$TMPD/FooController.php"
    cat > "$f_ctrl" << 'PHP'
<?php
declare(strict_types=1);
final class FooController
{
    public function save($em): void { $em->flush(); }
}
PHP
    VIOLATIONS=""; pack_validate_php "$f_ctrl"
    echo -e "$VIOLATIONS" | grep -q "CTRL001" \
        && log_pass "CTRL001: flags persistence in controller" \
        || log_fail "CTRL001: flags persistence in controller" "got: $(echo -e "$VIOLATIONS")"

    # Clean file: no structural noise
    f_clean="$TMPD/Clean.php"
    cat > "$f_clean" << 'PHP'
<?php
declare(strict_types=1);
final class Clean
{
    public function name(): string
    {
        return 'ok';
    }
}
PHP
    VIOLATIONS=""; pack_validate_php "$f_clean"
    structural_only=$(echo -e "$VIOLATIONS" | grep -E "NEST001|LOC001|GOD001|PARAM001|CTRL001" || true)
    [[ -z "$structural_only" ]] \
        && log_pass "Clean file: no structural false positives" \
        || log_fail "Clean file: no structural false positives" "got: $structural_only"

    rm -rf "$TMPD"
fi

# Severity routing: structural rules are advisory (warn) in strict mode
_RULES_STRICTNESS="strict"
for rule in NEST001 LOC001 GOD001 PARAM001 CTRL001; do
    sev=$(_rules_default_severity "$rule")
    [[ "$sev" == "warn" ]] \
        && log_pass "Severity: ${rule} is advisory (warn-first) under strict" \
        || log_fail "Severity: ${rule} warn-first" "got: $sev"
done

# PHP002 still blocks under strict (regression guard)
sev_block=$(_rules_default_severity "PHP002")
[[ "$sev_block" == "block" ]] \
    && log_pass "Severity: PHP002 still blocks under strict (regression)" \
    || log_fail "Severity: PHP002 still blocks" "got: $sev_block"

echo ""
echo "=== Results: $TESTS_PASSED passed, $TESTS_FAILED failed ==="
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
