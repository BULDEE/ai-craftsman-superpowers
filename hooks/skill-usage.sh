#!/usr/bin/env bash
# =============================================================================
# skill-usage.sh: notes each craftsman skill a session uses (CR-342)
# TRIGGERS: UserPromptExpansion (a command the user typed) and PreToolUse on
# the Skill tool (a call the model made). Typing /skillname bypasses
# PreToolUse, which is why both are wired (hooks reference, UserPromptExpansion).
# One line per use in the session's skills-used file. session-metrics.sh turns
# it into sessions.skills_used at SessionEnd, whose 1.5 s budget leaves no room
# to scan a transcript. Never blocks, always exits 0.
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)
trap 'exit 0' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/session-files.sh"

INPUT=$(cat)
session_files_bind "$INPUT"
source "${SCRIPT_DIR}/lib/hook-profile.sh"
hook_profile_should_run "skill-usage" "always" || exit 0
source "${SCRIPT_DIR}/lib/hook-runs.sh"
hook_runs_begin "$INPUT"

SKILL=$(jq -r '.command_name // .tool_input.skill // empty' <<< "$INPUT" 2>/dev/null)
[[ "$SKILL" =~ ^craftsman:[a-z][a-z0-9-]{0,63}$ ]] || exit 0
cat <<< "$SKILL" >> "$(session_file skills-used)" 2>/dev/null || true
exit 0
