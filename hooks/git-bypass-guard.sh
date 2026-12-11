#!/usr/bin/env bash
# =============================================================================
# Git Bypass Guard for Claude Code (CR-258)
# Refuses a git command that switches the project's own hooks off:
# `--no-verify`, `git commit -n`, `-c core.hooksPath=...`, `git config
# core.hooksPath <dir>`, HUSKY=0, SKIP=..., LEFTHOOK=0, and a `git stash` run
# in the same command as a commit. hooks/lib/git_bypass.py names them.
#
# A rule the model reads is advice: anthropics/claude-code #40117 shows six
# consecutive commits with --no-verify and git stash against CLAUDE.md rules
# forbidding it. The `if` filter in hooks.json is best effort (the hooks
# reference says so): a git call it cannot see, `env git ...` or `sh -c`,
# never reaches this script.
#
# TRIGGERS: PreToolUse for Bash, `if: "Bash(git *)"`
# EXIT CODES: 0 always; a refusal is a JSON permissionDecision "deny"
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/hook-profile.sh"
hook_profile_should_run "git-bypass-guard" "always" || exit 0

# The bypasses the command carries, one per line, empty when it carries none.
bypasses_in() { # <command>
    [[ "$1" == *git* || "$1" == *HUSKY* || "$1" == *SKIP* || "$1" == *LEFTHOOK* ]] || return 0
    python3 "${SCRIPT_DIR}/lib/git_bypass.py" <<< "$1"
}

refuse() { # <bypasses>
    local reason
    reason="Craftsman refused this command: $(paste -sd ';' - <<< "$1" | sed 's/;/; /g'). It switches off the project's git hooks, which are its quality gate. Fix what the hooks report and commit without the bypass. Skipping them is the user's call: they can run the command themselves, or disable this guard with hooks.disabled: git-bypass-guard."
    echo "$reason" >&2
    jq -n --arg reason "$reason" '{
        hookSpecificOutput: {
            hookEventName: "PreToolUse",
            permissionDecision: "deny",
            permissionDecisionReason: $reason
        }
    }'
}

main() {
    local input command found
    input=$(cat)
    source "${SCRIPT_DIR}/lib/hook-runs.sh"
    hook_runs_begin "$input"
    command=$(jq -r '.tool_input.command // empty' <<< "$input" 2>/dev/null)
    found=$(bypasses_in "$command")
    [[ -z "$found" ]] && exit 0
    refuse "$found"
    exit 0
}

main
