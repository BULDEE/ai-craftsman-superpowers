#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:metrics after its rare paths moved to references/
# The skill is locked (disable-model-invocation: true), so no eval case can
# start it: this offline test is its proof. The skill stays under 10 KB, the
# report path is still inline, each moved path lives in its reference file and
# only there.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

SKILL_DIR="$ROOT_DIR/skills/metrics"
SKILL="$SKILL_DIR/SKILL.md"
REFS="$SKILL_DIR/references"
SIZE_LIMIT=10240

# One line per moved passage: <reference file>|<a line only that passage holds>
MOVED='semantic-layer.md|- `n/a` on a fixed rate means no finding has been resolved in the window, which
acceptance.md|**Report the proposals; do not apply them.** A relaxation is a decision the
acceptance.md|  metrics_record_verdict PHP002 wrong "src/Entity/Order.php" "an ORM subclasses entities, they cannot be final"
instincts.md|bash "$(craftsman-path bin/craftsman-helper)" instincts approve <id>
instincts.md|bash "$(craftsman-path bin/craftsman-helper)" instincts promote <RULE>
dashboard.md|bash "$(craftsman-path bin/craftsman-helper)" dashboard --serve
dashboard.md|### Publication is explicit, never a side effect'

echo ""
echo "=== Metrics Skill Tests ==="

if [[ ! -f "$SKILL" ]]; then
    log_fail "metrics SKILL.md" "missing at $SKILL"
    test_summary
fi

# --- Size ---

SKILL_BYTES=$(wc -c < "$SKILL" | tr -d ' ')
if (( SKILL_BYTES < SIZE_LIMIT )); then
    log_pass "SKILL.md size is under $SIZE_LIMIT bytes ($SKILL_BYTES)"
else
    log_fail "SKILL.md size" "$SKILL_BYTES bytes, limit is under $SIZE_LIMIT"
fi

# --- The report path stays inline ---

MISSING_INLINE=""
for needle in '### Step 1: Load All Metrics' 'metrics_haiku_report 30' \
    'metrics_acceptance_report 90' '### Step 4: Present Report' \
    '## Quality Metrics - [Project Name] - Last 7 Days' 'dashboard --score 7' \
    'hotspot_analysis.py'; do
    grep -qF -- "$needle" "$SKILL" || MISSING_INLINE="$MISSING_INLINE '$needle'"
done
if [[ -z "$MISSING_INLINE" ]]; then
    log_pass "the queries, the shipped reports, the score and the report format stay in SKILL.md"
else
    log_fail "report path" "SKILL.md lost:$MISSING_INLINE"
fi

# --- Each reference exists and is named from SKILL.md ---

MISSING_REFS=""
while IFS='|' read -r ref _; do
    [[ -f "$REFS/$ref" ]] || MISSING_REFS="$MISSING_REFS $ref"
done <<< "$MOVED"
if [[ -z "$MISSING_REFS" ]]; then
    log_pass "every expected reference file exists"
else
    log_fail "reference files" "missing under $REFS:$MISSING_REFS"
fi

UNNAMED_REFS=""
for ref in "$REFS"/*; do
    [[ -f "$ref" ]] || continue
    grep -qF "references/$(basename "$ref")" "$SKILL" || UNNAMED_REFS="$UNNAMED_REFS $(basename "$ref")"
done
if [[ -d "$REFS" && -z "$UNNAMED_REFS" ]]; then
    log_pass "every reference file is named from SKILL.md"
else
    log_fail "reference pointers" "not named from SKILL.md:${UNNAMED_REFS:- (no references directory)}"
fi

# --- Moved, not duplicated ---

while IFS='|' read -r ref needle; do
    if grep -qF -- "$needle" "$REFS/$ref" 2>/dev/null && ! grep -qF -- "$needle" "$SKILL"; then
        log_pass "$ref holds '$needle', SKILL.md does not"
    else
        log_fail "moved to $ref" "'$needle' must be in $ref and absent from SKILL.md"
    fi
done <<< "$MOVED"

test_summary
