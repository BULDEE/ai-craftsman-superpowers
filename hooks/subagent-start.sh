#!/usr/bin/env bash
# =============================================================================
# subagent-start.sh: the rules a subagent writes under, before it writes
# TRIGGERS: SubagentStart. Its additionalContext enters the subagent's context
# before the first prompt (hooks reference, SubagentStart). A subagent gets no
# SessionStart context, so it met each blocking rule as an exit 2 on a write
# it had already made: one refused write and one retry per rule it did not
# know. The context is the write ladder (CR-353), then the project's blocking
# rules, resolved by the same rules engine as the gate and capped near 1,500
# characters. An agent type that writes nothing (Explore, Plan,
# claude-code-guide by default, context_budget.subagent_digest_skip) gets
# none of it (CR-354). An unknown or missing type gets it all: fail open.
# EXIT CODES: 0 always (SubagentStart cannot block)
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)
trap 'exit 0' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/session-files.sh"
INPUT=$(cat)
session_files_bind "$INPUT"
source "${SCRIPT_DIR}/lib/hook-profile.sh"
hook_profile_should_run "subagent-start" "standard" || exit 0
source "${SCRIPT_DIR}/lib/hook-runs.sh"
hook_runs_begin "$INPUT"
source "${SCRIPT_DIR}/lib/config.sh"
source "${SCRIPT_DIR}/lib/doctrine-ladder.sh"

# Whole-string match against each listed type: no pattern, no empty entry.
_agent_reads_only() {
    local agent_type skip
    agent_type=$(printf '%s' "$INPUT" | jq -r '.agent_type // empty' 2>/dev/null)
    [[ -n "$agent_type" ]] || return 1
    skip=$(config_subagent_digest_skip_csv)
    [[ ",${skip}," == *",${agent_type},"* ]]
}
_agent_reads_only && exit 0

DIGEST_CAP=1500

# Resolving every rule's severity costs seconds, and a session spawns many
# subagents: the digest is computed once per session and project, then read.
CACHE=$(session_file "subagent-digest-$(printf '%s' "$PWD" | cksum | cut -d' ' -f1)")
if [[ -n "$CACHE" && -s "$CACHE" ]]; then
    jq -n --rawfile context "$CACHE" '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: $context}}'
    exit 0
fi

source "${SCRIPT_DIR}/lib/pack-loader.sh"
pack_loader_init
source "${SCRIPT_DIR}/lib/rules-engine.sh"
rules_init "$PWD" "$(rules_global_dir)"

# Architecture and security first: under the cap, the boundary rules are the
# ones a subagent must not learn from a refusal.
_ordered_groups() {
    local groups
    groups=$(rule_groups 2>/dev/null)
    printf '%s\n' "$groups" | grep -xE 'Layers|Security'
    printf '%s\n' "$groups" | grep -vxE 'Layers|Security'
}

_blocking_rules() {
    local group rule
    while IFS= read -r group; do
        [[ -z "$group" ]] && continue
        while IFS= read -r rule; do
            [[ -n "$rule" && "$(rules_severity "$rule" 2>/dev/null)" == "block" ]] \
                && printf -- '- %s: %s\n' "$rule" "$(rule_text "$rule")"
        done <<< "$(rules_in_group "$group" 2>/dev/null)"
    done <<< "$(_ordered_groups)"
}

_digest() {
    local head body line
    head="AI Craftsman checks every Write and Edit you make, and a blocking rule refuses the write. Dependencies point inward: Domain imports nothing, Application imports Domain, Infrastructure and Presentation import Domain and Application. Blocking rules in this project:"
    body=""
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        (( ${#head} + ${#body} + ${#line} + 1 > DIGEST_CAP )) && break
        body="${body}"$'\n'"${line}"
    done <<< "$(_blocking_rules)"
    [[ -n "$body" ]] && printf '%s%s' "$head" "$body"
}

DIGEST=$(doctrine_ladder)
RULES=$(_digest)
[[ -n "$RULES" ]] && DIGEST="${DIGEST}"$'\n\n'"${RULES}"
[[ -n "$CACHE" ]] && { printf '%s' "$DIGEST" > "$CACHE" 2>/dev/null || true; }
jq -n --arg context "$DIGEST" '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: $context}}'
exit 0
