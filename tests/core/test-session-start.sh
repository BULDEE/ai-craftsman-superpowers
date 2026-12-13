#!/usr/bin/env bash
# =============================================================================
# Session Start Hook Tests
# Tests dependency checking and auto-setup gate.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

CLAUDE_PLUGIN_DATA=$(mktemp -d "/tmp/craftsman-session-tests.XXXXXX")
export CLAUDE_PLUGIN_DATA
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
FAKE_HOME=$(mktemp -d "/tmp/craftsman-fake-home.XXXXXX")

# Backup bridge files - session-start.sh overwrites them with test paths
_DB_BRIDGE="${HOME}/.claude/craftsman-metrics-db-path"
backup_home_bridges

echo ""
echo "=== Session Start Hook Tests ==="

# Test: Hook outputs valid JSON
START_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-session-home.XXXXXX")
result=$(echo '{}' | HOME="$START_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null)
exit_code=$?
if [[ "$exit_code" == "0" ]]; then
    log_pass "Session start exits 0"
else
    log_fail "Session start should exit 0" "got exit $exit_code"
fi

# Test: Output is valid JSON with systemMessage
if echo "$result" | jq -e '.systemMessage' >/dev/null 2>&1; then
    log_pass "Output contains systemMessage key"
else
    log_fail "Output should contain systemMessage" "got: $result"
fi

# Test: systemMessage contains Craftsman active
msg=$(echo "$result" | jq -r '.systemMessage' 2>/dev/null)
if [[ "$msg" == *"Craftsman active"* ]]; then
    log_pass "systemMessage contains 'Craftsman active'"
else
    log_fail "systemMessage should contain 'Craftsman active'" "got: $msg"
fi

# Test: the healthcheck in the banner agrees with the packs the same banner
# says it loaded (CR-301). The packs loaded inside a command substitution, so
# the healthcheck that ran afterwards in the parent shell found none and the
# banner read "PACKS:ai-ml,...,symfony" and "packs: none loaded" side by side.
assert_contains "the banner names the packs it loaded" "$msg" "PACKS:[a-z-]*,"
assert_not_contains "the healthcheck sees the packs the banner loaded" "$msg" "packs: none loaded"

# Test: Dependency check - all deps present means no warning
if command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && command -v sqlite3 >/dev/null 2>&1; then
    if [[ "$msg" != *"MISSING"* ]]; then
        log_pass "No dependency warning when all deps present"
    else
        log_fail "Should not warn when all deps present" "got: $msg"
    fi
fi

# Test: metrics DB bridge points at the slug-aware path, not the bare fallback.
# Skills query through the Bash tool, where CLAUDE_PLUGIN_DATA does not exist:
# without this bridge they read a database no hook has written to since the
# plugin slug changed, and report a silent instrumentation outage.
#
# Run under a private HOME. ~/.claude/craftsman-metrics-db-path is one file for
# the whole machine, so reading the real one asserted a property of whatever
# session wrote it last: a live editor session overwriting it between this
# hook call and this read failed the suite for a reason that had nothing to do
# with the code, and it reproduced only under concurrency.
BRIDGE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-bridge.XXXXXX")
mkdir -p "$BRIDGE_HOME/.claude"
echo '{}' | HOME="$BRIDGE_HOME" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1
_OWN_BRIDGE="${BRIDGE_HOME}/.claude/craftsman-metrics-db-path"

if [[ -f "$_OWN_BRIDGE" ]]; then
    bridged_db=$(cat "$_OWN_BRIDGE")
    if [[ "$bridged_db" == "${CLAUDE_PLUGIN_DATA}/metrics.db" ]]; then
        log_pass "Metrics DB bridge resolves CLAUDE_PLUGIN_DATA"
    else
        log_fail "Metrics DB bridge should point at \${CLAUDE_PLUGIN_DATA}/metrics.db" "got: $bridged_db"
    fi
else
    log_fail "Session start should write ~/.claude/craftsman-metrics-db-path" "file missing"
fi
rm -rf "$BRIDGE_HOME"

# Red team D9: four bridges duplicated craftsman-helper subcommands and had no
# reader. A session start removes the copies an earlier version left, and
# keeps writing the two bridges that skills do read.
STALE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-stale.XXXXXX")
mkdir -p "$STALE_HOME/.claude"
for stale in set-verified knowledge dashboard conventions; do printf '#!/bin/sh\n' > "$STALE_HOME/.claude/craftsman-${stale}.sh"; done
echo '{}' | HOME="$STALE_HOME" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1
left=$(ls "$STALE_HOME/.claude" | grep -E 'craftsman-(set-verified|knowledge|dashboard|conventions)\.sh' | tr '\n' ' ')
if [[ -z "$left" && -x "$STALE_HOME/.claude/craftsman-codemap.sh" && -x "$STALE_HOME/.claude/craftsman-instincts.sh" ]]; then
    log_pass "stale duplicate bridges are removed, the codemap and instincts bridges stay"
else
    log_fail "bridge cleanup" "left: ${left:-none}, codemap: $([[ -x "$STALE_HOME/.claude/craftsman-codemap.sh" ]] && echo yes || echo no)"
fi
rm -rf "$STALE_HOME"

# Ponytail gap CG-7: the doctrine asks for a residual-risk line on a turn that
# wrote code, in the model's channel.
RISK_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-risk.XXXXXX"); mkdir -p "$RISK_HOME/.claude"
risk_ctx=$(echo '{}' | HOME="$RISK_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$risk_ctx" == *"Not checked:"*"Risk:"* ]]; then
    log_pass "the session doctrine asks a writing turn for a Not checked / Risk line"
else
    log_fail "residual-risk line" "absent from additionalContext"
fi
rm -rf "$RISK_HOME"

# CR-353: the session context says how to write, from one source, and no
# budget cut removes it.
source "$ROOT_DIR/hooks/lib/doctrine-ladder.sh"
LADDER=$(doctrine_ladder)
LADDER_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-ladder.XXXXXX"); mkdir -p "$LADDER_HOME/.claude"
ladder_ctx=$(echo '{}' | HOME="$LADDER_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ -n "$LADDER" && "$ladder_ctx" == *"$LADDER"* && ${#LADDER} -le 700 ]]; then
    log_pass "the session context carries the write ladder verbatim (${#LADDER} chars)"
else
    log_fail "write ladder" "absent, altered, or over 700 chars (${#LADDER})"
fi
if [[ "$LADDER" == *"Smaller never means weaker"*"Value Objects"* && "$LADDER" != *[Ll]azy* && "$LADDER" != *"type conversion"* ]]; then
    log_pass "the ladder protects Value Objects and carries no lazy framing"
else
    log_fail "ladder doctrine" "guard sentence missing, or a banned phrase is present"
fi
ladder_sys=$(echo '{}' | HOME="$LADDER_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null | jq -r '.systemMessage // empty')
if [[ -n "$ladder_sys" && "$ladder_sys" != *"How to write here"* ]]; then
    log_pass "the ladder reaches the model, not the user's terminal"
else
    log_fail "ladder channel" "the ladder is in systemMessage"
fi
printf 'context_budget:\n  session_start_max_chars: 600\n' > "$LADDER_HOME/.claude/.craft-config.yml"
tight_ctx=$(echo '{}' | HOME="$LADDER_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty')
if [[ "$tight_ctx" == *"$LADDER"* && "$tight_ctx" != *"CRAFTSMAN COMMANDS"* ]]; then
    log_pass "under a 600-char budget the menu goes and the ladder stays whole"
else
    log_fail "ladder under budget" "ladder cut, or the menu survived a budget smaller than the head"
fi
# CR-361: the schema promises that 0 disables the injection entirely. A budget
# of 0 still injected the status line (1,247 bytes measured): the model gets
# nothing, the user's terminal still shows the status.
printf 'context_budget:\n  session_start_max_chars: 0\n' > "$LADDER_HOME/.claude/.craft-config.yml"
zero_out=$(echo '{}' | HOME="$LADDER_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null)
zero_ctx=$(printf '%s' "$zero_out" | jq -r '.hookSpecificOutput.additionalContext // empty')
zero_sys=$(printf '%s' "$zero_out" | jq -r '.systemMessage // empty')
if [[ -z "$zero_ctx" && -n "$zero_sys" ]]; then
    log_pass "a budget of 0 injects nothing into the model, the terminal keeps the status"
else
    log_fail "zero budget" "additionalContext is ${#zero_ctx} chars, systemMessage ${#zero_sys}"
fi
rm -rf "$LADDER_HOME"

# CR-353: with the menu folded, behavior outweighs the menu. Measured against
# the menu and not the whole context: the status line grows with the
# machine's healthcheck (2,372 characters on a CI runner, 1,946 locally).
# The floor was 45 before CR-437 moved design, refactor and spec into the
# invocable table, where each keeps its trigger line: 49 percent with a
# 796-character menu before, 44 percent with 960 after, so the floor is 44.
SHARE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-share.XXXXXX"); mkdir -p "$SHARE_HOME/.claude"
share_ctx=$(echo '{}' | HOME="$SHARE_HOME" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty')
risk_text=$(printf '%s' "$share_ctx" | grep -o 'A turn that wrote code ends with one line: [^|]*')
menu_text="${share_ctx#*CRAFTSMAN COMMANDS}"
share=$(( (${#LADDER} + ${#risk_text}) * 100 / (${#LADDER} + ${#risk_text} + ${#menu_text} + 1) ))
if [[ -n "$risk_text" && "$share_ctx" == *"CRAFTSMAN COMMANDS"* && "$share" -ge 44 ]]; then
    log_pass "behavior is ${share} percent of behavior plus menu (menu ${#menu_text} chars)"
else
    log_fail "behavioral share" "${share} percent, menu ${#menu_text} chars"
fi
rm -rf "$SHARE_HOME"

# Test: the reporting skills read the bridge instead of hardcoding the fallback.
# The fallback path may still appear, but only as the `|| echo` arm of a bridge
# read: any line naming it without also naming the bridge is a hardcoded query.
# Matching on `sqlite3 <path>` alone is not enough, the original defect assigned
# the path to a variable first (`DB=~/...; sqlite3 "$DB"`).
hardcoded=$(grep -n 'plugins/data/craftsman/metrics\.db' \
    "$ROOT_DIR/skills/metrics/SKILL.md" "$ROOT_DIR/skills/debug/SKILL.md" 2>/dev/null \
    | grep -v 'craftsman-metrics-db-path')
if [[ -z "$hardcoded" ]]; then
    log_pass "Skills query the bridged DB path"
else
    log_fail "Skills must not query the bare fallback DB" "hardcoded at: $hardcoded"
fi

# Test: every SQL the reporting skills run is valid against the real schema.
# Step 7 selected agent_invocations and team_type, columns the sessions table
# never had: the query failed on every run and its `|| echo` arm announced an
# absence of activity, turning a schema error into a plausible-looking report.
SCHEMA_DB="${CLAUDE_PLUGIN_DATA}/schema-probe.db"
rm -f "$SCHEMA_DB"
(
    export METRICS_DB_DIR="$CLAUDE_PLUGIN_DATA"
    export METRICS_DB="$SCHEMA_DB"
    source "$ROOT_DIR/hooks/lib/metrics-db.sh"
    METRICS_DB="$SCHEMA_DB"
    metrics_init
) >/dev/null 2>&1

sql_errors=""
while IFS= read -r query; do
    err=$(sqlite3 "$SCHEMA_DB" "$query" 2>&1 >/dev/null)
    [[ -n "$err" ]] && sql_errors+="${err}; "
done < <(grep -ho '"SELECT [^"]*"' "$ROOT_DIR/skills/metrics/SKILL.md" "$ROOT_DIR/skills/debug/SKILL.md" 2>/dev/null | tr -d '"')

if [[ -z "$sql_errors" ]]; then
    log_pass "Skill queries are valid against the metrics schema"
else
    log_fail "Skill queries must match the schema" "$sql_errors"
fi

# Test: a correction outcome a skill names is one the table can hold. A value
# outside the CHECK constraint is not an SQL error, it is a count of zero: the
# score step counted action='fix' and its bonus never moved (review of main
# eb54d13, delivery D3). The persisted value is `fixed`.
allowed_actions=$(sqlite3 "$SCHEMA_DB" "SELECT sql FROM sqlite_master WHERE name='corrections';" 2>/dev/null | grep -oE "action IN \([^)]*\)" | grep -oE "'[a-z_]+'")
unknown_actions=$(grep -rhoE "action ?= ?'[A-Za-z_]+'" "$ROOT_DIR/skills" --include=SKILL.md 2>/dev/null | grep -oE "'[A-Za-z_]+'" \
    | grep -vxF -e "${allowed_actions:-none}" | tr '\n' ' ')
if [[ -n "$allowed_actions" && -z "$unknown_actions" ]]; then
    log_pass "Skills name only correction outcomes the schema accepts"
else
    log_fail "Skills name a correction outcome the table refuses" "unknown: ${unknown_actions:-none}; schema: ${allowed_actions:-unreadable}"
fi
rm -f "$SCHEMA_DB"

# Test: Auto-setup gate warns when no config
ORIGINAL_HOME="$HOME"
export HOME="$FAKE_HOME"
mkdir -p "$HOME/.claude"
result2=$(echo '{}' | bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null)
msg2=$(echo "$result2" | jq -r '.systemMessage' 2>/dev/null)
if [[ "$msg2" == *"/craftsman:setup"* ]]; then
    log_pass "Auto-setup gate warns when no .craft-config.yml"
else
    log_fail "Should warn about missing config" "got: $msg2"
fi
export HOME="$ORIGINAL_HOME"

# Restore bridge files
restore_home_bridges

# Cleanup
# --- A verification subprocess is not a session ------------------------------
#
# `claude -p` from haiku-verify.sh fires SessionStart too: this hook then
# rewrote session-start-ts and deleted session-writes and session-violations,
# so the real session's duration and write count restarted at every Haiku
# verification. The recursion guard the verifier sets is the signal.
HEADLESS_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-headless-start.XXXXXX")
mkdir -p "$HEADLESS_HOME/data" "$HEADLESS_HOME/.claude"
printf '1700000000' > "$HEADLESS_HOME/data/session-start-ts"
printf '3' > "$HEADLESS_HOME/data/session-writes"
headless_out=$(echo '{}' | CRAFTSMAN_HEADLESS_VERIFY=1 HOME="$HEADLESS_HOME" CLAUDE_PLUGIN_DATA="$HEADLESS_HOME/data" \
    bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null)
if [[ "$(cat "$HEADLESS_HOME/data/session-start-ts")" == "1700000000" && "$(cat "$HEADLESS_HOME/data/session-writes" 2>/dev/null)" == "3" ]]; then
    log_pass "a SessionStart fired by the verification subprocess leaves the real session's counters alone"
else
    log_fail "a SessionStart fired by the verification subprocess leaves the real session's counters alone" \
        "start-ts=$(cat "$HEADLESS_HOME/data/session-start-ts" 2>/dev/null) writes=$(cat "$HEADLESS_HOME/data/session-writes" 2>/dev/null)"
fi
if [[ -z "$headless_out" ]]; then
    log_pass "and injects nothing into the subprocess"
else
    log_fail "and injects nothing into the subprocess" "output: ${headless_out:0:80}"
fi
rm -rf "$HEADLESS_HOME"

# --- Skills approved at the old depth are named, not silently unloaded --------
LEGACY_SKILLS=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-legacy-skills.XXXXXX")
mkdir -p "$LEGACY_SKILLS/.claude/skills/craftsman-learned/learned-php001" "$LEGACY_SKILLS/data" "$LEGACY_SKILLS/.claude"
printf -- '---\nname: learned-php001\n---\n' > "$LEGACY_SKILLS/.claude/skills/craftsman-learned/learned-php001/SKILL.md"
legacy_out=$( cd "$LEGACY_SKILLS" && echo '{}' | HOME="$LEGACY_SKILLS" CLAUDE_PLUGIN_DATA="$LEGACY_SKILLS/data" \
    bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null )
if echo "$legacy_out" | grep -q "1 learned skill(s) at a depth Claude Code does not load"; then
    log_pass "a learned skill approved at the old depth is reported at SessionStart, with the move to make"
else
    log_fail "a learned skill approved at the old depth is reported at SessionStart" "output lacks the notice"
fi
rm -rf "$LEGACY_SKILLS"

# --- The wrapper hashes the project the hooks hash ----------------------------
#
# ~/.claude/craftsman-instincts.sh hashed $PWD; the hooks hash the git
# toplevel's physical path (metrics_project_hash). From a subdirectory, or
# through a symlinked path, /craftsman:metrics answered "no instincts" while
# SessionStart announced candidates, and `approve` could not find the id.
WRAP_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-wrapper-hash.XXXXXX")
mkdir -p "$WRAP_HOME/.claude" "$WRAP_HOME/repo/src/Domain" "$WRAP_HOME/data"
( cd "$WRAP_HOME/repo" && git init -q ) >/dev/null 2>&1
( cd "$WRAP_HOME/repo" && echo '{}' | HOME="$WRAP_HOME" CLAUDE_PLUGIN_DATA="$WRAP_HOME/data" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1 )
HOOK_HASH=$( cd "$WRAP_HOME/repo/src/Domain" && bash -c "source '$ROOT_DIR/hooks/lib/metrics-db.sh'; metrics_project_hash" )
WRAP_HASH=$( cd "$WRAP_HOME/repo/src/Domain" && HOME="$WRAP_HOME" CLAUDE_PLUGIN_DATA="$WRAP_HOME/data" bash -c '
    sed -n "s/^PROJECT_HASH=//p" "$HOME/.claude/craftsman-instincts.sh" >/dev/null
    # run the wrapper with a command that prints the hash it resolved
    CRAFTSMAN_PRINT_PROJECT_HASH=1 bash "$HOME/.claude/craftsman-instincts.sh" candidates 2>/dev/null' )
if [[ -n "$HOOK_HASH" && "$WRAP_HASH" == "$HOOK_HASH" ]]; then
    log_pass "the instincts wrapper resolves the same project hash as the hooks from a subdirectory"
else
    log_fail "the instincts wrapper resolves the same project hash as the hooks from a subdirectory" "hook=$HOOK_HASH wrapper=$WRAP_HASH"
fi
rm -rf "$WRAP_HOME"

# --- The wrapper builds the rule registry before it approves ------------------
#
# /craftsman:metrics approves through ~/.claude/craftsman-instincts.sh, which ran
# instincts.py with no CRAFTSMAN_RULE_REGISTRY: the skill it wrote said "See the
# TS001 rule definition" while craftsman-helper wrote the rule's wording (CR-379).
check_wrapper_approves_with_wording() {
    local home bridge metrics_db hash instinct_id skill
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-wrapper-wording.XXXXXX")
    mkdir -p "$home/.claude" "$home/repo" "$home/data"
    ( cd "$home/repo" && git init -q ) >/dev/null 2>&1
    ( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1 )
    bridge="$home/.claude/craftsman-instincts.sh"
    metrics_db=$(sed -n 's/^DB="\(.*\)"$/\1/p' "$bridge")
    hash=$( cd "$home/repo" && HOME="$home" CRAFTSMAN_PRINT_PROJECT_HASH=1 bash "$bridge" candidates 2>/dev/null )
    sqlite3 "$metrics_db" "INSERT INTO corrections (project_hash, rule, file_pattern, file_path, action, context) VALUES
      ('$hash','TS001','src/a/**','src/a/a.ts','fixed',''),
      ('$hash','TS001','src/b/**','src/b/b.ts','fixed',''),
      ('$hash','TS001','src/c/**','src/c/c.ts','fixed','');"
    ( cd "$home/repo" && HOME="$home" env -u CRAFTSMAN_RULE_REGISTRY bash "$bridge" candidates >/dev/null 2>&1 )
    instinct_id=$(sqlite3 "$metrics_db" "SELECT id FROM instincts WHERE rule='TS001' AND project_hash='$hash';")
    ( cd "$home/repo" && HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" env -u CRAFTSMAN_RULE_REGISTRY \
        bash "$bridge" approve "$instinct_id" "$home/repo/.claude/skills" >/dev/null 2>&1 )
    skill="$home/repo/.claude/skills/learned-ts001-no-any-use-a-precise-type-or-unknown/SKILL.md"
    if grep -qx "TS001: no any - use a precise type or unknown." "$skill" 2>/dev/null \
        && ! grep -q "See the TS001 rule definition" "$skill"; then
        log_pass "a skill approved through the wrapper, with no registry in the environment, carries the rule's wording"
    else
        log_fail "the wrapper approves with the rule's wording" "id=$instinct_id $(sed -n '/^## Pattern/,/^## Evidence/p' "$skill" 2>&1 | tr '\n' '|')"
    fi
    rm -rf "$home"
}
check_wrapper_approves_with_wording

# --- The instinct line names stale candidates (#45) ----------------------------
#
# The line carried a count and nothing else, so a backlog ignored for six weeks
# read like a candidate found today. Past 14 days it names the stale ones, the
# oldest wait and both ways out. Fresh candidates keep the line as it was.
# instinct_fixture <home> <rule>...: a repo, a first SessionStart, and each rule
# fixed in three files and recorded as a candidate through the bridge. Sets
# INSTINCT_DB and INSTINCT_HASH.
instinct_fixture() {
    local home="$1" rule
    shift
    mkdir -p "$home/.claude" "$home/repo" "$home/data"
    ( cd "$home/repo" && git init -q ) >/dev/null 2>&1
    ( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1 )
    INSTINCT_DB=$(sed -n 's/^DB="\(.*\)"$/\1/p' "$home/.claude/craftsman-instincts.sh")
    INSTINCT_HASH=$( cd "$home/repo" && HOME="$home" CRAFTSMAN_PRINT_PROJECT_HASH=1 bash "$home/.claude/craftsman-instincts.sh" candidates 2>/dev/null )
    for rule in "$@"; do
        sqlite3 "$INSTINCT_DB" "INSERT INTO corrections (project_hash, rule, file_pattern, file_path, action, context) VALUES
          ('$INSTINCT_HASH','$rule','src/a/**','src/a/$rule.ts','fixed',''),
          ('$INSTINCT_HASH','$rule','src/b/**','src/b/$rule.ts','fixed',''),
          ('$INSTINCT_HASH','$rule','src/c/**','src/c/$rule.ts','fixed','');"
    done
    ( cd "$home/repo" && HOME="$home" bash "$home/.claude/craftsman-instincts.sh" candidates >/dev/null 2>&1 )
}

instinct_banner() {
    ( cd "$1/repo" && echo '{}' | HOME="$1" CLAUDE_PLUGIN_DATA="$1/data" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null ) \
        | jq -r '.systemMessage // empty'
}

check_instinct_line_fresh() {
    local home msg
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-instinct-fresh.XXXXXX")
    instinct_fixture "$home" TS001 PHP001
    msg=$(instinct_banner "$home")
    assert_contains "fresh candidates keep the instinct line unchanged" "$msg" \
        "Instincts: 2 candidate(s) pending review - the user can run /craftsman:metrics"
    assert_not_contains "and do not call anything stale" "$msg" "stale"
    rm -rf "$home"
}
check_instinct_line_fresh

check_instinct_line_stale() {
    local home msg
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-instinct-stale.XXXXXX")
    instinct_fixture "$home" TS001
    sqlite3 "$INSTINCT_DB" "UPDATE instincts SET candidate_since = datetime('now', '-20 days') WHERE rule = 'TS001';"
    msg=$(instinct_banner "$home")
    assert_contains "a candidate waiting 20 days is named stale with its wait" "$msg" \
        "Instincts: 1 candidate(s) pending review, 1 stale (oldest waiting 20 days)"
    assert_contains "the stale line names the review" "$msg" "/craftsman:metrics"
    assert_contains "and the one command that rejects the stale ones" "$msg" \
        "bash ~/.claude/craftsman-instincts.sh reject-stale"
    rm -rf "$home"
}
check_instinct_line_stale

check_wrapper_reject_stale() {
    local home out instinct_id status
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-instinct-reject.XXXXXX")
    instinct_fixture "$home" TS001
    sqlite3 "$INSTINCT_DB" "UPDATE instincts SET candidate_since = datetime('now', '-20 days') WHERE rule = 'TS001';"
    instinct_id=$(sqlite3 "$INSTINCT_DB" "SELECT id FROM instincts WHERE rule = 'TS001' AND project_hash = '$INSTINCT_HASH';")
    out=$( cd "$home/repo" && HOME="$home" bash "$home/.claude/craftsman-instincts.sh" reject-stale 2>&1 )
    status=$(sqlite3 "$INSTINCT_DB" "SELECT status FROM instincts WHERE id = '$instinct_id';")
    if [[ -n "$instinct_id" && "$status" == "rejected" && "$out" == "rejected: #$instinct_id TS001 (no any - use a precise type or unknown)" ]]; then
        log_pass "reject-stale through the wrapper rejects the repository's stale candidate and names it"
    else
        log_fail "reject-stale through the wrapper" "id=$instinct_id status=$status out=$out"
    fi
    rm -rf "$home"
}
check_wrapper_reject_stale

# --- Approved instincts reach the session context (CR-475) --------------------
#
# The learning loop ended at a human approval no session ever saw: SessionStart
# counted pending candidates and said nothing of what the user had approved.
# Each live approved instinct is now one line of the context, in its rule's
# words, in the head the budget cut never reaches.

# approved_context <home> [extra env...]: SessionStart's additionalContext.
approved_context() {
    local home="$1"
    shift
    ( cd "$home/repo" && echo '{}' | env HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" "$@" \
        bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null ) \
        | jq -r '.hookSpecificOutput.additionalContext // empty'
}

# approve_row <project hash> <rule> <reviewed_at> [status]
approve_row() {
    sqlite3 "$INSTINCT_DB" "INSERT INTO instincts (project_hash, rule, status, reviewed_at)
                            VALUES ('$1', '$2', '${4:-approved}', '$3');"
}

# learned_skill <skills dir> <name>: a learned skill on disk.
learned_skill() {
    mkdir -p "$1/$2" && printf -- '---\nname: %s\n---\n' "$2" > "$1/$2/SKILL.md"
}

TS001_SKILL=learned-ts001-no-any-use-a-precise-type-or-unknown

check_approved_instinct_listed() {
    local home ctx
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-listed.XXXXXX")
    instinct_fixture "$home"
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    learned_skill "$home/repo/.claude/skills" "$TS001_SKILL"
    ctx=$(approved_context "$home")
    assert_contains "an approved instinct of the project is in the context, in its rule's words" "$ctx" \
        "Learned, approved 2026-12-10: TS001, no any - use a precise type or unknown"
    rm -rf "$home"
}
check_approved_instinct_listed

check_unlisted_instincts_absent() {
    local home ctx learned
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-absent.XXXXXX")
    # TS003 through the fixture: a candidate with no evidence is withdrawn by
    # SessionStart's own refresh before the lookup runs.
    instinct_fixture "$home" TS003
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    approve_row "$INSTINCT_HASH" PHP001 '2026-12-09 09:30:00' rejected
    approve_row otherhash NEST001 '2026-12-09 09:30:00'
    approve_row otherhash PARAM001 '2026-12-09 09:30:00'
    learned_skill "$home/repo/.claude/skills" "$TS001_SKILL"
    learned_skill "$home/repo/.claude/skills" learned-ts003
    learned_skill "$home/repo/.claude/skills" learned-php001
    learned_skill "$home/other/.claude/skills" learned-nest001
    # Another project's approval whose skill sits here too (a copied
    # .claude/skills): only this project's approval lists it.
    learned_skill "$home/repo/.claude/skills" learned-param001
    ctx=$(approved_context "$home")
    learned=$(printf '%s\n' "$ctx" | grep '^Learned')
    assert_contains "the listed instinct is there" "$learned" "TS001"
    assert_not_contains "a candidate is not listed" "$learned" "TS003"
    assert_not_contains "a rejected instinct is not listed" "$learned" "PHP001"
    assert_not_contains "another project's approval is not listed" "$learned" "NEST001"
    assert_not_contains "another project's approval is not listed, even with a skill here" "$learned" "PARAM001"
    rm -rf "$home"
}
check_unlisted_instincts_absent

check_deleted_skill_retires_instinct() {
    local home ctx learned
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-retired.XXXXXX")
    instinct_fixture "$home"
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    approve_row "$INSTINCT_HASH" TS003 '2026-12-09 09:30:00'
    learned_skill "$home/repo/.claude/skills" learned-ts003
    ctx=$(approved_context "$home")
    learned=$(printf '%s\n' "$ctx" | grep '^Learned')
    assert_contains "a live approved instinct is listed" "$learned" "TS003"
    assert_not_contains "an approved instinct whose skill was deleted is retired" "$learned" "TS001"
    rm -rf "$home"
}
check_deleted_skill_retires_instinct

check_global_instinct_in_any_project() {
    local home ctx
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-global.XXXXXX")
    instinct_fixture "$home"
    approve_row projecta PY001 '2026-12-08 09:30:00'
    approve_row projectb PY001 '2026-12-10 09:30:00'
    learned_skill "$home/.claude/skills" learned-global-py001
    ctx=$(approved_context "$home")
    assert_contains "a promoted instinct is listed in a project that never approved it" "$ctx" \
        "^Learned (global), approved 2026-12-10: PY001"
    rm -rf "$home"
}
check_global_instinct_in_any_project

check_approved_instincts_capped() {
    local home ctx learned day rule dates more
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-cap.XXXXXX")
    instinct_fixture "$home"
    day=1
    for rule in TS001 TS002 TS003 PHP001 PHP002 PY002 GO001; do
        approve_row "$INSTINCT_HASH" "$rule" "2026-12-0${day} 09:30:00"
        learned_skill "$home/repo/.claude/skills" "learned-$(printf '%s' "$rule" | tr '[:upper:]' '[:lower:]')"
        day=$((day + 1))
    done
    ctx=$(approved_context "$home")
    learned=$(printf '%s\n' "$ctx" | grep -E '^Learned(, | \(global\), )approved')
    dates=$(printf '%s\n' "$learned" | grep -oE '2026-12-0[0-9]' | tr '\n' ' ')
    more=$(printf '%s\n' "$ctx" | grep -A1 -F "$(printf '%s\n' "$learned" | tail -1)" | tail -1)
    if [[ "$(printf '%s\n' "$learned" | grep -c .)" == 5 && "$dates" == "2026-12-07 2026-12-06 2026-12-05 2026-12-04 2026-12-03 " \
        && "$more" == "Learned: 2 more approved instinct(s) not listed - the user can run /craftsman:metrics to see them." ]]; then
        log_pass "seven approved instincts give the five newest, then the count left out"
    else
        log_fail "approved instincts capped at five" "dates=$dates more=$more"
    fi
    rm -rf "$home"
}
check_approved_instincts_capped

check_approved_instincts_survive_budget() {
    local home ctx
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-budget.XXXXXX")
    instinct_fixture "$home"
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    learned_skill "$home/repo/.claude/skills" "$TS001_SKILL"
    printf 'context_budget:\n  session_start_max_chars: 600\n' > "$home/.claude/.craft-config.yml"
    ctx=$(approved_context "$home")
    if [[ "$ctx" == *"Learned, approved 2026-12-10: TS001"* && "$ctx" == *"$LADDER"* && "$ctx" != *"CRAFTSMAN COMMANDS"* ]]; then
        log_pass "under a 600-char budget the menu goes and the approved instinct and the ladder stay"
    else
        log_fail "approved instinct under budget" "instinct or ladder cut, or the menu survived"
    fi
    rm -rf "$home"
}
check_approved_instincts_survive_budget

# A python3 wrapper that records every call, so the test sees whether the
# hook asked for the lines, not only that none came back.
check_no_database_unchanged() {
    local home out rc real
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-nodb.XXXXXX")
    mkdir -p "$home/.claude" "$home/repo" "$home/data" "$home/bin"
    ( cd "$home/repo" && git init -q ) >/dev/null 2>&1
    real=$(command -v python3)
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/calls"\nexec "%s" "$@"\n' "$home" "$real" > "$home/bin/python3"
    chmod +x "$home/bin/python3"
    chmod 500 "$home/data"
    out=$( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" PATH="$home/bin:$PATH" \
        bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null ); rc=$?
    chmod 700 "$home/data"
    if [[ "$rc" == 0 && ! -e "$home/data/metrics.db" ]] && jq -e . >/dev/null 2>&1 <<< "$out" \
        && ! grep -q '^Learned' <<< "$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$out")" \
        && ! grep -q 'approved-lines' "$home/calls" 2>/dev/null; then
        log_pass "with no database SessionStart exits 0, prints JSON and never asks for approved instincts"
    else
        log_fail "no database" "rc=$rc db=$(ls "$home/data") calls=$(grep -c approved-lines "$home/calls" 2>/dev/null)"
    fi
    rm -rf "$home"
}
check_no_database_unchanged

# Two broken python3: one that never starts (a version manager's stand-in,
# CR-473) and one that writes half a result then fails on this call alone.
check_broken_python_unchanged() {
    local home out rc ctx real
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-nopy.XXXXXX")
    instinct_fixture "$home"
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    learned_skill "$home/repo/.claude/skills" "$TS001_SKILL"
    mkdir -p "$home/bin" "$home/crash"
    printf '#!/bin/sh\nexit 127\n' > "$home/bin/python3"
    real=$(command -v python3)
    printf '#!/bin/sh\ncase "$*" in *approved-lines*) echo "Learned, approved 2026-12-10: HALF001"; exit 1;; esac\nexec "%s" "$@"\n' \
        "$real" > "$home/crash/python3"
    chmod +x "$home/bin/python3" "$home/crash/python3"
    out=$( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" PATH="$home/bin:$PATH" \
        bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null ); rc=$?
    ctx=$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$out" 2>/dev/null)
    if [[ "$rc" == 0 ]] && jq -e . >/dev/null 2>&1 <<< "$out" && ! grep -q '^Learned' <<< "$ctx"; then
        log_pass "a python3 that does not start leaves SessionStart as it was, exit 0 and JSON"
    else
        log_fail "python3 that does not start" "rc=$rc out=${out:0:200}"
    fi
    out=$( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" PATH="$home/crash:$PATH" \
        bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null ); rc=$?
    ctx=$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$out" 2>/dev/null)
    if [[ "$rc" == 0 ]] && jq -e . >/dev/null 2>&1 <<< "$out" && ! grep -q '^Learned' <<< "$ctx"; then
        log_pass "approved-lines failing after a partial output leaves no Learned line"
    else
        log_fail "approved-lines failing after a partial output" "rc=$rc ctx has: $(grep '^Learned' <<< "$ctx")"
    fi
    rm -rf "$home"
}
check_broken_python_unchanged

check_zero_budget_still_off() {
    local home out
    home=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-approved-zero.XXXXXX")
    instinct_fixture "$home"
    approve_row "$INSTINCT_HASH" TS001 '2026-12-10 09:30:00'
    learned_skill "$home/repo/.claude/skills" "$TS001_SKILL"
    printf 'context_budget:\n  session_start_max_chars: 0\n' > "$home/.claude/.craft-config.yml"
    out=$( cd "$home/repo" && echo '{}' | HOME="$home" CLAUDE_PLUGIN_DATA="$home/data" bash "$ROOT_DIR/hooks/session-start.sh" 2>/dev/null )
    if [[ -z "$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$out")" \
        && -n "$(jq -r '.systemMessage // empty' <<< "$out")" ]]; then
        log_pass "a budget of 0 still injects nothing, approved instincts included"
    else
        log_fail "zero budget with an approved instinct" "out=${out:0:200}"
    fi
    rm -rf "$home"
}
check_zero_budget_still_off

# Test: an event Claude Code does not have, declared in hooks.json, is named in
# the banner, sorted and comma-joined; the shipped hooks.json names none. The
# hook reads hooks.json beside itself, so it runs here from a directory of
# links to the real hooks with one altered hooks.json.
check_unknown_hook_events() {
    local schema_root out
    schema_root=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-schema-root.XXXXXX")
    mkdir -p "$schema_root/hooks"
    ln -s "$ROOT_DIR"/hooks/* "$schema_root/hooks/"
    rm -f "$schema_root/hooks/hooks.json"
    jq '.hooks.ZetaEvent = [] | .hooks.AlphaEvent = []' "$ROOT_DIR/hooks/hooks.json" > "$schema_root/hooks/hooks.json"
    out=$(echo '{}' | HOME="$START_HOME" bash "$schema_root/hooks/session-start.sh" 2>/dev/null | jq -r '.systemMessage')
    rm -rf "$schema_root"
    assert_contains "unknown hook events are named, sorted" "$out" "unsupported events: AlphaEvent,ZetaEvent."
    assert_not_contains "the shipped hooks.json declares no unknown event" "$result" "SCHEMA WARNING"
}
check_unknown_hook_events

# Test: SessionStart also fires after a compaction, with the same session id.
# The session goes on, so its start time and its write and violation tallies
# survive; a session that starts restarts them (CR-296).
check_compaction_keeps_session_tallies() {
    local id=compact-keeps-tallies started writes violations
    _session_start_as() {
        printf '{"session_id":"%s","source":"%s"}' "$id" "$1" \
            | HOME="$START_HOME" bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1
    }
    _session_start_as startup
    printf '1000' > "$CLAUDE_PLUGIN_DATA/session-start-ts-$id"
    printf 'a.php\nb.php\n' > "$CLAUDE_PLUGIN_DATA/session-writes-$id"
    printf 'blocked\n' > "$CLAUDE_PLUGIN_DATA/session-violations-$id"
    # Older than the sweep's age limit: a session that lives a week keeps it.
    touch -t 202001010000 "$CLAUDE_PLUGIN_DATA/session-start-ts-$id"
    _session_start_as compact
    started=$(cat "$CLAUDE_PLUGIN_DATA/session-start-ts-$id" 2>/dev/null)
    writes=$(wc -l < "$CLAUDE_PLUGIN_DATA/session-writes-$id" 2>/dev/null | tr -d ' ')
    violations=$(cat "$CLAUDE_PLUGIN_DATA/session-violations-$id" 2>/dev/null)
    assert_contains "a compaction keeps the session start time" "start=$started" "start=1000"
    assert_contains "a compaction keeps the session writes" "writes=$writes" "writes=2"
    assert_contains "a compaction keeps the session violations" "violations=$violations" "violations=blocked"
    _session_start_as startup
    started=$(cat "$CLAUDE_PLUGIN_DATA/session-start-ts-$id" 2>/dev/null)
    assert_not_contains "a new start restarts the session clock" "start=$started" "start=1000"
    if [[ -e "$CLAUDE_PLUGIN_DATA/session-writes-$id" ]]; then
        log_fail "a new start restarts the session tallies" "session-writes-$id still present"
    else
        log_pass "a new start restarts the session tallies"
    fi
}
check_compaction_keeps_session_tallies

# Test: SessionStart sweeps the files of sessions that ended without a
# SessionEnd, a week old, and nothing else; and it sweeps once a day, since a
# file a week old does not need a find and a Python start on every session.
check_sweep_takes_ended_sessions_only() {
    local sweep_data="$START_HOME/sweep-data" bindings="$START_HOME/.claude/craftsman/sessions"
    mkdir -p "$sweep_data" "$bindings"
    _sweep_fixture() {
        printf 'x\n' > "$sweep_data/session-writes-ended"
        printf 'x\n' > "$sweep_data/session-writes-live"
        printf 'x\n' > "$sweep_data/metrics.db"
        printf '{}' > "$bindings/ended.json"
        printf '{}' > "$bindings/live.json"
        touch -t 202001010000 "$sweep_data/session-writes-ended" "$sweep_data/metrics.db" "$bindings/ended.json"
    }
    _sweep_start() {
        echo '{"session_id":"sweeper","source":"startup"}' | HOME="$START_HOME" CRAFTSMAN_RUNTIME_HOME="$START_HOME" CLAUDE_PLUGIN_DATA="$sweep_data" \
            bash "$ROOT_DIR/hooks/session-start.sh" >/dev/null 2>&1
    }
    _sweep_fixture
    _sweep_start
    local left
    left=$(cd "$sweep_data" && ls metrics.db session-writes-* 2>/dev/null | tr '\n' ' ')
    left="$left$(cd "$bindings" && ls ended.json live.json 2>/dev/null | tr '\n' ' ')"
    assert_contains "the sweep takes a week-old session file and binding" "left=$left." "left=metrics.db session-writes-live live.json ."
    _check_sweep_cadence
}

# Once a day: the stamp holds a second sweep back until it is a day old. Reads
# sweep_data and the two helpers from check_sweep_takes_ended_sessions_only.
_check_sweep_cadence() {
    _sweep_fixture
    _sweep_start
    assert_contains "a second start the same day does not sweep again" "$(ls "$sweep_data")" "session-writes-ended"
    touch -t 202001010000 "$sweep_data/.sweep-stamp"
    _sweep_start
    assert_not_contains "a start a day after the last sweep sweeps again" "$(ls "$sweep_data")" "session-writes-ended"
}
check_sweep_takes_ended_sessions_only

rm -rf "$CLAUDE_PLUGIN_DATA" "$FAKE_HOME" "${START_HOME:-}"

echo ""
echo "=== Results: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed ==="

[[ "$TESTS_FAILED" -eq 0 ]] && exit 0 || exit 1
