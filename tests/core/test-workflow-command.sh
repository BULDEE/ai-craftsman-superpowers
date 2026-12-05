#!/usr/bin/env bash
# =============================================================================
# /craftsman:workflow holds two gates, and only the two it can hold itself.
#
# The seven-step pipeline handed five of its steps back to the user ("run it
# yourself, then come back here"), because the step skills are user-invoked
# only: what stayed was a printed checklist. The skill now holds a plan gate
# before the first write and a verify gate after the last one, in place. Each
# check below fails on the old shape.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORKFLOW_CMD="$ROOT_DIR/skills/workflow/SKILL.md"
MAX_BYTES=5120

echo ""
echo "=== Workflow Command Tests ==="

if [[ ! -f "$WORKFLOW_CMD" ]]; then
    log_fail "skills/workflow/SKILL.md exists"
    test_summary
fi
log_pass "skills/workflow/SKILL.md exists"

frontmatter() {
    awk 'NR==1 && $0=="---"{inside=1;next} inside && $0=="---"{exit} inside' "$WORKFLOW_CMD"
}

check_present() { # <label> <extended regex>
    if grep -qE -- "$2" "$WORKFLOW_CMD"; then
        log_pass "$1"
    else
        log_fail "$1" "no line matches: $2"
    fi
}

check_absent() { # <label> <extended regex>
    if grep -qE -- "$2" "$WORKFLOW_CMD"; then
        log_fail "$1" "still present: $(grep -nE -- "$2" "$WORKFLOW_CMD" | head -1)"
    else
        log_pass "$1"
    fi
}

# --- Frontmatter ---

FM="$(frontmatter)"
for field in description effort; do
    if grep -q "^${field}:" <<< "$FM"; then
        log_pass "has ${field} field"
    else
        log_fail "missing ${field} field"
    fi
done

effort_val=$(sed -n 's/^effort: *//p' <<< "$FM" | head -1)
if [[ "$effort_val" =~ ^(low|medium|high|xhigh|max)$ ]]; then
    log_pass "effort is valid: $effort_val"
else
    log_fail "invalid effort value: $effort_val" "must be low|medium|high|xhigh|max"
fi

# Kimi's SKILL.md parser refuses a directory skill without name and description.
if grep -q '^name: workflow$' <<< "$FM"; then
    log_pass "name field matches the directory (required by Kimi's parser)"
else
    log_fail "name field missing or not 'workflow'" "Kimi's SKILL.md parser refuses nameless directory skills"
fi

if grep -q '^disable-model-invocation:[[:space:]]*true' <<< "$FM"; then
    log_pass "the user starts it: two human gates are not the model's to open"
else
    log_fail "workflow is model-invocable" "a gated session nobody asked for"
fi

# --- Two gates, held in place ---

check_present "gate 1 is the plan" '^### Gate 1: plan'
check_present "gate 2 is the verification" '^### Gate 2: verify'

gate_count=$(grep -cE '^### Gate [0-9]+:' "$WORKFLOW_CMD")
if [[ "$gate_count" == "2" ]]; then
    log_pass "exactly two gates"
else
    log_fail "exactly two gates" "found $gate_count"
fi

check_absent "the seven-step pipeline is gone" '^### Step [0-9]+:|Step [0-9]/7'
check_absent "no step is handed back to the user mid-run" 'Run it yourself, then come back|Waiting\. Reply `done`'
check_present "nothing is written before the plan is approved" 'before the plan is approved'
check_present "gate 1 names its three answers" '`approve`.*`change.*`stop`'
check_present "gate 2 names its three answers" '`accept`.*`fix.*`stop`'
check_present "gate 2 quotes the output of each check" 'exit code'
check_present "gate 2 says what was not checked" 'Not checked'

# --- Modes ---

check_present "--from implement is documented (the factory's take-over path)" '--from implement'
check_present "--from verify is documented" '--from verify'
check_absent "--skip is gone: the verify gate is never skipped" '--skip'

# --- Every command it names is one that ships ---

unknown=""
while IFS= read -r ref; do
    [[ -f "$ROOT_DIR/skills/${ref#/craftsman:}/SKILL.md" ]] || unknown+="$ref "
done < <(grep -oE '/craftsman:[a-z][a-z-]*' "$WORKFLOW_CMD" | sort -u)
if [[ -z "$unknown" ]]; then
    log_pass "every /craftsman:* it names is a shipped skill"
else
    log_fail "every /craftsman:* it names is a shipped skill" "unknown: $unknown"
fi

check_present "bias protection section present" '^## Bias Protection'

# --- The reduction is the point ---

bytes=$(wc -c < "$WORKFLOW_CMD" | tr -d ' ')
if [[ "$bytes" -lt "$MAX_BYTES" ]]; then
    log_pass "under ${MAX_BYTES} bytes (${bytes}, was 10,078 with seven steps)"
else
    log_fail "under ${MAX_BYTES} bytes" "${bytes} bytes"
fi

test_summary
