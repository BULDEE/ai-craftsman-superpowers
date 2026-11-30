#!/usr/bin/env bash
# =============================================================================
# SubagentStart rule digest (ponytail gap CG-3)
# A subagent gets no SessionStart context and met each blocking rule as a
# refused write. The digest is resolved by the rules engine, so a rule the
# project relaxed is not in it, and it is computed once per session.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-sa.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
export CLAUDE_PLUGIN_OPTION_strictness=strict
mkdir -p "$HOME/.claude" "$WORK/p"
( command git -C "$WORK/p" init -q ) >/dev/null 2>&1

digest_raw() {
    ( cd "$WORK/p" && printf '%s' "$1" | bash "$ROOT_DIR/hooks/subagent-start.sh" 2>/dev/null ) \
        | jq -r '.hookSpecificOutput.additionalContext // empty'
}
digest() {
    digest_raw "$(printf '{"session_id":"%s","hook_event_name":"SubagentStart","agent_type":"%s"}' "$1" "${2:-general-purpose}")"
}
source "$ROOT_DIR/hooks/lib/doctrine-ladder.sh"
LADDER=$(doctrine_ladder)

echo ""
echo "=== SubagentStart hands the blocking rules to the subagent ==="

D1=$(digest s1)
first_rule=$(printf '%s\n' "$D1" | grep -m1 '^- ' | cut -d: -f1)
if [[ "$D1" == "$LADDER"* && "$D1" == *"LAYER001: Domain must not import Infrastructure"* && "$first_rule" == "- LAYER001" && ${#D1} -le 2200 ]]; then
    log_pass "the digest leads with the layer rules and stays under the cap (${#D1} chars)"
else
    log_fail "digest content" "first rule '${first_rule}', ${#D1} chars"
fi

printf 'rules:\n  LAYER001: ignore\n' > "$WORK/p/.craft-config.yml"
D2=$(digest s2)
if [[ -n "$D2" && "$D2" != *"LAYER001"* ]]; then
    log_pass "a rule the project set to ignore is not in the digest (same engine as the gate)"
else
    log_fail "digest follows the rules engine" "LAYER001 still listed under ignore"
fi

D3=$(digest s2)
if [[ "$D3" == "$D2" && "$D3" == "$LADDER"* && -n "$(ls "$CLAUDE_PLUGIN_DATA" | grep -m1 '^subagent-digest-')" ]]; then
    log_pass "the digest is cached for the session and served again unchanged"
else
    log_fail "digest cache" "second run differs or no cache file"
fi

echo ""
echo "=== The digest goes to the agents that write (CR-354) ==="

rm -f "$WORK/p/.craft-config.yml"
if [[ -z "$(digest s10 Explore)" && -z "$(digest s10 Plan)" && -z "$(digest s10 claude-code-guide)" ]]; then
    log_pass "a read-only agent type gets no digest"
else
    log_fail "read-only agent" "Explore, Plan or claude-code-guide still received the digest"
fi
if [[ -n "$(digest s11 craftsman:architect)" && -n "$(digest_raw '{"session_id":"s12","hook_event_name":"SubagentStart"}')" ]]; then
    log_pass "an unknown type and a payload without agent_type get the digest (fail open)"
else
    log_fail "fail open" "an unknown or missing agent_type was skipped"
fi
printf 'context_budget:\n  subagent_digest_skip: "general-purpose"\n' > "$WORK/p/.craft-config.yml"
if [[ -z "$(digest s13 general-purpose)" && -n "$(digest s13 Explore)" ]]; then
    log_pass "the skip list is read from context_budget.subagent_digest_skip"
else
    log_fail "skip list config" "the configured list was not honoured"
fi
printf 'context_budget:\n  subagent_digest_skip: "Explore,"\n' > "$WORK/p/.craft-config.yml"
if [[ -n "$(digest_raw '{"session_id":"s14","hook_event_name":"SubagentStart"}')" ]]; then
    log_pass "an empty entry in the list does not skip a payload without agent_type"
else
    log_fail "empty list entry" "a missing agent_type matched the empty entry"
fi
rm -f "$WORK/p/.craft-config.yml"

test_summary
