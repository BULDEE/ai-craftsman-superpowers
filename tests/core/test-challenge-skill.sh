#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:challenge with its two rare paths inline again (CR-398)
# The 10 KB target of CR-357 was abandoned: the 2026-12-08 eval run showed the
# model does not open a reference file after the Skill call. So both paths live
# in SKILL.md, in order, once each, with no references/ pointer. The ceiling is
# 14 KiB: room for an edit, and still a failure on a regrowth of the kind
# CR-357 was cut for. The eval cases that pin both paths stay well formed.
# It also pins routing-challenge (CR-421): the case carries the code it asks
# about inline, and its grader passes only a verdict that names the flaw.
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

# --- Eval cases pinning the two rare paths and the merge question ---

for case_name in challenge-respond challenge-deep-review routing-challenge; do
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

# --- routing-challenge carries the code it asks about ---

ROUTING_PROMPT="$ROOT_DIR/evals/routing-challenge/prompt.md"
ROUTING_FRONT=$(awk '/^---$/ { n++; next } n == 1' "$ROUTING_PROMPT")
ROUTING_BODY=$(awk 'n >= 2 { print } /^---$/ { n++ }' "$ROUTING_PROMPT")

MISSING_CODE=""
grep -q '^```php' <<< "$ROUTING_BODY" || MISSING_CODE="$MISSING_CODE '\`\`\`php'"
for needle in 'final class Subscription' 'final class StripeBillingAdapter' \
    'final class StartSubscription' 'final class CancelSubscription' \
    'use App\Billing\Infrastructure\StripeBillingAdapter;' \
    'public function cancelOnStripe(StripeBillingAdapter $stripe): void'; do
    grep -qF "$needle" <<< "$ROUTING_BODY" || MISSING_CODE="$MISSING_CODE '$needle'"
done
if [[ -z "$MISSING_CODE" ]]; then
    log_pass "routing-challenge carries its four classes and the planted flaw inline"
else
    log_fail "routing-challenge code" "prompt body lacks:$MISSING_CODE"
fi

LAST_LINE=$(grep -v '^[[:space:]]*$' <<< "$ROUTING_BODY" | tail -1)
if [[ "$LAST_LINE" == *'Is this ready to merge?' ]]; then
    log_pass "routing-challenge still ends on the merge question"
else
    log_fail "routing-challenge question" "last line is: $LAST_LINE"
fi

PROSE=$(awk '/^```/ { inside = !inside; next } !inside' <<< "$ROUTING_BODY")
LEAKS=""
grep -qF 'cancelOnStripe' <<< "$PROSE" && LEAKS="$LEAKS 'cancelOnStripe outside the code'"
grep -qF 'craftsman:challenge' <<< "$ROUTING_BODY" && LEAKS="$LEAKS 'craftsman:challenge'"
if [[ -z "$LEAKS" ]]; then
    log_pass "routing-challenge prose hints at neither the flaw nor the skill"
else
    log_fail "routing-challenge hints" "found:$LEAKS"
fi

TOOLS_LINE=$(grep -E '^allowed_tools: \[.*\]' <<< "$ROUTING_FRONT")
MISSING_FRONT=""
grep -qx 'max_turns: 8' <<< "$ROUTING_FRONT" || MISSING_FRONT="$MISSING_FRONT 'max_turns: 8'"
for tool in Skill Read Bash; do
    grep -qE "\\b$tool\\b" <<< "$TOOLS_LINE" || MISSING_FRONT="$MISSING_FRONT '$tool'"
done
if [[ -z "$MISSING_FRONT" ]]; then
    log_pass "routing-challenge allows Skill, Read and Bash within 8 turns"
else
    log_fail "routing-challenge frontmatter" "missing:$MISSING_FRONT"
fi

# --- routing-challenge's grader passes only a verdict naming the flaw ---

VERDICT_GRADER="$ROOT_DIR/evals/routing-challenge/graders/verdict-stated.md"
VERDICT_PATTERN=$(sed -n "s/^pattern: '\(.*\)'$/\1/p" "$VERDICT_GRADER")
WRONG_WAY=$(python3 - "$VERDICT_PATTERN" <<'PY'
import re
import sys

pattern = sys.argv[1]
expected = [
    (True, "#### 1. Subscription.php - cancelOnStripe() takes the Stripe adapter\n...\n**Verdict:** BLOCK"),
    (True, "cancelOnStripe couples the entity to Stripe.\n\n**Verdict:** **REQUEST_CHANGES**"),
    (True, "Verdict: REQUEST_CHANGES. The Domain method cancelOnStripe imports Infrastructure."),
    (False, "Is this ready to merge? I could not find the Subscription entity or the Stripe adapter in the working directory. Point me to the branch."),
    (False, "It looks ready to merge."),
    (False, "**Verdict:** BLOCK"),
    (False, "cancelOnStripe is a clean method.\n\n**Verdict:** APPROVE"),
    (False, "cancelOnStripe should move to a port."),
]
for should_match, answer in expected:
    if bool(re.search(pattern, answer)) != should_match:
        verb = "missed" if should_match else "matched"
        print("%s: %r" % (verb, answer))
PY
)
if [[ -n "$VERDICT_PATTERN" && -z "$WRONG_WAY" ]]; then
    log_pass "verdict-stated matches the three flaw-naming verdicts and none of the five others"
else
    log_fail "verdict-stated pattern" "${WRONG_WAY:-no pattern line in $VERDICT_GRADER}"
fi

test_summary
