#!/usr/bin/env bash
# =============================================================================
# Pre-Compact: carries the gate's open items into the compaction summary.
# A finding that landed and a red test run are what the end-of-turn gates hold
# the session to, and the summary is all the model keeps of them afterwards.
#
# TRIGGERS: PreCompact
# EXIT CODES: 0 always (non-blocking)
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)

trap 'exit 0' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/session-files.sh"
INPUT=$(cat 2>/dev/null) || true
session_files_bind "$INPUT"
source "${SCRIPT_DIR}/lib/hook-runs.sh"
hook_runs_begin "$INPUT"
command -v python3 >/dev/null 2>&1 || exit 0
SESSION_STATE=$(session_file session-state.json)
[[ -f "$SESSION_STATE" ]] || exit 0
# Plain stdout on purpose: Claude Code takes a PreCompact hook's stdout as the
# instruction for the compaction summary and discards its systemMessage
# (hooks reference, PreCompact). The JSON systemMessage this printed reached
# no one.
python3 "$SCRIPT_DIR/lib/session_state.py" pre-compact "$SESSION_STATE" 2>/dev/null || true
exit 0
