#!/usr/bin/env bash
# =============================================================================
# One EXIT trap per shell, owned by hooks/lib/exit-actions.sh (CR-414)
#
# A shell holds a single EXIT trap, and the last `trap ... EXIT` wins. The
# rules store a library made was removed by nobody, because the hooks' own
# traps (the mirror, the metrics queue) were the only ones set. Every cleanup
# now registers with exit_actions_add. Each case runs in its own `bash -c` and
# records its calls into a scratch file.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

LIB="$ROOT_DIR/hooks/lib/exit-actions.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exit-actions-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
CALLS="$WORK/calls"

# run_case "<body>": prints "<exit status>|<calls, comma separated>".
run_case() {
    local rc=0
    : > "$CALLS"
    CALLS="$CALLS" bash -c "
        source '$LIB'
        first() { echo first >> \"\$CALLS\"; }
        second() { echo second >> \"\$CALLS\"; }
        $1" >/dev/null 2>&1 || rc=$?
    printf '%s|%s' "$rc" "$(paste -sd, "$CALLS")"
}

echo ""
echo "=== exit_actions_add: every registered action runs, in reverse order ==="

for status in 0 2 3; do
    got=$(run_case "exit_actions_add first; exit_actions_add second; exit $status")
    if [[ "$got" == "$status|second,first" ]]; then
        log_pass "exit $status: both actions ran in reverse order and the status stays $status"
    else
        log_fail "exit $status" "expected '$status|second,first', got '$got'"
    fi
done

got=$(run_case "trap 'exit 2' ERR; exit_actions_add first; exit_actions_add second; false; echo unreachable >> \"\$CALLS\"")
if [[ "$got" == "2|second,first" ]]; then
    log_pass "an ERR trap that ends in exit 2 runs both actions and keeps 2"
else
    log_fail "an ERR trap that ends in exit 2" "expected '2|second,first', got '$got'"
fi

# post-write-check.sh's shape: a fail-open ERR trap, and a block that exits 2.
# The run must not hand a non-zero status back to the trap, or the ERR trap
# fires inside it and turns the block into a pass.
got=$(run_case "trap 'exit 0' ERR; exit_actions_add first; exit_actions_add second; exit 2")
if [[ "$got" == "2|second,first" ]]; then
    log_pass "under a fail-open ERR trap, exit 2 stays 2 after the actions ran"
else
    log_fail "under a fail-open ERR trap, exit 2" "expected '2|second,first', got '$got'"
fi

got=$(run_case "exit_actions_add first; exit_actions_add second; true")
if [[ "$got" == "0|second,first" ]]; then
    log_pass "a shell that ends without exit runs both actions"
else
    log_fail "a shell that ends without exit" "expected '0|second,first', got '$got'"
fi

got=$(run_case "failing() { echo failing >> \"\$CALLS\"; echo noise >&2; return 7; }
    exit_actions_add first; exit_actions_add failing; exit 2")
if [[ "$got" == "2|failing,first" ]]; then
    log_pass "a failing action neither stops the next one nor changes the status"
else
    log_fail "a failing action" "expected '2|failing,first', got '$got'"
fi

echo ""
echo "=== an action reads the shell's exit status (CR-443) ==="

for status in 0 2; do
    got=$(run_case "seen() { echo \"status=\$EXIT_ACTIONS_STATUS\" >> \"\$CALLS\"; }
        exit_actions_add seen; exit $status")
    if [[ "$got" == "$status|status=$status" ]]; then
        log_pass "exit $status: EXIT_ACTIONS_STATUS reads $status inside the action and the shell still exits $status"
    else
        log_fail "EXIT_ACTIONS_STATUS on exit $status" "expected '$status|status=$status', got '$got'"
    fi
done

echo ""
echo "=== a function registered twice runs once ==="

got=$(run_case "exit_actions_add first; exit_actions_add first; exit 0")
if [[ "$got" == "0|first" ]]; then
    log_pass "registered twice, ran once"
else
    log_fail "registered twice" "expected '0|first', got '$got'"
fi

got=$(run_case "exit_actions_add first; source '$LIB'; exit 0")
if [[ "$got" == "0|first" ]]; then
    log_pass "sourcing the library twice keeps the actions already registered"
else
    log_fail "sourcing the library twice" "expected '0|first', got '$got'"
fi

echo ""
echo "=== a subshell runs its own actions, never its parent's ==="

got=$(run_case "parent_action() { echo parent_action >> \"\$CALLS\"; }
    child_action() { echo child_action >> \"\$CALLS\"; }
    exit_actions_add parent_action
    out=\$( exit_actions_add child_action; exit 0 )
    echo after-subshell >> \"\$CALLS\"
    exit 0")
if [[ "$got" == "0|child_action,after-subshell,parent_action" ]]; then
    log_pass "child_action ran when the subshell ended, parent_action once when the parent did"
else
    log_fail "subshell actions" "expected '0|child_action,after-subshell,parent_action', got '$got'"
fi

# bash 3.2 reads BASH_SUBSHELL as 0 inside the EXIT trap of a command
# substitution whose body is one brace group: pre-write-check.sh records its
# refusals in `$( { ...; } )`, and the parent's actions ran there, early.
got=$(run_case "parent_action() { echo parent_action >> \"\$CALLS\"; }
    child_action() { echo child_action >> \"\$CALLS\"; }
    child() { exit_actions_add child_action; }
    exit_actions_add parent_action
    out=\$( { child; } )
    echo after-subshell >> \"\$CALLS\"
    exit 0")
if [[ "$got" == "0|child_action,after-subshell,parent_action" ]]; then
    log_pass "a brace-group command substitution runs its own action, never its parent's"
else
    log_fail "brace-group subshell actions" "expected '0|child_action,after-subshell,parent_action', got '$got'"
fi

got=$(run_case "exit_actions_add first
    out=\$( echo in-subshell >> \"\$CALLS\" )
    exit 0")
if [[ "$got" == "0|in-subshell,first" ]]; then
    log_pass "a subshell that registers nothing runs nothing of its parent's"
else
    log_fail "a quiet subshell" "expected '0|in-subshell,first', got '$got'"
fi

echo ""
echo "=== a test's own EXIT trap adds to the helpers' cleanup ==="

# 77 scripts replaced test-helpers.sh's trap with theirs and left the
# directory setup_test_env made. Their traps and the libraries' now add up.
mkdir -p "$WORK/helper-tmp"
: > "$CALLS"
TMPDIR="$WORK/helper-tmp" CALLS="$CALLS" bash -c "
    source '$ROOT_DIR/tests/lib/test-helpers.sh'
    source '$LIB'
    lib_action() { echo lib_action >> \"\$CALLS\"; }
    exit_actions_add lib_action
    trap 'echo own_trap >> \"\$CALLS\"' EXIT
    out=\$( trap 'echo subshell_trap >> \"\$CALLS\"' EXIT; exit 0 )
    exit 0" >/dev/null 2>&1
got="$(paste -sd, "$CALLS")|$(find "$WORK/helper-tmp" -maxdepth 1 -name 'craftsman-*' | wc -l | tr -d ' ')"
if [[ "$got" == "subshell_trap,own_trap,lib_action|0" ]]; then
    log_pass "the script's trap, the library's actions and the helpers' cleanup all ran, each in its own shell"
else
    log_fail "traps add up" "expected 'subshell_trap,own_trap,lib_action|0', got '$got'"
fi

echo ""
echo "=== the environment cannot switch the library off ==="

# A guard on an inherited variable skipped the initialisation, and under set -u
# the first registration died with status 127: a non-blocking exit, so the
# pre-write gate failed open (security review, round 1).
got=$(_EXIT_ACTIONS_LOADED=1 _EXIT_ACTIONS_TRAP_LEVEL=0 run_case "set -u; exit_actions_add first; exit 2")
if [[ "$got" == "2|first" ]]; then
    log_pass "an inherited _EXIT_ACTIONS_LOADED changes nothing: the action ran and exit 2 stays 2"
else
    log_fail "an inherited _EXIT_ACTIONS_LOADED" "expected '2|first', got '$got'"
fi

test_summary
