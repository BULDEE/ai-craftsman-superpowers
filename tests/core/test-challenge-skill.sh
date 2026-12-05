#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:challenge after its rare paths moved to references/
# Holds the cut offline: the skill stays under 10 KB, the main review path is
# still inline, each moved path lives in its reference file and only there,
# and the eval cases that pin those paths are well formed.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

SKILL_DIR="$ROOT_DIR/skills/challenge"
SKILL="$SKILL_DIR/SKILL.md"
REFS="$SKILL_DIR/references"
RESPOND_REF="$REFS/respond-to-review.md"
DEEP_REF="$REFS/deep-review.md"
SIZE_LIMIT=10240

echo ""
echo "=== Challenge Skill Tests ==="

if [[ ! -f "$SKILL" ]]; then
    log_fail "challenge SKILL.md" "missing at $SKILL"
    test_summary
fi

# --- Size ---

SKILL_BYTES=$(wc -c < "$SKILL" | tr -d ' ')
if (( SKILL_BYTES < SIZE_LIMIT )); then
    log_pass "SKILL.md size is under $SIZE_LIMIT bytes ($SKILL_BYTES)"
else
    log_fail "SKILL.md size" "$SKILL_BYTES bytes, limit is under $SIZE_LIMIT"
fi

# --- Main review path stays inline ---

MISSING_INLINE=""
for needle in 'Level 1: Architecture Violations' 'Level 2: Design Smells' \
    'Level 3: Improvements' '### Output Format' \
    '**Verdict:** [APPROVE | REQUEST_CHANGES | BLOCK]'; do
    grep -qF "$needle" "$SKILL" || MISSING_INLINE="$MISSING_INLINE '$needle'"
done
if [[ -z "$MISSING_INLINE" ]]; then
    log_pass "the review levels, the output format and the verdict stay in SKILL.md"
else
    log_fail "main review path" "SKILL.md lost:$MISSING_INLINE"
fi

# --- Each reference exists and is named from SKILL.md ---

if [[ -f "$RESPOND_REF" && -f "$DEEP_REF" ]]; then
    log_pass "respond-to-review.md and deep-review.md exist"
else
    log_fail "reference files" "expected $RESPOND_REF and $DEEP_REF"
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

if grep -qF 'Potentially Incorrect' "$RESPOND_REF" 2>/dev/null \
    && grep -qF '## Verification' "$RESPOND_REF"; then
    log_pass "respond-to-review.md holds the feedback categories and the verification"
else
    log_fail "respond-to-review content" "'Potentially Incorrect' or '## Verification' missing"
fi

DEEP_FLAT=$(tr -s ' \n' ' ' 2>/dev/null < "$DEEP_REF")
if [[ "$DEEP_FLAT" == *'without a `name`'* && "$DEEP_FLAT" == *'NOT REVIEWED'* ]]; then
    log_pass "deep-review.md holds the unnamed-reviewer rule and the NOT REVIEWED fallback"
else
    log_fail "deep-review content" "'without a \`name\`' or 'NOT REVIEWED' missing"
fi

if grep -qF 'Potentially Incorrect' "$SKILL" || grep -qF 'Spawn specialized reviewers' "$SKILL"; then
    log_fail "moved sections" "SKILL.md still carries a moved section body"
else
    log_pass "the moved sections are no longer duplicated in SKILL.md"
fi

# --- Eval cases pinning the moved paths ---

for case_name in challenge-respond challenge-deep-review; do
    case_dir="$ROOT_DIR/evals/$case_name"
    tool_graders=$(grep -lx 'type: tool_used' "$case_dir"/graders/*.md 2>/dev/null | wc -l | tr -d ' ')
    regex_graders=$(grep -lx 'type: regex' "$case_dir"/graders/*.md 2>/dev/null | wc -l | tr -d ' ')
    grader_files=$(find "$case_dir/graders" -name '*.md' 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$tool_graders" == 1 && "$regex_graders" == 1 && "$grader_files" == 2 ]] \
        && ! grep -qx 'type: llm' "$case_dir"/graders/*.md; then
        log_pass "$case_name has one tool_used grader, one regex grader, no llm grader"
    else
        log_fail "$case_name graders" "tool_used=$tool_graders regex=$regex_graders files=$grader_files"
    fi
    if grep -qE '^allowed_tools: \[.*\bRead\b.*\]' "$case_dir/prompt.md" 2>/dev/null; then
        log_pass "$case_name allows Read, so the moved path can be followed"
    else
        log_fail "$case_name allowed_tools" "prompt.md does not declare Read"
    fi
done

test_summary
