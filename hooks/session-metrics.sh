#!/usr/bin/env bash
# =============================================================================
# Session Metrics Hook for Claude Code
# Logs session summary on SessionEnd.
#
# TRIGGERS: SessionEnd
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)

# A SessionEnd fired by the Haiku verification subprocess is not the end of
# a session: it used to delete the real session's state, with the pending
# findings the next write would have turned into a verdict, and insert a
# zero-write `sessions` row. Same guard as session-start.sh.
[[ -n "${CRAFTSMAN_HEADLESS_VERIFY:-}" ]] && exit 0

# Non-blocking: session metrics are best-effort
trap 'echo "WARNING: session-metrics.sh failed at line $LINENO" >&2; exit 0' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/session-files.sh"
INPUT=$(cat)
session_files_bind "$INPUT"
source "${SCRIPT_DIR}/lib/metrics-db.sh"
source "${SCRIPT_DIR}/lib/config.sh"
source "${SCRIPT_DIR}/lib/rule-registry.sh"

# This session's own files, and only its own: one shared session-state.json
# meant this hook deleted the pending findings of every other live session.

metrics_init 2>/dev/null || true

SESSION_STATE=$(session_file session-state.json)
START_TS_FILE=$(session_file session-start-ts)
WRITES_FILE=$(session_file session-writes)
VIOLATIONS_FILE=$(session_file session-violations)

# SessionEnd input has NO duration field (only session_id/transcript_path/
# cwd/reason). Derive duration from the epoch marker written by
# session-start.sh. Historical bug: reading the nonexistent
# session_duration_seconds yielded 0, producing a "-0 seconds" SQL window
# that recorded 0 blocked/warned on every session.
derive_session_duration() {
    local duration=0 start_ts now_ts
    if [[ -f "$START_TS_FILE" ]]; then
        start_ts=$(cat "$START_TS_FILE" 2>/dev/null)
        now_ts=$(date +%s)
        if [[ "$start_ts" =~ ^[0-9]+$ ]] && (( now_ts >= start_ts )); then
            duration=$(( now_ts - start_ts ))
        fi
    fi
    # Fallback: 1h window when the marker is missing or invalid ("0" would
    # collapse the violation-count window to nothing).
    if [[ "$duration" -le 0 ]]; then
        duration=3600
    fi
    echo "$duration"
}

# Write/Edit exposure counter: one line appended per validated Write/Edit
# by post-write-check.sh. Denominator for violations-per-write benchmarks.
count_session_writes() {
    local count=0
    if [[ -f "$WRITES_FILE" ]]; then
        count=$(wc -l < "$WRITES_FILE" 2>/dev/null | tr -d ' ')
        [[ "$count" =~ ^[0-9]+$ ]] || count=0
    fi
    echo "$count"
}

# Violations OF this session, counted from the file post-write-check appends
# to, exactly like session-writes above.
#
# This used to re-query the violations table over a window of the session's
# own duration, which counts every other session's rows on the same project.
# On 2026-07-27 that produced 16236 warnings across 236 sessions against 1353
# violations actually recorded that day, and on a quiet day it under-counted
# instead. Every trend built on sessions.violations_* was reading noise.
count_violation_marker() {
    local marker="$1" count=0
    if [[ -f "$VIOLATIONS_FILE" ]]; then
        # grep -c exits 1 when it matches nothing, which the ERR trap above
        # turns into an aborted SessionEnd and a session never recorded at all.
        count=$(grep -c "^${marker}$" "$VIOLATIONS_FILE" 2>/dev/null | tr -d ' ') || count=0
    fi
    [[ "$count" =~ ^[0-9]+$ ]] || count=0
    echo "$count"
}

# Joins the non-empty summary parts with " | "; echoes the empty string when
# there is nothing worth reporting.
build_summary_message() {
    local parts=() part msg=""
    [[ "$BLOCKED" -gt 0 || "$WARNED" -gt 0 ]] && parts+=("${BLOCKED} violations blocked, ${WARNED} warnings")
    [[ "${AGENT_COUNT:-0}" -gt 0 ]] && parts+=("${AGENT_COUNT} agent invocation(s)")
    [[ -n "$AGENT_TYPES" ]] && parts+=("agents: ${AGENT_TYPES}")
    [[ ${#parts[@]} -eq 0 ]] && return 0
    for part in "${parts[@]}"; do
        [[ -n "$msg" ]] && msg="${msg} | "
        msg="${msg}${part}"
    done
    echo "$msg"
}

# An advisory finding still showing when the session ends was not acted on
# (#151): the next write of its file would have answered it, and there is no
# next write. Same filter as the write path (_check_advisory_outcomes): a rule
# that can vanish without a fix, or one the registry does not know, has no
# outcome. A finding answered earlier left the pending list on that write.
record_advisory_left_open() {
    [[ -f "$SESSION_STATE" ]] || return 0
    local rule file
    python3 "$SCRIPT_DIR/lib/session_state.py" read "$SESSION_STATE" advisory_violations '{}' 2>/dev/null \
        | jq -r 'to_entries[] | .key as $f | .value[] | [., $f] | @tsv' 2>/dev/null \
        | while IFS=$'\t' read -r rule file; do
            { rule_is_registered "$rule" && ! rule_no_outcome "$rule"; } || continue
            printf '%s\t%s\n' "$rule" "$file"
        done \
        | metrics_record_corrections_batch open "advisory finding still showing at session end"
}

SESSION_DURATION=$(derive_session_duration)
WRITES_COUNT=$(count_session_writes)
BLOCKED=$(count_violation_marker "blocked")
WARNED=$(count_violation_marker "warned")

# Subagent usage, from the two keys subagent-quality-gate.sh writes on every
# SubagentStop. The three keys read here before (agent_invocations, team_type,
# completed_tasks) were written by no hook, which is why agents_spawned held []
# on every session row ever recorded.
AGENT_COUNT=0
AGENT_TYPES=""
if [[ -f "$SESSION_STATE" ]]; then
    STATE_DATA=$(python3 "$SCRIPT_DIR/lib/session_state.py" read-session-metrics \
        "$SESSION_STATE" 2>/dev/null) || true

    if [[ -n "$STATE_DATA" ]]; then
        AGENT_COUNT=$(echo "$STATE_DATA" | sed -n '1p')
        AGENT_TYPES=$(echo "$STATE_DATA" | sed -n '2p')
    fi
fi

# Build agents_spawned JSON array for metrics record.
#
# The literal "agent_hook" was a placeholder that recorded nothing: 1053 of
# 1054 rows held [] and the rest held fragments of a broken quote. There is no
# source in this hook for an agent's name, so it records the count it does
# know rather than a name it does not.
AGENTS_JSON="[]"
if [[ -n "$AGENT_TYPES" ]]; then
    AGENTS_JSON=$(echo "$AGENT_TYPES" | tr ',' '\n' | jq -R . | jq -sc .)
elif [[ "${AGENT_COUNT:-0}" -gt 0 ]]; then
    AGENTS_JSON="[{\"count\":${AGENT_COUNT}}]"
fi

# skills_used: the craftsman skills skill-usage.sh noted as they were used
# (CR-342). Read from that note, never from the transcript: SessionEnd runs
# under a 1.5 s budget and a 310 MB transcript took 5.8 s to scan.
SKILLS_FILE=$(session_file skills-used)
SKILLS_JSON="[]"
if [[ -s "$SKILLS_FILE" ]]; then
    SKILLS_JSON=$(sort -u "$SKILLS_FILE" 2>/dev/null | jq -R . | jq -sc . 2>/dev/null) || SKILLS_JSON="[]"
    [[ -n "$SKILLS_JSON" ]] || SKILLS_JSON="[]"
fi

# Record session with agent/team stats and write exposure
metrics_record_session "${SESSION_DURATION:-0}" "$SKILLS_JSON" "$AGENTS_JSON" "$BLOCKED" "$WARNED" "$WRITES_COUNT" 2>/dev/null || true

# Output summary as systemMessage (non-blocking)
SUMMARY_MSG=$(build_summary_message)

# The runs every handler of this session recorded (hooks/lib/hook-runs.sh),
# this one included, folded into hook_runs (CR-443).
HOOK_RUNS_FILE=$(session_file hook-runs)
printf 'SessionEnd\tsession-metrics\t%s\n' "$([[ -n "$SUMMARY_MSG" ]] && echo spoke || echo silent)" >> "$HOOK_RUNS_FILE" 2>/dev/null || true
metrics_record_hook_runs "$HOOK_RUNS_FILE" 2>/dev/null || true

if [[ -n "$SUMMARY_MSG" ]]; then
    jq -n --arg msg "Session summary: ${SUMMARY_MSG}. Details: /craftsman:metrics (the user runs it)." '{
        systemMessage: $msg
    }'
fi

record_advisory_left_open 2>/dev/null || true

# Clear session state for correction learning + start-time marker + writes counter
rm -f "$SESSION_STATE" "$START_TS_FILE" "$WRITES_FILE" "$VIOLATIONS_FILE" "$SKILLS_FILE" "$HOOK_RUNS_FILE"

exit 0
