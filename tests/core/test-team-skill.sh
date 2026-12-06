#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:team after its rare paths moved to references/
# Holds the cut offline: the skill stays under 10 KB, the create path is still
# inline, each moved path lives in its reference file and only there.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

SKILL_DIR="$ROOT_DIR/skills/team"
SKILL="$SKILL_DIR/SKILL.md"
REFS="$SKILL_DIR/references"
SIZE_LIMIT=10240

# One line per moved passage: <reference file>|<a line only that passage holds>
MOVED='native-teams.md|The `TeamCreate` and `TeamDelete` tools **no longer exist**. Do not look for
host-strategy.md|3. `spawn_agent` is available (Codex): the same composition, one
host-strategy.md|Degrading to parallel subagent dispatch - same specialists, no shared task list.
context.md|### Step 3: Bounded Context Detection
list.md|### Step 2: List Custom Teams
workflow-tool.md|instead: a deterministic pipeline script (find then verify stages, resume
help.md|  /craftsman:team context  - Analyze codebase and get team recommendation'

echo ""
echo "=== Team Skill Tests ==="

if [[ ! -f "$SKILL" ]]; then
    log_fail "team SKILL.md" "missing at $SKILL"
    test_summary
fi

# --- Size ---

SKILL_BYTES=$(wc -c < "$SKILL" | tr -d ' ')
if (( SKILL_BYTES < SIZE_LIMIT )); then
    log_pass "SKILL.md size is under $SIZE_LIMIT bytes ($SKILL_BYTES)"
else
    log_fail "SKILL.md size" "$SKILL_BYTES bytes, limit is under $SIZE_LIMIT"
fi

# --- The create path stays inline ---

MISSING_INLINE=""
for needle in '### Step 1: Choose Template or Custom' '### Step 2b: Custom Questionnaire' \
    '### Step 3: Generate Team Config' '#### Step 4.3: Spawn Teammates' \
    '### Step 5: Monitor and Consolidate' '## Team Report: <team-name>' \
    '## Subcommand Dispatch'; do
    grep -qF "$needle" "$SKILL" || MISSING_INLINE="$MISSING_INLINE '$needle'"
done
if [[ -z "$MISSING_INLINE" ]]; then
    log_pass "the dispatch and the create path, spawn to consolidation, stay in SKILL.md"
else
    log_fail "create path" "SKILL.md lost:$MISSING_INLINE"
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
