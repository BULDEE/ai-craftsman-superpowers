#!/usr/bin/env bash
# =============================================================================
# Tests for routing table library
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
CLAUDE_PLUGIN_DATA=$(mktemp -d "/tmp/craftsman-test-rt.XXXXXX")
export CLAUDE_PLUGIN_DATA
trap 'rm -rf "$CLAUDE_PLUGIN_DATA"; cleanup_test_env' EXIT

source "$ROOT_DIR/hooks/lib/config.sh"
source "$ROOT_DIR/hooks/lib/pack-loader.sh"
pack_loader_init 2>/dev/null || true

echo "=== Routing Table Tests ==="

source "$ROOT_DIR/hooks/lib/routing-table.sh"

# Test: routing_table produces output
output=$(routing_table)
if [[ -n "$output" ]]; then
    log_pass "routing_table produces non-empty output"
else
    log_fail "routing_table should produce output"
fi

# Test: output contains CRAFTSMAN COMMANDS header
if echo "$output" | grep -q "CRAFTSMAN COMMANDS"; then
    log_pass "output contains CRAFTSMAN COMMANDS header"
else
    log_fail "output should contain CRAFTSMAN COMMANDS header"
fi

# Test: core commands always present
for cmd in debug team design spec plan challenge refactor legacy git healthcheck verify; do
    if echo "$output" | grep -q "/craftsman:${cmd}"; then
        log_pass "core command /craftsman:${cmd} present"
    else
        log_fail "core command /craftsman:${cmd} should be present"
    fi
done

# Test: routing mentions trigger contexts (not just command names)
if echo "$output" | grep -q "Bug.*error.*crash"; then
    log_pass "routing contains trigger context for debug"
else
    log_fail "routing should contain trigger context for debug"
fi

# Test: output contains do-not-auto-execute instruction
if echo "$output" | grep -qi "do NOT auto-execute\|propose to user"; then
    log_pass "routing contains non-execution instruction"
else
    log_fail "routing should instruct not to auto-execute"
fi

# Test: the table says which of its commands the model can call (#48).
#
# A skill locked with disable-model-invocation is one the model cannot call,
# and a flat list of commands "to suggest" read as a dispatch table for it. Two tables now, partitioned from the frontmatter itself: every route
# is checked against the SKILL.md it names, so a skill that changes policy
# cannot end up in the wrong table.
skill_locked() {
    local file="$ROOT_DIR/skills/$1/SKILL.md" candidate
    if [[ ! -f "$file" ]]; then
        for candidate in "$ROOT_DIR"/packs/*/commands/"$1".md; do
            [[ -f "$candidate" ]] && { file="$candidate"; break; }
        done
    fi
    [[ -f "$file" ]] || return 0
    awk 'NR==1 && $0=="---"{inside=1;next} inside && $0=="---"{exit} inside' "$file" \
        | grep -q '^disable-model-invocation:[[:space:]]*true'
}

if echo "$output" | grep -q "^Invoke yourself (Skill tool)" \
    && echo "$output" | grep -q "^Suggest to the user, who types it"; then
    log_pass "the table is two tables: invoke yourself, suggest to the user"
else
    log_fail "the table is two tables: invoke yourself, suggest to the user"
fi

INVOCABLE_SECTION="$(echo "$output" | awk '/^Invoke yourself/{f=1;next} /^Suggest to the user/{f=0} f')"
MISPLACED=""
while IFS= read -r line; do
    [[ "$line" == "- "* ]] || continue
    name="${line##*/craftsman:}"; name="${name%% *}"; name="${name%%(*}"
    skill_locked "$name" && MISPLACED="${MISPLACED} ${name}"
done <<< "$INVOCABLE_SECTION"
if [[ -z "${MISPLACED// /}" ]]; then
    log_pass "no locked skill is listed as something the model can invoke"
else
    log_fail "no locked skill is listed as something the model can invoke" "locked but listed:${MISPLACED}"
fi
TYPED_LINE="$(echo "$output" | grep '^Suggest to the user, who types it')"
TYPED_NAMES="$(printf '%s' "$TYPED_LINE" | grep -oE '/craftsman:[a-z-]+' | sed 's|/craftsman:||')"
MISPLACED=""
while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    skill_locked "$name" || MISPLACED="${MISPLACED} ${name}"
done <<< "$TYPED_NAMES"
if [[ -n "$TYPED_NAMES" && -z "${MISPLACED// /}" ]]; then
    log_pass "no model-invocable skill is hidden in the user-typed line"
else
    log_fail "no model-invocable skill is hidden in the user-typed line" "invocable but listed:${MISPLACED}"
fi
if echo "$INVOCABLE_SECTION" | grep -q "/craftsman:debug" && printf '%s\n' "$TYPED_NAMES" | grep -qx "legacy"; then
    log_pass "debug is invocable and legacy is user-typed, as their frontmatter says"
else
    log_fail "debug is invocable and legacy is user-typed, as their frontmatter says"
fi
# CR-437: design, spec and refactor start on narrow triggers (ADR-0034).
for route in \
    "Design decision with alternatives: domain type or design pattern → /craftsman:design" \
    "Tests first for a stated behaviour, TDD asked → /craftsman:spec (TDD)" \
    "Refactor a named smell, behaviour unchanged → /craftsman:refactor"; do
    name=$(printf '%s' "${route##*/craftsman:}" | cut -d' ' -f1)
    if printf '%s\n' "$INVOCABLE_SECTION" | grep -qxF -- "- ${route}" \
        && ! printf '%s\n' "$TYPED_NAMES" | grep -qx "$name"; then
        log_pass "${name} is invoked on its narrow trigger, not suggested"
    else
        log_fail "${name} is invoked on its narrow trigger, not suggested" "typed: $(printf '%s' "$TYPED_LINE" | cut -c1-200)"
    fi
done
AFTER_TYPED="$(echo "$output" | awk '/^Suggest to the user/{f=1;next} f && /^- /')"
if [[ ${#TYPED_LINE} -le 350 && -z "$AFTER_TYPED" && -z "$(printf '%s\n' "$TYPED_NAMES" | sort | uniq -d)" ]]; then
    log_pass "the user-typed commands are one line, each command once (${#TYPED_LINE} chars)"
else
    log_fail "user-typed line" "${#TYPED_LINE} chars, duplicates: $(printf '%s\n' "$TYPED_NAMES" | sort | uniq -d | tr '\n' ' ')"
fi
if [[ "$(echo "$output" | grep -c '^CRAFTSMAN COMMANDS$')" == "1" ]]; then
    log_pass "the header is the bare title"
else
    log_fail "header" "$(echo "$output" | grep 'CRAFTSMAN COMMANDS')"
fi
SP_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-sp.XXXXXX"); mkdir -p "$SP_HOME/with/.claude/plugins/superpowers" "$SP_HOME/without"
SYNERGY=$(HOME="$SP_HOME/with" routing_table | grep '^SYNERGY')
SYNERGY_TEXT="SYNERGY: Superpowers runs the process. Craftsman gates every write, its skills above still start on their triggers. Run /craftsman:challenge after."
if [[ "$(printf '%s\n' "$SYNERGY" | wc -l | tr -d ' ')" == "1" && ${#SYNERGY} -le 150 && "$SYNERGY" == "$SYNERGY_TEXT" \
    && "$SYNERGY" != *"runs the workflow"* \
    && -z "$(HOME="$SP_HOME/without" routing_table | grep '^SYNERGY')" ]]; then
    log_pass "synergy is one line under 150 chars, and absent without Superpowers (${#SYNERGY} chars)"
else
    log_fail "synergy line" "${#SYNERGY} chars: ${SYNERGY}"
fi
MENU=$(HOME="$SP_HOME/without" routing_table)
# 900 before CR-437 moved three routes into the invocable table, where each
# keeps its trigger line: 978 measured after, so the ceiling is 1,000.
if [[ ${#MENU} -le 1000 ]]; then
    log_pass "the menu fits in 1,000 chars (${#MENU}, was 1,605)"
else
    log_fail "menu size" "${#MENU} chars"
fi
rm -rf "$SP_HOME"

GROK_OUT=$(CRAFTSMAN_SESSION_HOST=grok routing_table)
if echo "$GROK_OUT" | grep -q "→ /debug" && echo "$GROK_OUT" | grep -q "→ /challenge" \
    && echo "$GROK_OUT" | grep -q "/craftsman:plan" \
    && echo "$GROK_OUT" | grep -q "/craftsman:workflow" && ! echo "$GROK_OUT" | grep -q "/craftsman:debug"; then
    log_pass "on Grok, skills are /name except plan and workflow"
else
    log_fail "on Grok, skills are /name except plan and workflow" "$(printf '%s' "$GROK_OUT" | tr '\n' ' ' | cut -c1-240)"
fi
# The table is hand-written, so a removed skill stays in it until a test says no.
ROUTED_UNKNOWN=""
while IFS= read -r routed; do
    [[ "$routed" == "/craftsman:name" ]] && continue # the Grok note's placeholder for "any skill"
    [[ -f "$ROOT_DIR/skills/${routed#/craftsman:}/SKILL.md" ]] || ROUTED_UNKNOWN+="$routed "
done < <(printf '%s\n' "$output" "$GROK_OUT" | grep -oE '/craftsman:[a-z][a-z-]*' | sort -u)
if [[ -z "$ROUTED_UNKNOWN" ]]; then
    log_pass "every command the table routes to is a shipped skill"
else
    log_fail "every command the table routes to is a shipped skill" "unknown: $ROUTED_UNKNOWN"
fi
GROK_TYPED="$(printf '%s\n' "$GROK_OUT" | grep '^Suggest to the user, who types it')"
if [[ "$GROK_TYPED" == *"/legacy"* && "$GROK_TYPED" != *"/craftsman:legacy"* && "$GROK_TYPED" == *"/craftsman:plan"* ]]; then
    log_pass "on Grok, the user-typed line shows /name, plan stays qualified"
else
    log_fail "Grok user-typed line" "${GROK_TYPED}"
fi

echo ""
echo "Results: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
