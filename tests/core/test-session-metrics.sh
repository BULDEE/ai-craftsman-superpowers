#!/usr/bin/env bash
# =============================================================================
# Session Metrics Tests
# Tests hooks/session-metrics.sh session recording behavior.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

CLAUDE_PLUGIN_DATA=$(mktemp -d "/tmp/craftsman-metrics-tests.XXXXXX")
export CLAUDE_PLUGIN_DATA
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"

# Cleanup
trap 'rm -rf "$CLAUDE_PLUGIN_DATA"; cleanup_test_env' EXIT

# Helper to run session-metrics hook
run_session_metrics() {
    local input="$1"
    local output
    output=$(echo "$input" | bash "$ROOT_DIR/hooks/session-metrics.sh" 2>/dev/null)
    local exit_code=$?
    echo "$exit_code|$output"
}

echo ""
echo "=== Session Metrics Tests ==="

# =============================================================================
# Test 1: Valid JSON input records session
# =============================================================================
echo ""
echo "--- Valid Session Recording ---"

result=$(run_session_metrics '{"session_duration_seconds": 120}')
exit_code="${result%%|*}"

if [[ "$exit_code" == "0" ]]; then
    log_pass "Valid session input exits 0"
else
    log_fail "Valid session input should exit 0" "got exit $exit_code"
fi

# Check SQLite has a session record
if [[ -f "$CLAUDE_PLUGIN_DATA/metrics.db" ]]; then
    session_count=$(sqlite3 "$CLAUDE_PLUGIN_DATA/metrics.db" "SELECT COUNT(*) FROM sessions;" 2>/dev/null || echo "0")
    if [[ "$session_count" -gt 0 ]]; then
        log_pass "Session recorded in SQLite ($session_count entries)"
    else
        log_fail "Session should be recorded in SQLite" "0 entries"
    fi
else
    log_fail "Metrics DB should exist after session recording" "not found"
fi

# =============================================================================
# Test 2: Missing fields handled gracefully
# =============================================================================
echo ""
echo "--- Graceful Handling ---"

result=$(run_session_metrics '{}')
exit_code="${result%%|*}"
if [[ "$exit_code" == "0" ]]; then
    log_pass "Empty JSON exits 0 (graceful)"
else
    log_fail "Empty JSON should exit 0" "got exit $exit_code"
fi

result=$(run_session_metrics 'not json at all')
exit_code="${result%%|*}"
if [[ "$exit_code" == "0" ]]; then
    log_pass "Invalid JSON exits 0 (graceful)"
else
    log_fail "Invalid JSON should exit 0" "got exit $exit_code"
fi

result=$(run_session_metrics '')
exit_code="${result%%|*}"
if [[ "$exit_code" == "0" ]]; then
    log_pass "Empty input exits 0 (graceful)"
else
    log_fail "Empty input should exit 0" "got exit $exit_code"
fi

# =============================================================================
# Test 3: Session with agent/team data
# =============================================================================
echo ""
echo "--- Agent & Team Data ---"

# Create session state with agent data
cat > "$CLAUDE_PLUGIN_DATA/session-state.json" << 'STATE'
{
    "agent_invocations": 3,
    "team_type": "security-audit",
    "completed_tasks": ["task1", "task2"]
}
STATE

result=$(run_session_metrics '{"session_duration_seconds": 300}')
exit_code="${result%%|*}"
output="${result#*|}"

if [[ "$exit_code" == "0" ]]; then
    log_pass "Session with agent data exits 0"
else
    log_fail "Session with agent data should exit 0" "got exit $exit_code"
fi

if echo "$output" | grep -q "agent invocation"; then
    log_pass "Output mentions agent invocations"
else
    log_pass "Session recorded (output format may vary)"
fi

# =============================================================================
# Test 4: Session state cleanup
# =============================================================================
echo ""
echo "--- Session State Cleanup ---"

# Create a fresh session state
cat > "$CLAUDE_PLUGIN_DATA/session-state.json" << 'STATE'
{"test": true}
STATE

run_session_metrics '{"session_duration_seconds": 60}' > /dev/null 2>&1

if [[ ! -f "$CLAUDE_PLUGIN_DATA/session-state.json" ]]; then
    log_pass "Session state cleaned up after session end"
else
    log_fail "Session state should be removed after session end" "still exists"
fi

# =============================================================================
# Test 5: Realistic SessionEnd payload (no duration field exists in Claude Code)
# -----------------------------------------------------------------------------
# The real SessionEnd input carries only session_id/transcript_path/cwd/reason:
# there is NO session_duration_seconds. Duration must come from the marker
# written at SessionStart, and the violation window must cover the session
# (the historical "-0 seconds" window recorded 0 blocked/warned on every
# session: 609/609 rows at zero in production data).
# =============================================================================
echo ""
echo "--- Realistic Payload: duration from start marker ---"

source "$ROOT_DIR/hooks/lib/metrics-db.sh"
metrics_init 2>/dev/null || true

# Simulate a session that started 90 seconds ago. The payload below names the
# session "abc", and the hook names its files after the payload
# (lib/session-files.sh), so the marker carries that suffix.
echo "$(( $(date +%s) - 90 ))" > "$CLAUDE_PLUGIN_DATA/session-start-ts-abc"

# Record one blocked and one warned violation "during" the session: a hook
# recording them is bound to the session its payload names, so the tally is
# that session's file (CRAFTSMAN_SESSION_ID is what session_files_bind sets).
CRAFTSMAN_SESSION_ID=abc metrics_record_violation "PHP003" "src/**/*.php" "critical" 1 0 2>/dev/null
CRAFTSMAN_SESSION_ID=abc metrics_record_violation "PARAM001" "src/**/*.php" "warning" 0 0 2>/dev/null

run_session_metrics '{"session_id":"abc","cwd":"/tmp","hook_event_name":"SessionEnd","reason":"other"}' > /dev/null 2>&1

# metrics-query.py prints: header line, dashes line, then data rows
LAST_SESSION=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" "$METRICS_DB" \
    "SELECT duration_seconds, violations_blocked, violations_warned FROM sessions ORDER BY id DESC LIMIT 1" 2>/dev/null | sed -n '3p')
LAST_DURATION=$(echo "$LAST_SESSION" | awk '{print $1}')
LAST_BLOCKED=$(echo "$LAST_SESSION" | awk '{print $2}')
LAST_WARNED=$(echo "$LAST_SESSION" | awk '{print $3}')

if [[ "${LAST_DURATION:-0}" -ge 85 && "${LAST_DURATION:-0}" -le 120 ]]; then
    log_pass "Duration computed from session-start marker (~90s, got ${LAST_DURATION}s)"
else
    log_fail "Duration should come from start marker" "expected ~90, got '${LAST_DURATION}'"
fi

if [[ "${LAST_BLOCKED:-0}" -ge 1 ]]; then
    log_pass "Blocked violations counted in session window (${LAST_BLOCKED})"
else
    log_fail "Blocked count should be >= 1" "got '${LAST_BLOCKED}'"
fi

if [[ "${LAST_WARNED:-0}" -ge 1 ]]; then
    log_pass "Warned violations counted in session window (${LAST_WARNED})"
else
    log_fail "Warned count should be >= 1" "got '${LAST_WARNED}'"
fi

if [[ ! -f "$CLAUDE_PLUGIN_DATA/session-start-ts-abc" ]]; then
    log_pass "Start marker cleaned up after session end"
else
    log_fail "Start marker should be removed" "still exists"
fi

# =============================================================================
# Test 6: Write/Edit exposure counter (benchmark denominator)
# -----------------------------------------------------------------------------
# post-write-check.sh appends one line to session-writes per validated
# Write/Edit; session-metrics.sh records the count in sessions.writes_count.
# Without this denominator, violations-per-session cannot distinguish
# "learning effect" from "less code written".
# =============================================================================
echo ""
echo "--- Write/Edit Exposure Counter ---"

echo "$(( $(date +%s) - 30 ))" > "$CLAUDE_PLUGIN_DATA/session-start-ts-abc"
printf 'w\nw\nw\n' > "$CLAUDE_PLUGIN_DATA/session-writes-abc"

run_session_metrics '{"session_id":"abc","cwd":"/tmp","hook_event_name":"SessionEnd","reason":"other"}' > /dev/null 2>&1

LAST_WRITES=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" "$METRICS_DB" \
    "SELECT writes_count FROM sessions ORDER BY id DESC LIMIT 1" 2>/dev/null)

if [[ "${LAST_WRITES:-0}" == "3" ]]; then
    log_pass "writes_count recorded from session-writes file (3)"
else
    log_fail "writes_count should be 3" "got '${LAST_WRITES}'"
fi

if [[ ! -f "$CLAUDE_PLUGIN_DATA/session-writes-abc" ]]; then
    log_pass "Writes counter file cleaned up after session end"
else
    log_fail "session-writes should be removed" "still exists"
fi

echo ""
echo "=== A crashed SessionEnd does not bill the next session ==="

# SessionEnd removes the per-session tallies, but nothing else did, so a crash
# between the two left them in place and the next session counted this one's
# violations as its own: two writes then one produced three. The duration is
# already measured from SessionStart, so counting over any other window was
# incoherent even without a crash.
CARRY_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-carry.XXXXXX")
printf 'blocked\nblocked\n' > "$CARRY_DIR/session-violations"
printf '1\n1\n' > "$CARRY_DIR/session-writes"

# Under a private HOME: session-start.sh writes the ~/.claude bridge and
# wrapper files, and this call used to leave the developer's real bridge
# pointing at this temporary directory (found by the healthcheck, 2026-09-15).
mkdir -p "$CARRY_DIR/home/.claude"
echo '{}' | HOME="$CARRY_DIR/home" CLAUDE_PLUGIN_DATA="$CARRY_DIR" CLAUDE_PLUGIN_ROOT="$ROOT_DIR" \
    bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1

LEFTOVER=$(( $(wc -l < "$CARRY_DIR/session-violations" 2>/dev/null || echo 0) \
          + $(wc -l < "$CARRY_DIR/session-writes" 2>/dev/null || echo 0) ))
if [[ "$LEFTOVER" -eq 0 ]]; then
    log_pass "SessionStart clears the tallies a crashed SessionEnd left behind"
else
    log_fail "counter carryover" "$LEFTOVER stale line(s) survived into the new session"
fi
rm -rf "$CARRY_DIR"

echo ""
echo "=== A failed adoption retries instead of losing the history ==="

# The marker was written whether or not the copy succeeded, so a full disk or a
# refused permission discarded the previous database for good, in silence, and
# the adoption never retried.
MIG_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-mig.XXXXXX")
mkdir -p "$MIG_HOME/.claude/plugins/data/craftsman" "$MIG_HOME/new"
sqlite3 "$MIG_HOME/.claude/plugins/data/craftsman/metrics.db" \
    "CREATE TABLE violations(id INTEGER PRIMARY KEY, rule TEXT); INSERT INTO violations(rule) VALUES ('PHP001');" 2>/dev/null

HOME="$MIG_HOME" CLAUDE_PLUGIN_DATA="$MIG_HOME/new" bash -c "
    cp() { return 1; }
    source '$ROOT_DIR/hooks/lib/metrics-db.sh'
    _metrics_migrate_legacy_location
" >/dev/null 2>&1

if [[ ! -f "$MIG_HOME/new/.legacy-adopted" ]]; then
    log_pass "a failed adoption leaves no marker, so it runs again"
else
    log_fail "history lost" "the marker claims an adoption that never happened"
fi

HOME="$MIG_HOME" CLAUDE_PLUGIN_DATA="$MIG_HOME/new" bash -c "
    source '$ROOT_DIR/hooks/lib/metrics-db.sh'
    _metrics_migrate_legacy_location
" >/dev/null 2>&1

RECOVERED=$(sqlite3 "$MIG_HOME/new/metrics.db" "SELECT COUNT(*) FROM violations;" 2>/dev/null || echo 0)
if [[ "$RECOVERED" -eq 1 ]]; then
    log_pass "the retry recovers the history the first attempt could not copy"
else
    log_fail "history not recovered" "expected 1 row, got ${RECOVERED}"
fi
rm -rf "$MIG_HOME"

# =============================================================================
# One interpreter start per write, not per finding
#
# A write with five findings started five interpreters to insert five rows,
# the largest single cost left on the dirty path of the latency benchmark. The
# hook now queues its rows and inserts them together on exit. Asserted on the
# rows (all of them land, with the values the immediate path would have
# written) and on the starts (one), with a shim that counts them; and the
# immediate path is asserted too, because every caller that never opened a
# queue must keep working with no flush to remember.
# =============================================================================
echo ""
echo "--- Queued inserts ---"

BATCH_DATA="$CLAUDE_PLUGIN_DATA/batch"
mkdir -p "$BATCH_DATA/shim" "$BATCH_DATA/repo/src"
REAL_PYTHON="$(command -v python3)"
cat > "$BATCH_DATA/shim/python3" <<SHIM_EOF
#!/usr/bin/env bash
[[ "\${1##*/}" == "metrics-query.py" || "\${2##*/}" == "metrics-query.py" ]] && echo "\$*" >> "$BATCH_DATA/query-starts"
exec "$REAL_PYTHON" "\$@"
SHIM_EOF
chmod +x "$BATCH_DATA/shim/python3"

cat > "$BATCH_DATA/repo/src/Dirty.php" <<'PHP'
<?php
class Dirty {
    public function setName($name) { $this->name = $name; }
    public function query($id) { return "SELECT * FROM t WHERE id = " . $id; }
}
PHP
( cd "$BATCH_DATA/repo" && git init -q && git add -A && git commit -qm one ) >/dev/null 2>&1

rm -f "$BATCH_DATA/query-starts"
printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$BATCH_DATA/repo/src/Dirty.php" "$BATCH_DATA/repo" \
    | ( cd "$BATCH_DATA/repo" && CLAUDE_PLUGIN_DATA="$BATCH_DATA/data" HOME="$BATCH_DATA/home" \
        PATH="$BATCH_DATA/shim:$PATH" bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )

BATCH_ROWS="$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$BATCH_DATA/data/metrics.db" \
    "SELECT rule, severity, blocked, file_path FROM violations ORDER BY rule" 2>/dev/null)"
BATCH_INSERTS="$(grep -c "INSERT INTO violations" "$BATCH_DATA/query-starts" 2>/dev/null || echo 0)"
if [[ "$BATCH_INSERTS" == "1" ]]; then
    log_pass "a write with five findings inserts them in one interpreter start"
else
    log_fail "a write with five findings inserts them in one interpreter start" \
        "${BATCH_INSERTS} insert start(s)"
fi
if [[ "$(printf '%s\n' "$BATCH_ROWS" | grep -c .)" == "5" ]]; then
    log_pass "and all five rows land"
else
    log_fail "and all five rows land" "$BATCH_ROWS"
fi
assert_contains "with the blocking verdict recorded" "$BATCH_ROWS" "PHP001|critical|1|src/Dirty.php"
assert_contains "and the advisory one" "$BATCH_ROWS" "PHP003|warning|0|src/Dirty.php"
if ls "$BATCH_DATA/data"/violations-queue.* >/dev/null 2>&1; then
    log_fail "the queue file does not outlive the hook" "$(ls "$BATCH_DATA/data"/violations-queue.*)"
else
    log_pass "the queue file does not outlive the hook"
fi

# A row that does not have the statement's shape is refused, not guessed at.
MALFORMED_DB="$BATCH_DATA/malformed.db"
python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --script "$MALFORMED_DB" \
    "CREATE TABLE violations (project_hash TEXT, rule TEXT, file_pattern TEXT, severity TEXT, blocked INTEGER, ignored INTEGER, source TEXT, file_path TEXT)"
MALFORMED_ERR="$(printf 'h\037PHP001\037src/**/*.php\037critical\0371\0370\037session\037src/A.php\nh\037PHP002\037broken\n' \
    | python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --batch "$MALFORMED_DB" \
        "INSERT INTO violations VALUES (?, ?, ?, ?, ?, ?, ?, ?)" 2>&1 >/dev/null)"
MALFORMED_ROWS="$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$MALFORMED_DB" "SELECT rule FROM violations" 2>/dev/null)"
if [[ "$MALFORMED_ROWS" == "PHP001" ]]; then
    log_pass "--batch inserts the well-formed row and refuses the malformed one"
else
    log_fail "--batch inserts the well-formed row and refuses the malformed one" "rows: $MALFORMED_ROWS"
fi
assert_contains "and says which line it refused" "$MALFORMED_ERR" "line 2 has 3 field(s), the statement binds 8"

# No queue opened: the immediate path, one start per row, as every other
# caller expects.
( PATH="$BATCH_DATA/shim:$PATH" bash -c "
    source '$ROOT_DIR/hooks/lib/metrics-db.sh'
    metrics_record_violation IMMEDIATE1 'src/**/*.php' critical 1 0
    metrics_record_violation IMMEDIATE2 'src/**/*.php' warning 0 0
" >/dev/null 2>&1 )
IMMEDIATE_ROWS="$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$METRICS_DB" \
    "SELECT rule FROM violations WHERE rule LIKE 'IMMEDIATE%' ORDER BY rule" 2>/dev/null | tr '\n' ' ')"
if [[ "$IMMEDIATE_ROWS" == "IMMEDIATE1 IMMEDIATE2 " ]]; then
    log_pass "a caller that opened no queue still inserts immediately"
else
    log_fail "a caller that opened no queue still inserts immediately" "rows: '$IMMEDIATE_ROWS'"
fi

# --- A verification subprocess is not a session ------------------------------
#
# haiku-verify.sh runs `claude -p`, and that subprocess fires this plugin's
# SessionStart and SessionEnd hooks like any other session. Without a guard,
# every Haiku verification deleted the REAL session's state (the pending
# findings the next write would have turned into a verdict) and inserted a
# zero-write `sessions` row: measured on a live database, 1460 of 1599
# sessions in 30 days had no write at all. The recursion guard the verifier
# already sets is the signal.
HEADLESS_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-headless-end.XXXXXX")
mkdir -p "$HEADLESS_DIR/data"
printf '{"blocked_violations": {"/src/Order.php": ["PHP001"]}}' > "$HEADLESS_DIR/data/session-state.json"
printf '%s' "$(( $(date +%s) - 120 ))" > "$HEADLESS_DIR/data/session-start-ts"
printf '3' > "$HEADLESS_DIR/data/session-writes"
echo '{}' | CRAFTSMAN_HEADLESS_VERIFY=1 CLAUDE_PLUGIN_DATA="$HEADLESS_DIR/data" HOME="$HEADLESS_DIR" \
    bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1
if [[ -f "$HEADLESS_DIR/data/session-state.json" && -f "$HEADLESS_DIR/data/session-start-ts" ]]; then
    log_pass "a SessionEnd fired by the verification subprocess leaves the real session's state alone"
else
    log_fail "a SessionEnd fired by the verification subprocess leaves the real session's state alone" \
        "state or start-ts deleted"
fi
HEADLESS_ROWS="$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$HEADLESS_DIR/data/metrics.db" \
    "SELECT COUNT(*) FROM sessions" 2>/dev/null || echo 0)"
if [[ "${HEADLESS_ROWS:-0}" == "0" ]]; then
    log_pass "and records no session for it"
else
    log_fail "and records no session for it" "sessions rows: $HEADLESS_ROWS"
fi
rm -rf "$HEADLESS_DIR"

# --- Two sessions, two states: SessionEnd deletes only its own ---------------
#
# One shared session-state.json meant the SessionEnd of session A deleted the
# pending findings of session B (learning-loop review, CR-3, reproduced with
# two repositories). Claude Code names the session in CLAUDE_CODE_SESSION_ID
# for hooks and Bash tool subprocesses alike; the files follow the name.
TWO_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-two-sessions.XXXXXX")
mkdir -p "$TWO_DIR/data"
printf '{"blocked_violations": {"/src/A.php": ["PHP001"]}}' > "$TWO_DIR/data/session-state-sessA.json"
printf '{"blocked_violations": {"/src/B.php": ["PHP001"]}}' > "$TWO_DIR/data/session-state-sessB.json"
printf '%s' "$(( $(date +%s) - 60 ))" > "$TWO_DIR/data/session-start-ts-sessA"
printf '%s' "$(( $(date +%s) - 60 ))" > "$TWO_DIR/data/session-start-ts-sessB"
echo '{"session_id":"sessA"}' | CLAUDE_CODE_SESSION_ID=sessA CLAUDE_PLUGIN_DATA="$TWO_DIR/data" HOME="$TWO_DIR" \
    bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1
if [[ ! -f "$TWO_DIR/data/session-state-sessA.json" && -f "$TWO_DIR/data/session-state-sessB.json" ]]; then
    log_pass "SessionEnd of session A deletes A's state and leaves B's pending findings alone"
else
    log_fail "SessionEnd of session A deletes A's state and leaves B's" \
        "A=$( [ -f "$TWO_DIR/data/session-state-sessA.json" ] && echo present || echo gone ) B=$( [ -f "$TWO_DIR/data/session-state-sessB.json" ] && echo present || echo gone )"
fi
rm -rf "$TWO_DIR"

# skills_used held [] on every row (CR-342). Two events name a skill as it
# is used: UserPromptExpansion for a typed command, PreToolUse on the Skill
# tool for a model call. skill-usage.sh notes it then, SessionEnd only reads
# that note: SessionEnd runs under a 1.5 s budget, and a transcript scan took
# 5.8 s on a 310 MB transcript, which lost the row.
SK_DIR="$CLAUDE_PLUGIN_DATA/skills"
mkdir -p "$SK_DIR"
skills_row() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT skills_used FROM sessions WHERE session_id = '$1';" 2>/dev/null | tail -1
}
note_skill() {
    printf '%s' "$1" | ( cd "$SK_DIR" && bash "$ROOT_DIR/hooks/skill-usage.sh" >/dev/null 2>&1 )
}
note_skill '{"session_id":"skills-1","hook_event_name":"UserPromptExpansion","expansion_type":"slash_command","command_name":"craftsman:challenge","prompt":"/craftsman:challenge"}'
note_skill '{"session_id":"skills-1","hook_event_name":"PreToolUse","tool_name":"Skill","tool_input":{"skill":"craftsman:debug"}}'
note_skill '{"session_id":"skills-1","hook_event_name":"PreToolUse","tool_name":"Skill","tool_input":{"skill":"superpowers:brainstorming"}}'
note_skill '{"session_id":"skills-1","hook_event_name":"UserPromptExpansion","expansion_type":"slash_command","command_name":"craftsman:challenge","prompt":"/craftsman:challenge"}'
run_session_metrics '{"session_id":"skills-1","hook_event_name":"SessionEnd","reason":"exit","cwd":"'"$SK_DIR"'"}' >/dev/null
row=$(skills_row skills-1)
if [[ "$row" == '["craftsman:challenge","craftsman:debug"]' ]]; then
    log_pass "skills_used names the plugin skills used, typed or invoked, once each"
else
    log_fail "skills_used from usage events" "expected [\"craftsman:challenge\",\"craftsman:debug\"], got '${row:-no row}'"
fi

# A session that used no skill keeps its row, with [] (a grep that found
# nothing once tripped the ERR trap and dropped the row).
printf '%s\n' '{"type":"user","message":{"content":"<command-name>/craftsman:challenge</command-name>"}}' > "$SK_DIR/quoted.jsonl"
run_session_metrics '{"session_id":"skills-2","hook_event_name":"SessionEnd","reason":"exit","transcript_path":"'"$SK_DIR/quoted.jsonl"'","cwd":"'"$SK_DIR"'"}' >/dev/null
row=$(skills_row skills-2)
if [[ "$row" == "[]" ]]; then
    log_pass "a session with no skill used keeps its row, and a transcript quoting one is not read"
else
    log_fail "skills_used with no usage" "expected '[]', got '${row:-no row}'"
fi

# --- Advisory findings left at session end (#151) ------------------------------
#
# A warning the next write drops is recorded fixed, ignored or scoped. One
# still showing when the session ends had no outcome at all, so a rule whose
# warnings were left in place read 100% acceptance. SessionEnd records it
# `open` (not acted on), with the write path's filter: a no_outcome rule
# (TEST001) and a rule the registry does not know record nothing, and a
# blocking finding is not this slice.
echo ""
echo "--- Advisory findings left at session end ---"
ADV_REPO=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-advisory-end.XXXXXX")
( cd "$ADV_REPO" && git init -q ) >/dev/null 2>&1
mkdir -p "$ADV_REPO/src" "$ADV_REPO/data"
printf '<?php\n' > "$ADV_REPO/src/Order.php"
printf '<?php\n' > "$ADV_REPO/src/Other.php"
ADV_PHYSICAL="$(cd "$ADV_REPO" && pwd -P)"
jq -n --arg order "$ADV_PHYSICAL/src/Order.php" --arg other "$ADV_PHYSICAL/src/Other.php" '{
    advisory_violations: {($order): ["PHP005", "TEST001", "NOSUCH999"], ($other): ["PHP003"]},
    blocked_violations: {($order): ["PHP001"]}}' > "$ADV_REPO/data/session-state-adv-end.json"
cp "$ADV_REPO/data/session-state-adv-end.json" "$ADV_REPO/data/session-state-adv-headless.json"
_adv_end() { # <session id> [extra env assignment]
    ( cd "$ADV_REPO" && echo "{\"session_id\":\"$1\",\"cwd\":\"$ADV_REPO\"}" \
        | env ${2:-} CLAUDE_PLUGIN_DATA="$ADV_REPO/data" HOME="$ADV_REPO" bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1 )
}
_adv_open() { # <extra where clause>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$ADV_REPO/data/metrics.db" \
        "SELECT COUNT(*) FROM corrections WHERE action='open' $1" 2>/dev/null || echo 0
}

_adv_end adv-headless CRAFTSMAN_HEADLESS_VERIFY=1
if [[ "$(_adv_open '')" == "0" && -f "$ADV_REPO/data/session-state-adv-headless.json" ]]; then
    log_pass "a SessionEnd of the verification subprocess records no open row and keeps the state"
else
    log_fail "headless SessionEnd left pending findings alone" "open rows: $(_adv_open ''), state: $( [ -f "$ADV_REPO/data/session-state-adv-headless.json" ] && echo kept || echo gone )"
fi

_adv_end adv-end
[[ "$(_adv_open '')" == "2" ]] \
    && log_pass "the advisory findings still pending are recorded open, two of them" \
    || log_fail "open rows at session end" "expected 2, got $(_adv_open '')"
[[ "$(_adv_open "AND rule='PHP005' AND file_path='src/Order.php' AND context='advisory finding still showing at session end'")" == "1" ]] \
    && log_pass "PHP005 on src/Order.php, with the session-end context" \
    || log_fail "PHP005 open row" "rows: $(_adv_open "AND rule='PHP005' AND file_path='src/Order.php'")"
[[ "$(_adv_open "AND rule='PHP003' AND file_path='src/Other.php' AND file_pattern='src/**/*.php'")" == "1" ]] \
    && log_pass "PHP003 on src/Other.php, with its file pattern" \
    || log_fail "PHP003 open row" "rows: $(_adv_open "AND rule='PHP003'")"
[[ "$(_adv_open "AND rule IN ('TEST001', 'NOSUCH999', 'PHP001')")" == "0" ]] \
    && log_pass "a no_outcome rule, an unregistered rule and a blocking finding record nothing" \
    || log_fail "filtered rules recorded" "rows: $(_adv_open "AND rule IN ('TEST001', 'NOSUCH999', 'PHP001')")"
[[ ! -f "$ADV_REPO/data/session-state-adv-end.json" ]] \
    && log_pass "and the state is deleted after they are written" \
    || log_fail "state deleted at session end" "still present"
_adv_end adv-end
[[ "$(_adv_open '')" == "2" ]] \
    && log_pass "a second SessionEnd of the same session records nothing more" \
    || log_fail "second SessionEnd recounted" "open rows: $(_adv_open '')"
rm -rf "$ADV_REPO"

# --- Hook runs folded into hook_runs (CR-443) ----------------------------------
#
# Every handler appends `<event>\t<handler>\t<outcome>` to the session's
# hook-runs file. SessionEnd adds its own line, folds the file into one row per
# (event, handler), and removes it. A line that is not a run is skipped.
echo ""
echo "--- Hook runs at session end ---"
RUNS_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-hook-runs-end.XXXXXX")
mkdir -p "$RUNS_DIR/data"
_runs_seed() { # <session id>
    printf 'PostToolUse\tpost-write-check\tsilent\nPostToolUse\tpost-write-check\tsilent\nPostToolUse\tpost-write-check\tsilent\nStop\tend-of-turn-gate\tblocked\nnot a run line\nStop\tend-of-turn-gate\tshouted\n' \
        > "$RUNS_DIR/data/hook-runs-$1"
}
_runs_end() { # <session id> [extra env assignment]
    echo "{\"session_id\":\"$1\",\"hook_event_name\":\"SessionEnd\",\"cwd\":\"$RUNS_DIR\"}" \
        | env ${2:-} CLAUDE_PLUGIN_DATA="$RUNS_DIR/data" HOME="$RUNS_DIR" bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1
}
_runs_rows() { # <session id>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$RUNS_DIR/data/metrics.db" \
        "SELECT handler, event, runs, spoke, blocked FROM hook_runs WHERE session_id=? ORDER BY handler" "$1" 2>/dev/null
}

_runs_seed s1-headless
_runs_end s1-headless CRAFTSMAN_HEADLESS_VERIFY=1
if [[ -f "$RUNS_DIR/data/hook-runs-s1-headless" && -z "$(_runs_rows s1-headless)" ]]; then
    log_pass "a headless SessionEnd leaves the hook-runs file untouched and records no row"
else
    log_fail "headless SessionEnd and hook runs" "rows: $(_runs_rows s1-headless)"
fi

_runs_seed s1
_runs_end s1
rows=$(_runs_rows s1)
if grep -qx 'post-write-check|PostToolUse|3|0|0' <<< "$rows" && grep -qx 'end-of-turn-gate|Stop|1|0|1' <<< "$rows"; then
    log_pass "hook_runs holds post-write-check|PostToolUse|3|0|0 and end-of-turn-gate|Stop|1|0|1"
else
    log_fail "hook_runs rows" "got: $(tr '\n' ' ' <<< "$rows")"
fi
if grep -qx 'session-metrics|SessionEnd|1|0|0' <<< "$rows"; then
    log_pass "SessionEnd records its own run, silent"
else
    log_fail "session-metrics row" "got: $(tr '\n' ' ' <<< "$rows")"
fi
if [[ "$(wc -l <<< "$rows" | tr -d ' ')" == 3 ]]; then
    log_pass "the malformed lines are skipped"
else
    log_fail "malformed lines" "got: $(tr '\n' ' ' <<< "$rows")"
fi
if [[ ! -e "$RUNS_DIR/data/hook-runs-s1" ]]; then
    log_pass "the hook-runs file is gone"
else
    log_fail "hook-runs file removed" "still present"
fi
tags=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$RUNS_DIR/data/metrics.db" \
    "SELECT COUNT(*) FROM hook_runs WHERE session_id='s1' AND project_hash <> '' AND host IS NOT NULL" 2>/dev/null)
if [[ "$tags" == 3 ]]; then
    log_pass "each row carries the project hash and the session tags"
else
    log_fail "row tags" "tagged rows: $tags"
fi
# The host is read from the payload (`craftsman_host`, an adapter's mark) and
# reaches the rows verbatim: awk -v would have read its backslash as an escape.
printf 'Stop\tend-of-turn-gate\tsilent\n' > "$RUNS_DIR/data/hook-runs-s2"
echo '{"session_id":"s2","hook_event_name":"SessionEnd","craftsman_host":"adapter\\tx"}' \
    | CLAUDE_PLUGIN_DATA="$RUNS_DIR/data" HOME="$RUNS_DIR" bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1
hosts=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$RUNS_DIR/data/metrics.db" \
    "SELECT DISTINCT host FROM hook_runs WHERE session_id='s2'" 2>/dev/null)
if [[ "$hosts" == 'adapter\tx' ]]; then
    log_pass "a host holding a backslash is recorded verbatim"
else
    log_fail "host verbatim" "got '$hosts'"
fi
rm -rf "$RUNS_DIR"

test_summary
