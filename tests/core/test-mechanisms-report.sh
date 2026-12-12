#!/usr/bin/env bash
# =============================================================================
# `craftsman-helper mechanisms`: which plugin mechanisms stayed silent (CR-443)
#
# The report lists every handler hooks.json declares, every skill, every agent
# and the instinct queue, with what the metrics database recorded for each over
# the period, and names the silent ones. The database is seeded through the
# real schema (metrics_init and instincts.py), never a hand-written copy.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

HELPER="$ROOT_DIR/bin/craftsman-helper"
DB="$CLAUDE_PLUGIN_DATA/metrics.db"

# seed_sql <sql> [params...]: a write through the project's parameterized helper.
seed_sql() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" "$DB" "$@" >/dev/null
}

seed_schema() {
    ( source "$ROOT_DIR/hooks/lib/metrics-db.sh" && metrics_init ) 2>/dev/null
    python3 -c 'import sqlite3, sys
sys.path.insert(0, sys.argv[2])
import instincts
sqlite3.connect(sys.argv[1]).executescript(instincts.SCHEMA)' "$DB" "$ROOT_DIR/hooks/lib"
}

seed_runs() { # <event> <handler> <runs> <spoke> <blocked> [age in days]
    seed_sql "INSERT INTO hook_runs (timestamp, project_hash, event, handler, runs, spoke, blocked) VALUES (datetime('now', ?), 'p1', ?, ?, ?, ?, ?)" \
        "-${6:-1} days" "$1" "$2" "$3" "$4" "$5"
}

seed_session() { # <skills json> <agents json>
    seed_sql "INSERT INTO sessions (timestamp, project_hash, skills_used, agents_spawned) VALUES (datetime('now', '-1 days'), 'p2', ?, ?)" "$1" "$2"
}

# The agent hooks are off unless something says `true` (CR-432), and a plugin
# option decides alone over the global file this suite does not isolate.
run_mechanisms() { # [args...]
    CLAUDE_PLUGIN_OPTION_AGENT_HOOKS="${AGENT_HOOKS:-true}" "$HELPER" mechanisms "$@" 2>&1
}

row_of() { # <report> <mechanism name>
    grep -E "^$2 " <<< "$1"
}

echo ""
echo "=== no database ==="

OUT=$(run_mechanisms)
RC=$?
if [[ "$RC" == 0 && "$OUT" == *"no metrics database at"* && ! -e "$DB" ]]; then
    log_pass "no database: says so, exits 0, creates nothing"
else
    log_fail "no database" "status $RC, output '$OUT'"
fi

echo ""
echo "=== the --days argument ==="

for bad in 0 abc 3651 -5; do
    OUT=$(run_mechanisms --days "$bad")
    RC=$?
    if [[ "$RC" == 2 && "$OUT" == *"Usage"* ]]; then
        log_pass "--days $bad: exit 2 with a usage line"
    else
        log_fail "--days $bad" "status $RC, output '$OUT'"
    fi
done

echo ""
echo "=== a seeded database ==="

seed_schema
seed_runs UserPromptSubmit bias-detector 5 2 0
seed_runs PreCompact pre-compact-save 4 0 0
seed_session '["craftsman:debug"]' '["architect", {"count": 2}]'
for rule in PHP001 PHP002 PHP003; do
    seed_sql "INSERT INTO instincts (project_hash, rule, status) VALUES ('p1', ?, 'candidate')" "$rule"
done

OUT=$(run_mechanisms)
RC=$?
[[ "$RC" == 0 ]] && log_pass "the report exits 0" || log_fail "report status" "got $RC"

expect_row() { # <name> <state>
    local row
    row=$(row_of "$OUT" "$1")
    if [[ "$row" == *"  $2" ]]; then
        log_pass "$1 reads '$2'"
    else
        log_fail "$1 row" "expected to end in '$2', got '$row'"
    fi
}
expect_row "bias-detector@UserPromptSubmit" "spoke"
expect_row "pre-compact-save@PreCompact" "ran, silent"
expect_row "agent-sentry-context@Stop" "never ran"
expect_row "craftsman:debug" "ran"
expect_row "craftsman:ci" "never ran"
expect_row "architect" "ran"

row=$(row_of "$OUT" "bias-detector@UserPromptSubmit")
if [[ "$row" =~ [[:space:]]5[[:space:]]+2[[:space:]]+0[[:space:]] ]]; then
    log_pass "the handler row carries runs 5, spoke 2, blocked 0"
else
    log_fail "handler figures" "got '$row'"
fi

queue=$(row_of "$OUT" "instinct-queue")
if [[ "$queue" == *"waiting 3"* && "$queue" == *"last decision never"* && "$queue" == *"  silent" ]]; then
    log_pass "the queue reads waiting 3, last decision never, silent"
else
    log_fail "queue row" "got '$queue'"
fi

silent=$(grep -A200 '^Silent: ' <<< "$OUT")
if grep -qx '  agent-sentry-context@Stop' <<< "$silent" && grep -qx '  craftsman:ci' <<< "$silent" \
    && grep -qx '  instinct-queue' <<< "$silent" && ! grep -q 'pre-compact-save@PreCompact' <<< "$silent"; then
    log_pass "Silent names agent-sentry-context@Stop, craftsman:ci and instinct-queue, not pre-compact-save@PreCompact"
else
    log_fail "Silent list" "got '$silent'"
fi

declared=$(jq -r '.hooks | to_entries[] | .key as $event | .value[].hooks[].command
    | capture("/hooks/(?<stem>[A-Za-z0-9_-]+)[.]sh") | "\(.stem)@\($event)"' "$ROOT_DIR/hooks/hooks.json" | sort -u | wc -l | tr -d ' ')
skills=$(find "$ROOT_DIR/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ')
agents=$(find "$ROOT_DIR/agents" -maxdepth 1 -name '*.md' | wc -l | tr -d ' ')
total=$(( declared + skills + agents + 1 ))
if grep -qE "^Silent: [0-9]+ of ${total} mechanisms" <<< "$OUT"; then
    log_pass "the denominator is every declared mechanism: $total"
else
    log_fail "Silent denominator" "expected of $total, got '$(grep '^Silent' <<< "$OUT")'"
fi
if grep -q "handler runs recorded since $(date -u -v-1d +%Y-%m-%d 2>/dev/null || date -u -d '1 day ago' +%Y-%m-%d)" <<< "$OUT"; then
    log_pass "the report states when handler recording starts"
else
    log_fail "recording start" "got '$(grep -i 'recorded' <<< "$OUT")'"
fi

echo ""
echo "=== a handler switched off by configuration (CR-457) ==="

OFF=$(AGENT_HOOKS=false run_mechanisms)
row=$(row_of "$OFF" "agent-sentry-context@Stop")
if [[ "$row" == *"  off by configuration" ]] && ! grep -A200 '^Silent: ' <<< "$OFF" | grep -qx '  agent-sentry-context@Stop'; then
    log_pass "agent hooks off: agent-sentry-context@Stop reads 'off by configuration', not under Silent"
else
    log_fail "agent hooks off" "row '$row', silent '$(grep -A200 '^Silent: ' <<< "$OFF")'"
fi
if grep -qE "^Silent: [0-9]+ of ${total} mechanisms" <<< "$OFF"; then
    log_pass "agent hooks off: every declared mechanism keeps its row"
else
    log_fail "agent hooks off denominator" "expected of $total, got '$(grep '^Silent' <<< "$OFF")'"
fi

SILENT=$(python3 "$ROOT_DIR/hooks/lib/mechanisms_report.py" "$DB" "$ROOT_DIR" 30 --silent)
if [[ "$SILENT" =~ ^[0-9]+$'\t'[0-9]+$ ]]; then
    log_pass "--silent prints two tab-separated integers"
else
    log_fail "--silent output" "got '$SILENT'"
fi

echo ""
echo "=== the period ==="

seed_runs Stop agent-final-review 1 0 0 40
expect_period() { # <days> <state>
    local row
    row=$(row_of "$(run_mechanisms --days "$1")" "agent-final-review@Stop")
    if [[ "$row" == *"  $2" ]]; then
        log_pass "--days $1: a run 40 days ago reads '$2'"
    else
        log_fail "--days $1" "got '$row'"
    fi
}
expect_period 30 "never ran"
expect_period 60 "ran, silent"

echo ""
echo "=== an empty database ==="

rm -f "$DB"
seed_schema
OUT=$(run_mechanisms)
if grep -q "no handler run recorded yet" <<< "$OUT"; then
    log_pass "with no hook_runs row the report says so"
else
    log_fail "no handler run yet" "got '$(head -5 <<< "$OUT")'"
fi

test_summary
