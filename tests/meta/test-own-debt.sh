#!/usr/bin/env bash
# =============================================================================
# The plugin holds its own production code to the debt gate it ships: no
# function past the limit its language's rule states, no craftsman-ignore marker
# without a verdict, and at least 90 percent of production files judged
# (scripts/debt_gate.py). The gate's own behaviour is proven by
# test-debt-gate.sh; this is the repository being measured by it.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

REPORT=$(python3 "$ROOT_DIR/scripts/debt_gate.py" "$ROOT_DIR" --min-coverage 90 2>&1)
STATUS=$?
if [[ "$STATUS" -eq 0 ]]; then
    log_pass "no production debt: $(printf '%s\n' "$REPORT" | grep -E '^(debt|coverage):' | tr '\n' ' ')"
else
    log_fail "the plugin carries production debt (gate exit ${STATUS})" "$(printf '%s\n' "$REPORT" | grep -vE '^[a-z]+ +[0-9]' | head -12 | tr '\n' ' ')"
fi

test_summary
