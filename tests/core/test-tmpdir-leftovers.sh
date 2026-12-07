#!/usr/bin/env bash
# =============================================================================
# A hook call leaves no craftsman-* entry in the temporary directory (CR-414)
#
# Every hook call used to leave its rules store (`craftsman-rules-*`) and the
# baseline cache (`craftsman-rule-baseline-cache.<pid>`) behind: 177381 entries
# on one machine (issue #224). Each case runs in its own fresh TMPDIR, made
# under this test's work directory, whose name does not start with craftsman-,
# so the count never sees the test's own files. Counted with `find -maxdepth 1`,
# never with a glob.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/tmpdir-leftovers.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
REPO="$WORK/repo"
mkdir -p "$REPO/src" "$WORK/home/.claude"
( cd "$REPO" && git init -q ) >/dev/null 2>&1
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export HOME="$WORK/home"
export CLAUDE_PLUGIN_OPTION_AGENT_HOOKS=false

PASSING_PHP=$'<?php\n\ndeclare(strict_types=1);\n\nfinal class Passing\n{\n}\n'
BLOCKING_PHP=$'<?php\nclass Blocking {}\n'

FRESH=""
CASE_NO=0
# fresh_tmpdir: a new empty TMPDIR and a throwaway plugin data directory.
fresh_tmpdir() {
    CASE_NO=$((CASE_NO + 1))
    FRESH="$WORK/tmp-$CASE_NO"
    mkdir -p "$FRESH" "$WORK/data-$CASE_NO"
    export CLAUDE_PLUGIN_DATA="$WORK/data-$CASE_NO"
}

leftovers() { # <dir>
    find "$1" -maxdepth 1 -name 'craftsman-*' | sed 's|.*/||' | paste -sd' ' -
}

# assert_clean "<label>" "<expected rc>" "<rc>" [<output> <needle>]
assert_clean() {
    local label="$1" want="$2" rc="$3" out="${4:-}" needle="${5:-}" left
    left=$(leftovers "$FRESH")
    if [[ -n "$left" ]]; then
        log_fail "$label leaves nothing in TMPDIR" "left: $left"
    elif [[ "$rc" != "$want" ]]; then
        log_fail "$label exits $want" "got $rc: $(printf '%s' "$out" | head -3 | tr '\n' ' ')"
    elif [[ -n "$needle" && "$out" != *"$needle"* ]]; then
        log_fail "$label says \"$needle\"" "$(printf '%s' "$out" | head -3 | tr '\n' ' ')"
    else
        log_pass "$label: exit $want, no craftsman-* entry left"
    fi
}

write_payload() { # <file> [<content>]
    jq -nc --arg f "$1" --arg c "${2:-}" --arg cwd "$REPO" \
        '{session_id: "leftovers", cwd: $cwd, tool_name: "Write", tool_input: {file_path: $f, content: $c}}'
}

run_hook() { # <hook> <payload> [<PATH>]
    printf '%s' "$2" | ( cd "$REPO" && TMPDIR="$FRESH" PATH="${3:-$PATH}" bash "$ROOT_DIR/hooks/$1" 2>&1 )
}

echo ""
echo "=== pre-write-check.sh on every exit path ==="

fresh_tmpdir
out=$(run_hook pre-write-check.sh "$(write_payload "$REPO/src/Passing.php" "$PASSING_PHP")"); rc=$?
assert_clean "pre-write, a passing PHP write" 0 "$rc" "$out"

fresh_tmpdir
out=$(run_hook pre-write-check.sh "$(write_payload "$REPO/src/Blocking.php" "$BLOCKING_PHP")"); rc=$?
assert_clean "pre-write, a blocking PHP write" 2 "$rc" "$out"

fresh_tmpdir
out=$(run_hook pre-write-check.sh "$(write_payload "$REPO/notes.txt" "notes")"); rc=$?
assert_clean "pre-write, a non-source file (the early exit)" 0 "$rc" "$out"

# The fail-closed path: the NOJQ_BIN fixture of tests/core/test-hooks.sh.
NOJQ_BIN="$WORK/nojq-bin"
mkdir -p "$NOJQ_BIN"
for tool in bash python3 grep sed awk cat mktemp dirname basename cut tr head tail sort uniq wc printf env cksum shasum readlink find date mkdir rm mv cp touch ls git; do
    tool_path=$(command -v "$tool" 2>/dev/null) && ln -sf "$tool_path" "$NOJQ_BIN/$tool"
done
fresh_tmpdir
out=$(run_hook pre-write-check.sh "{\"tool_input\":{\"file_path\":\"$REPO/src/Crash.php\",\"content\":\"<?php\\n\"}}" "$NOJQ_BIN"); rc=$?
assert_clean "pre-write, the fail-closed path (no jq)" 2 "$rc" "$out" "could not run"

echo ""
echo "=== post-write-check.sh on every exit path ==="

assert_no_queue() { # <label>
    local queues
    queues=$(find "$CLAUDE_PLUGIN_DATA" -name 'violations-queue.*' 2>/dev/null | sed 's|.*/||' | paste -sd' ' -)
    if [[ -z "$queues" ]]; then
        log_pass "$1 leaves no violations queue in the plugin data directory"
    else
        log_fail "$1 leaves no violations queue" "left: $queues"
    fi
}

post_case() { # <label> <file> <content> <expected rc> [<PATH>] [<needle>]
    local out rc
    fresh_tmpdir
    printf '%s' "$3" > "$2"
    out=$(run_hook post-write-check.sh "$(write_payload "$2")" "${5:-$PATH}"); rc=$?
    assert_clean "$1" "$4" "$rc" "$out" "${6:-}"
    assert_no_queue "$1"
}

post_case "post-write, a passing PHP file" "$REPO/src/Passing.php" "$PASSING_PHP" 0
post_case "post-write, a blocking PHP file" "$REPO/src/Blocking.php" "$BLOCKING_PHP" 2
post_case "post-write, a shell file" "$REPO/src/tool.sh" $'#!/usr/bin/env bash\nset -euo pipefail\necho ok\n' 0

# The fail-open path: jq fails on the file path read, after rules_init and the
# queue open, which trips the ERR trap and its `exit 0`.
JQ_SHIM_BIN="$WORK/jq-shim-bin"
mkdir -p "$JQ_SHIM_BIN"
REAL_JQ=$(command -v jq)
printf '#!/usr/bin/env bash\ncase "$*" in *.tool_input.file_path*) exit 3 ;; esac\nexec "%s" "$@"\n' "$REAL_JQ" > "$JQ_SHIM_BIN/jq"
chmod +x "$JQ_SHIM_BIN/jq"
post_case "post-write, the fail-open path (jq fails)" "$REPO/src/Passing.php" "$PASSING_PHP" 0 \
    "$JQ_SHIM_BIN:$PATH" "failed at line"

echo ""
echo "=== a file named after this process id is never read nor touched ==="

# The mark records the target with PHP001 only. A planted cache claims five
# PHP002 for it: read, it would pardon a PHP002 the mark never recorded.
fresh_tmpdir
MARKED="$WORK/marked"
mkdir -p "$MARKED/src"
( cd "$MARKED" && git init -q ) >/dev/null 2>&1
printf '%s' "$BLOCKING_PHP" > "$MARKED/src/Target.php"
printf '[\n{"path": "src/Target.php", "rules": {"PHP001": 1}}\n]\n' > "$MARKED/.craftsman-baseline.json"
verdict=$(cd "$MARKED" && TMPDIR="$FRESH" TARGET="$MARKED/src/Target.php" bash -c '
    planted="$TMPDIR/craftsman-rule-baseline-cache.$$"
    printf "%s\nPHP002=5\n" "$TARGET" > "$planted"
    before=$(cksum < "$planted")
    source "$CLAUDE_PLUGIN_ROOT/hooks/lib/rules-engine.sh"
    rules_init "$PWD" >/dev/null 2>&1
    rule_baseline_is_preexisting "$TARGET" PHP002; rc=$?
    after=$(cksum 2>/dev/null < "$planted" || echo gone)
    printf "%s|%s" "$rc" "$([[ "$before" == "$after" ]] && echo intact || echo changed)"')
if [[ "$verdict" == "1|intact" ]]; then
    log_pass "a planted baseline cache is not read: PHP002 is not pre-existing, and the file is untouched"
else
    log_fail "a planted baseline cache" "expected '1|intact' (not pre-existing, untouched), got '$verdict'"
fi

fresh_tmpdir
queue_verdict=$(TMPDIR="$FRESH" bash -c '
    source "$CLAUDE_PLUGIN_ROOT/hooks/lib/metrics-db.sh"
    metrics_init >/dev/null 2>&1
    planted="$METRICS_DB_DIR/violations-queue.$$"
    printf "h\037PLANTED001\037src/*.php\037critical\0371\0370\037test\037src/X.php\037s\037h\037e\n" > "$planted"
    before=$(cksum < "$planted")
    metrics_violations_queue_open
    metrics_record_violation PHP001 "src/*.php" critical 1 0 "$PWD/src/Recorded.php"
    metrics_violations_queue_flush
    after=$(cksum 2>/dev/null < "$planted" || echo gone)
    rules=$(python3 -c "import sqlite3,sys; print(\",\".join(r[0] for r in sqlite3.connect(sys.argv[1]).execute(\"SELECT rule FROM violations ORDER BY id\")))" "$METRICS_DB")
    printf "%s|%s" "$rules" "$([[ "$before" == "$after" ]] && echo intact || echo changed)"')
if [[ "$queue_verdict" == "PHP001|intact" ]]; then
    log_pass "a planted violations queue is neither flushed nor truncated: only the recorded row lands"
else
    log_fail "a planted violations queue" "expected 'PHP001|intact', got '$queue_verdict'"
fi

echo ""
echo "=== every handler of hooks/hooks.json, in its own TMPDIR ==="

HANDLERS=$(jq -r '.. | .command? // empty' "$ROOT_DIR/hooks/hooks.json" | grep -oE 'hooks/[a-z0-9-]+\.sh')
echo "  walking $(printf '%s\n' "$HANDLERS" | grep -c .) command handlers"
printf '%s' "$PASSING_PHP" > "$REPO/src/Walk.php"
WALK_PAYLOAD=$(jq -nc --arg f "$REPO/src/Walk.php" --arg c "$(head -2 "$REPO/src/Walk.php")" --arg cwd "$REPO" \
    '{session_id: "leftovers", cwd: $cwd, tool_name: "Write", tool_input: {file_path: $f, content: $c}, prompt: "add a value object"}')
WALK_DIRTY=0
for handler in $HANDLERS; do
    fresh_tmpdir
    run_hook "${handler#hooks/}" "$WALK_PAYLOAD" >/dev/null
    left=$(leftovers "$FRESH")
    [[ -z "$left" ]] && continue
    WALK_DIRTY=$((WALK_DIRTY + 1))
    log_fail "$handler leaves nothing in TMPDIR" "left: $left"
done
[[ "$WALK_DIRTY" -eq 0 ]] && log_pass "no handler of hooks/hooks.json leaves a craftsman-* entry"

echo ""
echo "=== one EXIT trap per shell, owned by exit-actions.sh ==="

TRAPS=$(cd "$ROOT_DIR" && grep -rnE '^[[:space:]]*trap .*EXIT' hooks ci/craftsman-ci.sh | grep -v '^hooks/lib/exit-actions.sh:')
if [[ -z "$TRAPS" ]]; then
    log_pass "no file under hooks/ nor ci/craftsman-ci.sh sets an EXIT trap but hooks/lib/exit-actions.sh"
else
    log_fail "an EXIT trap outside hooks/lib/exit-actions.sh" "$(printf '%s' "$TRAPS" | tr '\n' ' ')"
fi

echo ""
echo "=== the CHANGELOG removal command removes only what it names ==="

CLEANUP=$(grep -E '^[[:space:]]*find "\$\{TMPDIR:-/tmp\}" -maxdepth 1 -user' "$ROOT_DIR/CHANGELOG.md" | head -1 | sed 's/^[[:space:]]*//')
FIXTURE="$WORK/changelog-fixture"
mkdir -p "$FIXTURE/craftsman-rules-old" "$FIXTURE/craftsman-rules-fresh"
touch "$FIXTURE/craftsman-rule-baseline-cache.old" "$FIXTURE/other-app-old"
TWO_HOURS_AGO=$(python3 -c 'import time; print(time.strftime("%Y%m%d%H%M", time.localtime(time.time() - 7200)))')
touch -t "$TWO_HOURS_AGO" "$FIXTURE/craftsman-rules-old" "$FIXTURE/craftsman-rule-baseline-cache.old" "$FIXTURE/other-app-old"
if [[ -z "$CLEANUP" ]]; then
    log_fail "the CHANGELOG holds the removal command" "no line starting with find \"\${TMPDIR:-/tmp}\" -maxdepth 1 -user"
else
    TMPDIR="$FIXTURE" bash -c "$CLEANUP"
    remaining=$(ls -A "$FIXTURE" | sort | paste -sd' ' -)
    if [[ "$remaining" == "craftsman-rules-fresh other-app-old" ]]; then
        log_pass "the CHANGELOG command removes the hour-old craftsman entries and nothing else"
    else
        log_fail "the CHANGELOG command" "expected 'craftsman-rules-fresh other-app-old' left, got '$remaining'"
    fi
fi

test_summary
