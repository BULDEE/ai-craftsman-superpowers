#!/usr/bin/env bash
# =============================================================================
# Pre-Bash mark: the moment a shell command starts (CR-442).
#
# TRIGGERS: PreToolUse for Bash
# EXIT CODES: 0, always, and nothing on stdout or stderr
#
# Leaves an empty file at <git dir>/craftsman/bash-<tool_use_id>. After the
# command, post-write-check.sh judges the files `git status` reports newer
# than it when the host lists none (hooks/lib/shell-writes.sh). Part of the
# gate core: it reads no hook profile, like post-write-check.sh. It runs
# before every Bash call, so it starts no python3.
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)

trap 'exit 0' ERR

INPUT=$(cat)
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-runs.sh"
hook_runs_begin "$INPUT"
[[ "$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)" == "Bash" ]] || exit 0
source "$(dirname "${BASH_SOURCE[0]}")/lib/shell-writes.sh"
shell_writes_mark "$INPUT" >/dev/null 2>&1
exit 0
