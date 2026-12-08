#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:challenge with its two rare paths inline again (CR-398)
# The 10 KB target of CR-357 was abandoned: the 2026-12-08 eval run showed the
# model does not open a reference file after the Skill call. So both paths live
# in SKILL.md, in order, once each, with no references/ pointer. The ceiling is
# 14 KiB: room for an edit, and still a failure on a regrowth of the kind
# CR-357 was cut for. The eval cases that pin both paths stay well formed.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

SKILL_DIR="$ROOT_DIR/skills/challenge"
SKILL="$SKILL_DIR/SKILL.md"
SIZE_LIMIT=14336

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

# --- Respond path inline, its categories in order after the Mode 2 heading ---

line_of() {
    grep -nF "$1" "$SKILL" | head -1 | cut -d: -f1
}

PREVIOUS_LINE=$(line_of '## Mode 2: Respond to Review')
OUT_OF_ORDER=""
for needle in '### Must Address' '### Should Consider' '### Needs Clarification' \
    '### Potentially Incorrect' '## Verification: [Claim]'; do
    current=$(line_of "$needle")
    (( ${current:-0} > ${PREVIOUS_LINE:-999999} )) || OUT_OF_ORDER="$OUT_OF_ORDER '$needle'"
    PREVIOUS_LINE=${current:-$PREVIOUS_LINE}
done
if [[ -z "$OUT_OF_ORDER" ]]; then
    log_pass "the respond path is inline: four categories and the verification, in order"
else
    log_fail "respond path" "missing or out of order after '## Mode 2':$OUT_OF_ORDER"
fi

# --- Deep path inline, between its heading and Mode 2 ---

DEEP_FLAT=$(sed -n '/^### Deep Review Mode/,/^## Mode 2/p' "$SKILL" | tr -s ' \n' ' ')
MISSING_DEEP=""
for needle in 'Spawn specialized reviewers' 'without a `name`' 'NOT REVIEWED' \
    'a single report and a single verdict'; do
    [[ "$DEEP_FLAT" == *"$needle"* ]] || MISSING_DEEP="$MISSING_DEEP '$needle'"
done
if [[ -z "$MISSING_DEEP" ]]; then
    log_pass "the deep path is inline: unnamed reviewers, NOT REVIEWED, one verdict"
else
    log_fail "deep path" "Deep Review Mode section lacks:$MISSING_DEEP"
fi

# --- Each path once, and no pointer to a reference file ---

DUPLICATED=""
for needle in '### Potentially Incorrect' '## Verification: [Claim]' 'Spawn specialized reviewers'; do
    [[ "$(grep -cF "$needle" "$SKILL")" == 1 ]] || DUPLICATED="$DUPLICATED '$needle'"
done
if [[ -z "$DUPLICATED" ]]; then
    log_pass "each restored marker appears exactly once in SKILL.md"
else
    log_fail "restored markers" "not exactly once:$DUPLICATED"
fi

POINTERS=$(grep -nF 'references/' "$SKILL")
if [[ ! -e "$SKILL_DIR/references" && -z "$POINTERS" ]]; then
    log_pass "no references directory and no references/ pointer in SKILL.md"
else
    log_fail "references" "directory present: $([[ -e "$SKILL_DIR/references" ]] && echo yes || echo no), pointers: ${POINTERS:-none}"
fi

# --- Eval cases pinning the two rare paths ---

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
        log_pass "$case_name allows Read"
    else
        log_fail "$case_name allowed_tools" "prompt.md does not declare Read"
    fi
done

test_summary
