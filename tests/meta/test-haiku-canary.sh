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

test_summary
