#!/usr/bin/env bash
# =============================================================================
# Every hook handler records its run (CR-443)
#
# hooks/lib/hook-runs.sh appends one line per run, `<event>\t<handler>\t<outcome>`,
# to the session's hook-runs file, and replays what the handler printed to the
# host byte for byte. A stub handler proves the outcomes, the real handlers
# prove the wiring: an enable gate records nothing, the unbound path of a
# handler that never binds still records, and every handler hooks.json
# declares carries the call.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

LIB_DIR="$ROOT_DIR/hooks/lib"
FIXTURE="$ROOT_DIR/tests/fixtures/hosts/claude-code/2.1.272/pre-tool-use.bash.exit3.json"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hook-runs-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
TAB=$'\t'

# The head every stub shares: it binds, records, then runs its own body.
cat > "$WORK/stub-head" <<STUB
#!/usr/bin/env bash
set -uo pipefail
source "$LIB_DIR/session-files.sh"
source "$LIB_DIR/hook-runs.sh"
INPUT=\$(cat)
session_files_bind "\$INPUT"
hook_runs_begin "\$INPUT"
STUB

write_stub() { # <name> <body>
    { cat "$WORK/stub-head"; printf '%s\n' "$2"; } > "$WORK/$1.sh"
}

# run_stub <name> <data dir>: runs it on a Stop payload for session s1.
# Leaves its stdout in $WORK/out, its stderr in $WORK/err, its status in $WORK/rc.
run_stub() {
    printf '%s' '{"session_id":"s1","hook_event_name":"Stop"}' \
        | CLAUDE_PLUGIN_DATA="$2" bash "$WORK/$1.sh" > "$WORK/out" 2> "$WORK/err"
    printf '%s' "$?" > "$WORK/rc"
}

fresh_data() {
    rm -rf "$WORK/data"
    mkdir -p "$WORK/data"
}

echo ""
echo "=== a handler that spoke: stdout replayed byte for byte, run recorded ==="

fresh_data
write_stub speaking "printf '%s' '{\"systemMessage\":\"x\"}'"
run_stub speaking "$WORK/data"
if [[ "$(cat "$WORK/out")" == '{"systemMessage":"x"}' && "$(wc -c < "$WORK/out" | tr -d ' ')" == 21 ]]; then
    log_pass "stdout is the 21 bytes the handler printed"
else
    log_fail "replayed stdout" "got '$(cat "$WORK/out")'"
fi
if [[ "$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)" == "Stop${TAB}speaking${TAB}spoke" ]]; then
    log_pass "hook-runs-s1 holds Stop<TAB>speaking<TAB>spoke"
else
    log_fail "spoke line" "got '$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)'"
fi
if [[ -z "$(find "$WORK/data" -name 'hook-stdout-*')" ]]; then
    log_pass "the stdout buffer is removed at exit"
else
    log_fail "stdout buffer" "left: $(find "$WORK/data" -name 'hook-stdout-*')"
fi

echo ""
echo "=== the buffer is never a link planted in advance (CR-415) ==="

fresh_data
write_stub seeded "printf '%s' '{\"systemMessage\":\"x\"}'"
sed -i.bak 's/^hook_runs_begin/RANDOM=42; hook_runs_begin/' "$WORK/seeded.sh"
FIRST_NAME=$(bash -c 'RANDOM=42; printf "%s%s1" "$RANDOM" "$RANDOM"')
printf 'victim\n' > "$WORK/victim"
ln -s "$WORK/victim" "$WORK/data/hook-stdout-s1-$FIRST_NAME"
run_stub seeded "$WORK/data"
if [[ "$(cat "$WORK/victim")" == victim && "$(cat "$WORK/out")" == '{"systemMessage":"x"}' ]]; then
    log_pass "a link at the first buffer name is left alone, and stdout still reaches the host"
else
    log_fail "planted link" "victim '$(cat "$WORK/victim")', stdout '$(cat "$WORK/out")'"
fi

echo ""
echo "=== a handler that said nothing ==="

fresh_data
write_stub quiet ":"
run_stub quiet "$WORK/data"
if [[ ! -s "$WORK/out" && "$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)" == "Stop${TAB}quiet${TAB}silent" ]]; then
    log_pass "stdout empty, the line ends in silent"
else
    log_fail "silent run" "stdout '$(cat "$WORK/out")', line '$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)'"
fi

echo ""
echo "=== a handler that blocked ==="

fresh_data
write_stub blocking "echo 'refused: reason' >&2; exit 2"
run_stub blocking "$WORK/data"
RC=$(cat "$WORK/rc")
if [[ "$RC" == 2 && "$(cat "$WORK/err")" == "refused: reason" ]]; then
    log_pass "exit status 2 and stderr unchanged"
else
    log_fail "blocking run" "status $RC, stderr '$(cat "$WORK/err")'"
fi
if [[ "$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)" == "Stop${TAB}blocking${TAB}blocked" ]]; then
    log_pass "the line ends in blocked"
else
    log_fail "blocked line" "got '$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)'"
fi

echo ""
echo "=== no data directory: nothing recorded, nothing changed ==="

fresh_data
run_stub speaking "$WORK/absent"
if [[ "$(cat "$WORK/out")" == '{"systemMessage":"x"}' && ! -e "$WORK/absent" ]]; then
    log_pass "stdout reaches the host and no directory is created"
else
    log_fail "no data directory" "stdout '$(cat "$WORK/out")'"
fi

echo ""
echo "=== an enable gate records no run ==="

fresh_data
CLAUDE_PLUGIN_OPTION_AGENT_HOOKS=false CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$ROOT_DIR/hooks/agent-sentry-context.sh" \
    < "$ROOT_DIR/tests/fixtures/hosts/claude-code/2.1.272/stop.json" >/dev/null 2>&1
if [[ -z "$(find "$WORK/data" -name 'hook-runs*')" ]]; then
    log_pass "agent-sentry-context.sh with agent hooks off appends no line"
else
    log_fail "gate closed" "found: $(cat "$WORK/data"/hook-runs* 2>/dev/null)"
fi

fresh_data
CLAUDE_PLUGIN_OPTION_AGENT_HOOKS=true CLAUDE_PLUGIN_OPTION_SENTRY_ORG=acme CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$ROOT_DIR/hooks/agent-sentry-context.sh" \
    < "$ROOT_DIR/tests/fixtures/hosts/claude-code/2.1.272/stop.json" >/dev/null 2>&1
if grep -q "^Stop${TAB}agent-sentry-context${TAB}silent$" "$WORK/data"/hook-runs-* 2>/dev/null; then
    log_pass "the same handler past its gates records Stop<TAB>agent-sentry-context<TAB>silent"
else
    log_fail "gate open" "found: $(cat "$WORK/data"/hook-runs* 2>/dev/null)"
fi

echo ""
echo "=== a handler that never binds records through the environment ==="

fresh_data
SESSION=$(jq -r .session_id "$FIXTURE")
OUT=$(cd "$WORK" && CLAUDE_PLUGIN_DATA="$WORK/data" bash "$ROOT_DIR/hooks/shell-write-mark.sh" < "$FIXTURE" 2>&1)
if [[ -z "$OUT" && "$(cat "$WORK/data/hook-runs-$SESSION" 2>/dev/null)" == "PreToolUse${TAB}shell-write-mark${TAB}silent" ]]; then
    log_pass "shell-write-mark.sh prints nothing and records PreToolUse<TAB>shell-write-mark<TAB>silent"
else
    log_fail "unbound path" "output '$OUT', line '$(cat "$WORK/data/hook-runs-$SESSION" 2>/dev/null)'"
fi
# A payload with no session_id: the id is omitted from the file name, and the
# event is still the payload's (an empty first field once shifted it into the id).
fresh_data
OUT=$(cd "$WORK" && printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"true"}}' \
    | CLAUDE_PLUGIN_DATA="$WORK/data" bash "$ROOT_DIR/hooks/shell-write-mark.sh" 2>&1)
if [[ -z "$OUT" && "$(cat "$WORK/data/hook-runs" 2>/dev/null)" == "PreToolUse${TAB}shell-write-mark${TAB}silent" \
    && "$(find "$WORK/data" -name 'hook-runs*' | wc -l | tr -d ' ')" == 1 ]]; then
    log_pass "no session_id: hook-runs holds PreToolUse<TAB>shell-write-mark<TAB>silent"
else
    log_fail "unbound path, no session_id" "files: $(ls "$WORK/data" | tr '\n' ' '), line '$(cat "$WORK/data"/hook-runs* 2>/dev/null)'"
fi
if [[ ! -e "$CRAFTSMAN_RUNTIME_HOME/.claude/craftsman/sessions/$SESSION.json" ]]; then
    log_pass "the unbound path writes no binding"
else
    log_fail "unbound path binding" "a binding file was written"
fi

echo ""
echo "=== hook_runs_data_dir answers what runtime_paths.py data answers ==="

ENV_SETS=(
    "CLAUDE_PLUGIN_DATA=/d/claude"
    "CLAUDE_CODE_SESSION_ID=cc CLAUDE_PLUGIN_DATA=/d/claude"
    "CRAFTSMAN_PLUGIN_DATA=/d/own CLAUDE_PLUGIN_DATA=/d/claude"
    "CODEX_SESSION_ID=cx PLUGIN_DATA=/d/codex CLAUDE_PLUGIN_DATA=/d/claude"
    "CODEX_SESSION_ID=cx CLAUDE_CODE_SESSION_ID=parent CLAUDE_PLUGIN_DATA=/d/claude PLUGIN_DATA=/d/codex"
    "CODEX_THREAD_ID=th CLAUDE_PLUGIN_DATA=/d/claude"
    "GROK_HOOK_EVENT=Stop GROK_SESSION_ID=gk GROK_PLUGIN_DATA=/d/grok PLUGIN_DATA=/d/plugin"
    "GROK_SESSION_ID=gk PLUGIN_DATA=/d/plugin CLAUDE_PLUGIN_DATA=/d/claude"
    "GROK_HOOK_EVENT=Stop GROK_SESSION_ID=gk CLAUDE_CODE_SESSION_ID=gk CLAUDE_PLUGIN_DATA=/d/claude"
)
mkdir -p "$WORK/home"
for set in "${ENV_SETS[@]}"; do
    # shellcheck disable=SC2086
    expected=$(env -i PATH="$PATH" HOME="$WORK/home" CRAFTSMAN_RUNTIME_HOME="$WORK/home" $set \
        python3 "$LIB_DIR/runtime_paths.py" data 2>/dev/null)
    # shellcheck disable=SC2086
    got=$(env -i PATH="$PATH" HOME="$WORK/home" CRAFTSMAN_RUNTIME_HOME="$WORK/home" $set \
        bash -c "source '$LIB_DIR/hook-runs.sh'; hook_runs_data_dir")
    if [[ -n "$expected" && "$got" == "$expected" ]]; then
        log_pass "$set: $got"
    else
        log_fail "$set" "runtime_paths.py data '$expected', hook_runs_data_dir '$got'"
    fi
done
got=$(env -i PATH="$PATH" HOME="$WORK/home" bash -c "source '$LIB_DIR/hook-runs.sh'; hook_runs_data_dir")
if [[ -z "$got" ]]; then
    log_pass "no data variable set: empty"
else
    log_fail "no data variable" "got '$got'"
fi

echo ""
echo "=== a Stop gate with nothing to hold records its run (CR-456) ==="

# run_stop_gate <handler> <payload> [VAR=value ...]: runs the real handler from
# $WORK (no repository), with an empty global config dir so the machine's own
# .craft-config.yml cannot disable it. Leaves stdout in $WORK/out, the status
# in $WORK/rc, and the session's run line in $WORK/data/hook-runs-s1.
run_stop_gate() {
    printf '%s' "$2" | (cd "$WORK" && env -u CRAFTSMAN_HOOK_PROFILE -u CRAFTSMAN_DISABLED_HOOKS \
        -u CLAUDE_CODE_SESSION_ID -u CRAFTSMAN_SESSION_ID CLAUDE_PLUGIN_DATA="$WORK/data" \
        CRAFTSMAN_GLOBAL_CONFIG_DIR="$WORK/global" CLAUDE_PLUGIN_OPTION_strictness=strict "${@:3}" \
        bash "$ROOT_DIR/hooks/$1.sh") > "$WORK/out" 2>/dev/null
    printf '%s' "$?" > "$WORK/rc"
}

# stop_state <json>: the session state of s1, or none with an empty argument.
stop_state() {
    fresh_data
    rm -rf "$WORK/global"
    mkdir -p "$WORK/global"
    [[ -z "$1" ]] || printf '%s\n' "$1" > "$WORK/data/session-state-s1.json"
}

# assert_silent_run <label> <handler>: empty stdout, status 0, the one line.
assert_silent_run() {
    local line
    if [[ ! -s "$WORK/out" ]]; then log_pass "$1: stdout is empty"; else log_fail "$1: stdout" "'$(cat "$WORK/out")'"; fi
    if [[ "$(cat "$WORK/rc")" == 0 ]]; then log_pass "$1: exit 0"; else log_fail "$1: exit" "$(cat "$WORK/rc")"; fi
    line=$(cat "$WORK/data/hook-runs-s1" 2>/dev/null)
    if [[ "$line" == "Stop${TAB}$2${TAB}silent" ]]; then log_pass "$1: hook-runs-s1 is Stop<TAB>$2<TAB>silent"; else log_fail "$1: hook-runs-s1" "'$line'"; fi
}

# assert_no_run <label>: empty stdout, status 0, no hook-runs file at all.
assert_no_run() {
    local runs
    runs=$(find "$WORK/data" -name 'hook-runs*' | tr '\n' ' ')
    if [[ ! -s "$WORK/out" && "$(cat "$WORK/rc")" == 0 && -z "$runs" ]]; then log_pass "$1: silent, exit 0, no hook-runs file"
    else log_fail "$1" "rc $(cat "$WORK/rc"), stdout '$(cat "$WORK/out")', files: $runs"; fi
}

GATE_STOP='{"session_id":"s1","hook_event_name":"Stop","stop_hook_active":false}'
GUARD_STOP='{"session_id":"s1","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"done"}'
GONE_FILE_STATE="{\"landed_violations\":{\"$WORK/gone/Order.php\":[\"PHP002\"]}}"
RED_RUN_STATE='{"failed_test_runs":[{"command":"bash tests/run-tests.sh"}]}'

stop_state ""
run_stop_gate end-of-turn-gate "$GATE_STOP"
assert_silent_run "end-of-turn-gate, no session state" end-of-turn-gate

stop_state '{"verified":false,"blocked_violations":{}}'
run_stop_gate end-of-turn-gate "$GATE_STOP"
assert_silent_run "end-of-turn-gate, no landed_violations" end-of-turn-gate

stop_state "$GONE_FILE_STATE"
run_stop_gate end-of-turn-gate "$GATE_STOP"
assert_silent_run "end-of-turn-gate, the landed file is gone" end-of-turn-gate

stop_state ""
run_stop_gate test-dismissal-guard "$GUARD_STOP"
assert_silent_run "test-dismissal-guard, no session state" test-dismissal-guard

stop_state '{}'
run_stop_gate test-dismissal-guard "$GUARD_STOP"
assert_silent_run "test-dismissal-guard, no failed_test_runs" test-dismissal-guard

stop_state "$RED_RUN_STATE"
run_stop_gate test-dismissal-guard "$GATE_STOP"
assert_silent_run "test-dismissal-guard, no last_assistant_message" test-dismissal-guard

# Disabled: the states above reach the new record, so a handler that ignored
# its profile would leave a line.
for handler in end-of-turn-gate test-dismissal-guard; do
    state="$GONE_FILE_STATE"
    [[ "$handler" == test-dismissal-guard ]] && state="$RED_RUN_STATE"

    stop_state "$state"
    run_stop_gate "$handler" "$GATE_STOP" CRAFTSMAN_HOOK_PROFILE=minimal
    assert_no_run "$handler, CRAFTSMAN_HOOK_PROFILE=minimal"

    stop_state "$state"
    run_stop_gate "$handler" "$GATE_STOP" CRAFTSMAN_DISABLED_HOOKS="$handler"
    assert_no_run "$handler, CRAFTSMAN_DISABLED_HOOKS=$handler"

    stop_state "$state"
    printf 'hooks:\n  disabled: [%s]\n' "$handler" > "$WORK/global/.craft-config.yml"
    run_stop_gate "$handler" "$GATE_STOP"
    assert_no_run "$handler, hooks.disabled in the global config"
done

echo ""
echo "=== every handler hooks.json declares records its run ==="

# check_wiring <hooks dir>: prints the declared scripts that lack the call.
check_wiring() {
    local dir="$1" script
    jq -r '.hooks[][].hooks[].command' "$dir/hooks.json" \
        | sed -n 's|.*/hooks/\([A-Za-z0-9_-]*\.sh\).*|\1|p' | sort -u \
        | while IFS= read -r script; do
            [[ "$script" == session-metrics.sh ]] && continue
            grep -q 'hook_runs_begin' "$dir/$script" || echo "$script"
        done
}

missing=$(check_wiring "$ROOT_DIR/hooks")
if [[ -z "$missing" ]]; then
    log_pass "every declared script but session-metrics.sh calls hook_runs_begin"
else
    log_fail "wiring" "missing in: $(echo "$missing" | paste -sd, -)"
fi

mkdir -p "$WORK/hooks-copy"
cp "$ROOT_DIR/hooks/hooks.json" "$ROOT_DIR"/hooks/*.sh "$WORK/hooks-copy/"
grep -v 'hook_runs_begin' "$ROOT_DIR/hooks/bias-detector.sh" > "$WORK/hooks-copy/bias-detector.sh"
if [[ "$(check_wiring "$WORK/hooks-copy")" == "bias-detector.sh" ]]; then
    log_pass "the check names bias-detector.sh once its call is removed (seen red)"
else
    log_fail "wiring check red" "got '$(check_wiring "$WORK/hooks-copy")'"
fi

test_summary
