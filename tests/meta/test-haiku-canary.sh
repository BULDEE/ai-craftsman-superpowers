#!/usr/bin/env bash
# =============================================================================
# The Haiku review canary tells a clean verdict from a silent model (CR-363).
# A model that answers nothing exits the hook 0, like a clean review: the
# CR-349 run could not say which one case 04 was. A fake claude on PATH
# replays both, free, and the canary must name each from what the hook
# recorded.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-canary-self.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

_canary_with() { # <fake claude body> -> report path
    printf '#!/bin/sh\n%s\n' "$1" > "$WORK/bin/claude"
    chmod +x "$WORK/bin/claude"
    PATH="$WORK/bin:$PATH" bash "$ROOT_DIR/tests/canary/haiku-review-canary.sh" "$WORK/report.md" >/dev/null 2>&1
    printf '%s' "$WORK/report.md"
}

_rows() { # <report> <result>: table rows with that result
    grep -c "| $2 |\$" "$1"
}

echo ""
echo "=== The canary names a silent model, never a quiet control ==="

REPORT=$(_canary_with 'exit 0')
if [[ "$(_rows "$REPORT" "MODEL SILENT")" == 12 && "$(_rows "$REPORT" quiet)" == 0 ]]; then
    log_pass "a model that answers nothing: 12 cases MODEL SILENT, no control counted quiet"
else
    log_fail "silent model" "$(grep '^| ' "$REPORT" | tail -3 | tr '\n' ' ')"
fi

REPORT=$(_canary_with 'echo CLEAN')
if [[ "$(_rows "$REPORT" quiet)" == 2 && "$(_rows "$REPORT" MISSED)" == 10 ]] \
    && [[ "$(grep -c '| clean | ' "$REPORT")" == 12 ]]; then
    log_pass "a model that answers CLEAN: both controls quiet, every seeded defect missed, all recorded clean"
else
    log_fail "clean model" "$(grep '^| ' "$REPORT" | tail -3 | tr '\n' ' ')"
fi

echo ""
echo "=== The canary scores the category the plugin keeps, not a word on the line ==="

# A ranged business-logic finding on the controller case, and a missing-test
# finding on the TypeScript controller: the first is caught only if the range
# survives the filter, the second is a controller finding only to a scorer that
# reads the file name (CR-371).
REPORT=$(_canary_with 'echo REVIEW_ISSUES
echo "- src/Pricing/Presentation/CheckoutController.php:12-17 Business logic in a controller instead of a use case"
echo "- src/payments/presentation/refund-controller.ts:3 Missing test for the refund rule"')
row() { grep "^| $1 " "$REPORT" | awk -F'|' '{gsub(/ /,"",$(NF-1)); print $(NF-1)}'; }
if [[ "$(row 04-logic-in-controller)" == caught ]]; then
    log_pass "a business-logic finding on a line range is caught"
else
    log_fail "ranged finding" "04 scored '$(row 04-logic-in-controller)'"
fi
if [[ "$(row 09-ts-logic-in-controller)" == WRONGCATEGORY ]]; then
    log_pass "a missing-test finding on a controller file is a wrong category, not a catch"
else
    log_fail "category from path" "09 scored '$(row 09-ts-logic-in-controller)'"
fi

test_summary
