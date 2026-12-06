#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== React Pack Tests ==="

# Source validators
source "$ROOT_DIR/packs/react/hooks/typescript-validator.sh"
source "$ROOT_DIR/packs/react/hooks/layer-validator.sh"
source "$ROOT_DIR/packs/react/static-analysis/eslint.sh"

# Provide mock helpers
VIOLATIONS=""
add_violation() { VIOLATIONS="${VIOLATIONS}$1:$2\n"; }
add_warning() { VIOLATIONS="${VIOLATIONS}WARN:$1:$2\n"; }
line_has_ignore() { return 1; }
metrics_record_violation() { true; }
FILE_PATTERN="test"

# Test: pack.yml exists
if [[ -f "$ROOT_DIR/packs/react/pack.yml" ]]; then
    log_pass "pack.yml exists"
else
    log_fail "pack.yml exists" "file not found"
fi

# Test: pack_validate_typescript detects 'any' type
tmpfile=$(mktemp /tmp/test_ts_XXXXXX)
cat > "$tmpfile" << 'TS'
const foo: any = "bar";
export default foo;
TS
VIOLATIONS=""
pack_validate_typescript "$tmpfile"
if echo -e "$VIOLATIONS" | grep -q "TS001"; then
    log_pass "TS001: detects 'any' type"
else
    log_fail "TS001: detects 'any' type" "not detected"
fi

# Test: detects default export
if echo -e "$VIOLATIONS" | grep -q "TS002"; then
    log_pass "TS002: detects default export"
else
    log_fail "TS002: detects default export" "not detected"
fi

# Test: clean TS file passes
tmpfile2=$(mktemp /tmp/test_ts_XXXXXX)
cat > "$tmpfile2" << 'TS'
export const foo: string = "bar";
TS
VIOLATIONS=""
pack_validate_typescript "$tmpfile2"
if [[ -z "$(echo -e "$VIOLATIONS" | grep -v '^$' | grep -v '^WARN:')" ]]; then
    log_pass "Clean TS file passes validation"
else
    log_fail "Clean TS file passes validation" "got: $(echo -e "$VIOLATIONS")"
fi

# TS001 ignores comments, strings, raw templates and regex literals.
cat > "$tmpfile2" << 'TS'
export const note = ": any is legacy syntax";
export const template = `<any> and : any are prose`;
export const pattern = /: any/;
// export const commented: any = null;
/* const blocked: Array<any> = []; */
TS
VIOLATIONS=""
pack_validate_typescript "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q "TS001"; then
    log_fail "TS001: literals and comments" "got: $(echo -e "$VIOLATIONS")"
else
    log_pass "TS001: comments, strings, templates and regex literals are not types"
fi

# Real annotations and template-expression assertions remain visible.
cat > "$tmpfile2" << 'TS'
export const direct: any = null;
export const generic: Array<any> = [];
export const value = "legacy";
export const cast = `${value as any}`;
TS
VIOLATIONS=""
pack_validate_typescript "$tmpfile2"
if [[ "$(echo -e "$VIOLATIONS" | grep -c 'TS001')" -eq 3 ]]; then
    log_pass "TS001: annotations, generics and template expressions are detected"
else
    log_fail "TS001: real any occurrences" "got: $(echo -e "$VIOLATIONS")"
fi

# The forms the first matcher missed: an alias, a generic argument after a
# comma, a union, a tuple member, a cast with no space (CR-377). A value
# named any in an import list or a call is not a type.
cat > "$tmpfile2" << 'TS'
export type Loose = any;
export const map: Map<string, any> = new Map();
export type Either = string | any;
export type Pair = [string, any];
export const raw = (input: unknown) => input as any;
import { first, any } from "./values";
export const called = run(first, any);
TS
VIOLATIONS=""
pack_validate_typescript "$tmpfile2"
if [[ "$(echo -e "$VIOLATIONS" | grep -c 'TS001')" -eq 5 ]]; then
    log_pass "TS001: aliases, generic arguments, unions, tuples and casts are detected, values are not"
else
    log_fail "TS001: any variants" "got $(echo -e "$VIOLATIONS" | grep -c 'TS001') of 5"
fi

# The cleaned match must carry the original line into the suppression check.
cat > "$tmpfile2" << 'TS'
export const suppressed: any = null; // craftsman-ignore: no-any
TS
line_has_ignore() { [[ "$1" == *"craftsman-ignore: no-any"* ]]; }
VIOLATIONS=""
pack_validate_typescript "$tmpfile2"
line_has_ignore() { return 1; }
if echo -e "$VIOLATIONS" | grep -q "TS001"; then
    log_fail "TS001: original-line suppression" "got: $(echo -e "$VIOLATIONS")"
else
    log_pass "TS001: an original-line craftsman-ignore remains effective"
fi

# Test: layer violation
tmpdir=$(mktemp -d "/tmp/test_domain.XXXXXX")
tmpfile3="$tmpdir/domain/test.ts"
mkdir -p "$(dirname "$tmpfile3")"
cat > "$tmpfile3" << 'TS'
import { Repo } from "../infrastructure/repo";
TS
VIOLATIONS=""
pack_validate_typescript_layers "$tmpfile3"
if echo -e "$VIOLATIONS" | grep -q "LAYER001"; then
    log_pass "LAYER001: detects domain→infrastructure import"
else
    log_fail "LAYER001: detects domain→infrastructure import" "not detected"
fi

# Test: ESLint rule id mapping
# The mapper takes a rule id now, not a line of `compact` output: the adapter
# reads --format=json, which hands over the id directly. Asserting ESLINT001
# alone would also pass with the case statement deleted, since ESLINT001 is the
# fallback, so a rule that maps elsewhere is checked alongside it. What the
# analysers actually answer is in tests/packs/test-eslint-verdict.sh.
result=$(_pack_sa_eslint_code_for_rule "no-explicit-any")
if [[ "$result" == "ESLINT001" ]]; then
    log_pass "ESLint: no-explicit-any → ESLINT001"
else
    log_fail "ESLint: no-explicit-any → ESLINT001" "got $result"
fi

result=$(_pack_sa_eslint_code_for_rule "@typescript-eslint/no-unused-vars")
if [[ "$result" == "ESLINT004" ]]; then
    log_pass "ESLint: no-unused-vars → ESLINT004"
else
    log_fail "ESLint: no-unused-vars → ESLINT004" "got $result"
fi

# Test: All referenced files exist
echo ""
echo "--- File references ---"
for f in hooks/typescript-validator.sh hooks/layer-validator.sh static-analysis/eslint.sh; do
    if [[ -f "$ROOT_DIR/packs/react/$f" ]]; then
        log_pass "Reference exists: $f"
    else
        log_fail "Reference exists: $f" "file not found"
    fi
done

# Cleanup
rm -f "$tmpfile" "$tmpfile2"
rm -rf "$tmpdir"

echo ""
echo "=== Results: $TESTS_PASSED passed, $TESTS_FAILED failed ==="
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
