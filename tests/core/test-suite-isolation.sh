#!/usr/bin/env bash
# =============================================================================
# No subtest may leave a trace outside its own temp directories.
#
# A test that writes into the checkout or into ~/.claude makes every test that
# runs after it depend on the order. That is how a suite gets a failure it
# cannot reproduce: the script passes alone, fails in the suite, and the advice
# "run it yourself" cannot work because the state that caused it is gone.
#
# This audit runs every subtest the suite runs and reports the ones that leave
# something behind. It costs a full suite run, so it is opt-in:
#
#   CRAFTSMAN_ISOLATION_AUDIT=1 bash tests/core/test-suite-isolation.sh
#
# Without the variable it exits 0 after saying so, which keeps the default
# suite fast while leaving the audit one command away.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo ""
echo "=== The runner redirects plugin data away from the real database ==="

# Cheap, runs in the default suite. metrics-db.sh falls back to
# ~/.claude/plugins/data/craftsman when CLAUDE_PLUGIN_DATA is unset, so a
# runner that does not export it makes every subtest record its fixtures as
# production violations. The deep audit below cannot catch a regression here:
# it sets the variable itself, so it would pass while the runner leaked.
if grep -qE '^[[:space:]]*export CLAUDE_PLUGIN_DATA' "$ROOT_DIR/tests/run-tests.sh"; then
    log_pass "run-tests.sh exports CLAUDE_PLUGIN_DATA"
else
    log_fail "run-tests.sh does not export CLAUDE_PLUGIN_DATA" \
        "the suite writes its fixtures into ~/.claude/plugins/data/craftsman/metrics.db"
fi

# A subtest must not need the runner to be honest. When only run-tests.sh
# redirected plugin data, a script run on its own read the developer's real
# state directory instead of an empty one, so it measured something else:
# tests/ci/test-ratchet-ci.sh passed in the suite and failed alone, and the
# failure it reported alone was the true one. Sourcing the helpers is what every
# test already does, so that is where the isolation has to happen.
# Sourced in a fresh bash, not in a subshell: this script has already sourced
# the helpers, and their double-source guard would return before the isolation
# runs. The subshell version of this check reported the failure it was written
# to detect, on a tree where the fix was present.
HELPER_DATA=$(
    unset CLAUDE_PLUGIN_DATA
    env -u CLAUDE_PLUGIN_DATA -u _TEST_HELPERS_LOADED bash -c \
        'source "$1" >/dev/null 2>&1; printf "%s" "${CLAUDE_PLUGIN_DATA:-}"' \
        _ "$ROOT_DIR/tests/lib/test-helpers.sh"
)
if [[ -z "$HELPER_DATA" ]]; then
    log_fail "sourcing test-helpers.sh leaves CLAUDE_PLUGIN_DATA unset" \
        "a test run outside the runner reads and writes the developer's real plugin data, so it means something different depending on how it was invoked"
elif [[ "$HELPER_DATA" == "$HOME/.claude/plugins/data/craftsman" ]]; then
    log_fail "test-helpers.sh points at the real plugin data directory" \
        "got '$HELPER_DATA'"
else
    log_pass "sourcing test-helpers.sh isolates plugin data on its own ($HELPER_DATA)"
fi

# A Grok Bash tool exports GROK_SESSION_ID (1.0.34). host_detect reads it
# before Claude/Codex marks, so an "unknown host" assertion names grok and
# asks instead of denying. Same class as CLAUDE_CODE_SESSION_ID: strip here,
# a test that wants a Grok identity sets the variable itself.
GROK_LEAK=$(
    GROK_SESSION_ID=leaked GROK_AGENT=1 env -u _TEST_HELPERS_LOADED bash -c \
        'source "$1" >/dev/null 2>&1; printf "%s" "${GROK_SESSION_ID-UNSET}"' \
        _ "$ROOT_DIR/tests/lib/test-helpers.sh"
)
if [[ "$GROK_LEAK" == "UNSET" || -z "$GROK_LEAK" ]]; then
    log_pass "sourcing test-helpers.sh unsets GROK_SESSION_ID"
else
    log_fail "sourcing test-helpers.sh leaves GROK_SESSION_ID set" \
        "got '$GROK_LEAK'; unknown-host assertions then ask instead of deny"
fi

# CR-413: a data directory named after the process id is shared by every test
# that runs under the same id. test-lang-registry.sh reassigned
# CLAUDE_PLUGIN_DATA, so its trap removed the second directory and left the
# first one holding session-state.json, and a later test with the same id read
# those findings as its own. Two test bodies are forced under one process id
# here: subshells keep their parent's id, and each unsets the double-source
# guard so the helpers run their setup again.
COLLISION_PROBE=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-collision.XXXXXX") || exit 1
COLLISION_READ=$(
    env -u CLAUDE_PLUGIN_DATA -u _TEST_HELPERS_LOADED bash -c '
        ( unset _TEST_HELPERS_LOADED; source "$1" >/dev/null 2>&1
          echo "marker-from-a" > "$CLAUDE_PLUGIN_DATA/session-state.json"
          printf "%s" "$CLAUDE_PLUGIN_DATA" > "$2/first-dir"
          export CLAUDE_PLUGIN_DATA="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-reassigned.XXXXXX")"
          exit 0 )
        [[ -e "$(cat "$2/first-dir")" ]] && echo "first-dir-survived"
        ( unset _TEST_HELPERS_LOADED; source "$1" >/dev/null 2>&1
          cat "$CLAUDE_PLUGIN_DATA/session-state.json" 2>/dev/null )
    ' _ "$ROOT_DIR/tests/lib/test-helpers.sh" "$COLLISION_PROBE"
)
if [[ "$COLLISION_READ" == *"marker-from-a"* ]]; then
    log_fail "a second test under the same process id reads the first test's session state" \
        "B read '$COLLISION_READ' from the data directory A left behind"
else
    log_pass "a second test under the same process id starts from an empty data directory"
fi
if [[ -s "$COLLISION_PROBE/first-dir" && "$COLLISION_READ" != *"first-dir-survived"* ]]; then
    log_pass "cleanup_test_env removes the helpers' directory after a test reassigned CLAUDE_PLUGIN_DATA"
else
    log_fail "the helpers' data directory survives a test that reassigned CLAUDE_PLUGIN_DATA" \
        "'$(cat "$COLLISION_PROBE/first-dir" 2>/dev/null)' still existed once A exited"
fi
rm -rf "$COLLISION_PROBE"

# A directory named after the process id is the collision above waiting to
# happen, so a new one is refused. The scan takes its root so it can be seen
# red on a planted tree before it is trusted green on the real one. Fixtures
# are excluded: a PHP fixture may hold a variable variable legitimately.
scan_pid_names() {
    grep -rnE '[-_]\$\$' "$1" --include='*.sh' --exclude-dir=fixtures 2>/dev/null
}

PLANTED_TREE=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-pid-scan.XXXXXX") || exit 1
mkdir -p "$PLANTED_TREE/core"
printf '#!/usr/bin/env bash\nWORK="/tmp/craftsman-x-%s"\n' '$$' > "$PLANTED_TREE/core/test-planted.sh"
PLANTED_HITS=$(scan_pid_names "$PLANTED_TREE")
if [[ "$PLANTED_HITS" == *"core/test-planted.sh:2:"* ]]; then
    log_pass "the process-id name scan reports a planted name with its file and line"
else
    log_fail "the process-id name scan misses a planted name" "got '${PLANTED_HITS}'"
fi
rm -rf "$PLANTED_TREE"

REAL_HITS=$(scan_pid_names "$ROOT_DIR/tests")
if [[ -z "$REAL_HITS" ]]; then
    log_pass "no test names a directory or a file after its process id"
else
    log_fail "tests name directories or files after their process id, use mktemp" \
        "$(printf '%s' "$REAL_HITS" | head -5 | tr '\n' ' ')"
fi

# CR-415: the pipeline fell back to /tmp/craftsman-report-<pid>.json and wrote
# its report through a link planted there. In ci/ and hooks/ a staging name
# joined with a dot counts too (`$target.tmp.<pid>`), and a comment does not.
scan_code_pid_names() {
    grep -rnE '[-_./]\$\$|\$\$[-_.]' "$1" --include='*.sh' 2>/dev/null \
        | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'
}

PLANTED_TREE=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-pid-scan.XXXXXX") || exit 1
mkdir -p "$PLANTED_TREE/lib"
printf '#!/usr/bin/env bash\n# a name built from %s is refused\ncp a "$out.tmp.%s"\n' '$$' '$$' > "$PLANTED_TREE/lib/planted.sh"
PLANTED_HITS=$(scan_code_pid_names "$PLANTED_TREE")
if [[ "$PLANTED_HITS" == *"lib/planted.sh:3:"* && "$PLANTED_HITS" != *"planted.sh:2:"* ]]; then
    log_pass "the code scan reports a staging name built from the process id, and not a comment naming one"
else
    log_fail "the code scan on a planted tree" "expected line 3 only, got '${PLANTED_HITS}'"
fi
rm -rf "$PLANTED_TREE"

CODE_HITS=$( (scan_code_pid_names "$ROOT_DIR/ci"; scan_code_pid_names "$ROOT_DIR/hooks") | sed "s|^$ROOT_DIR/||")
if [[ -z "$CODE_HITS" ]]; then
    log_pass "nothing under ci/ nor hooks/ names a file after its process id"
else
    log_fail "ci/ or hooks/ name files after their process id, use mktemp" \
        "$(printf '%s' "$CODE_HITS" | head -5 | tr '\n' ' ')"
fi

# CR-204 F10: a test whose cd fails stops, and no test commits in the
# repository it lives in. Witnessed on a throwaway repository that carries a
# copy of the helpers, so a guard that fails costs nothing real.
GUARD_REPO=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-guard.XXXXXX") || exit 1
mkdir -p "$GUARD_REPO/tests/lib"
cp "$ROOT_DIR/tests/lib/test-helpers.sh" "$GUARD_REPO/tests/lib/"; mkdir -p "$GUARD_REPO/hooks"; cp -R "$ROOT_DIR/hooks/lib" "$GUARD_REPO/hooks/"
command git -C "$GUARD_REPO" init -q && command git -C "$GUARD_REPO" add -A && command git -C "$GUARD_REPO" commit -qm base
GUARD_HEAD=$(command git -C "$GUARD_REPO" rev-parse HEAD)
GUARD_OUT=$(builtin cd "$GUARD_REPO" && bash -c 'source tests/lib/test-helpers.sh; cd /nonexistent-craftsman-dir; echo REACHED > canary.txt; git add -A; git commit -qm add' 2>&1; echo "rc=$?")
if [[ "$GUARD_OUT" == *"rc=97"* && ! -e "$GUARD_REPO/canary.txt" && "$(command git -C "$GUARD_REPO" rev-parse HEAD)" == "$GUARD_HEAD" ]]; then
    log_pass "a failed cd inside the repository stops the test before it writes or commits there"
else
    log_fail "failed cd guard" "$(printf '%s' "$GUARD_OUT" | tr '\n' ' ' | cut -c1-160)"
fi
GUARD_OUT=$(builtin cd "$GUARD_REPO" && bash -c 'source tests/lib/test-helpers.sh; git commit -q --allow-empty -m add' 2>&1; echo "rc=$?")
if [[ "$GUARD_OUT" == *"rc=97"* && "$(command git -C "$GUARD_REPO" rev-parse HEAD)" == "$GUARD_HEAD" ]]; then
    log_pass "a git commit inside the repository the helpers live in is refused"
else
    log_fail "git write guard" "$(printf '%s' "$GUARD_OUT" | tr '\n' ' ' | cut -c1-160)"
fi
rm -rf "$GUARD_REPO"

if [[ "${CRAFTSMAN_ISOLATION_AUDIT:-0}" != "1" ]]; then
    echo ""
    echo "Suite isolation audit skipped (costs a full suite run)."
    echo "Run it with: CRAFTSMAN_ISOLATION_AUDIT=1 bash tests/core/test-suite-isolation.sh"
    test_summary
fi

echo ""
echo "=== Every subtest leaves the checkout and ~/.claude as it found them ==="

# The same list the runner uses, read from the runner so the two cannot drift.
# Read in a loop rather than with mapfile: mapfile is bash 4+, and stock macOS
# ships bash 3.2, which is the platform this audit most needs to run on.
SUBTESTS=()
while IFS= read -r subtest; do
    [[ -n "$subtest" ]] && SUBTESTS+=("$subtest")
done < <(
    grep -oE 'run_subtest "[^"]+" "\$SCRIPT_DIR/[^"]+"' "$ROOT_DIR/tests/run-tests.sh" \
        | sed 's/.*\$SCRIPT_DIR\///; s/"$//'
)

if [[ ${#SUBTESTS[@]} -eq 0 ]]; then
    log_fail "no subtest found in run-tests.sh" \
        "the audit below would pass without running anything"
    test_summary
fi
log_pass "found ${#SUBTESTS[@]} subtest(s) to audit"

# A signature of everything a subtest could plausibly disturb: the working
# tree as git sees it, and the top level of ~/.claude.
state_signature() {
    git -C "$ROOT_DIR" status --porcelain
    echo "---"
    find "${HOME}/.claude" -maxdepth 1 -type f -exec sh -c \
        'printf "%s %s\n" "$(shasum -a 256 "$1" | cut -d" " -f1)" "$1"' _ {} \; 2>/dev/null | sort
    echo "---"
    # The metrics databases live four levels down, so the maxdepth 1 sweep
    # above never saw them. That is how this audit reported every subtest
    # clean while the suite was writing its fixtures into production metrics.
    find "${HOME}/.claude/plugins/data" -name '*.db' -exec sh -c \
        'printf "%s %s\n" "$(shasum -a 256 "$1" | cut -d" " -f1)" "$1"' _ {} \; 2>/dev/null | sort
}

OFFENDERS=()
for rel in "${SUBTESTS[@]}"; do
    script="$ROOT_DIR/tests/$rel"
    [[ -f "$script" ]] || continue

    before=$(state_signature)
    bash "$script" >/dev/null 2>&1
    after=$(state_signature)

    if [[ "$before" == "$after" ]]; then
        log_pass "$rel leaves no trace"
    else
        OFFENDERS+=("$rel")
        log_fail "$rel mutates shared state" \
            "$(diff <(printf '%s' "$before") <(printf '%s' "$after") | head -6 | tr '\n' ' ')"
    fi
done

echo ""
if [[ ${#OFFENDERS[@]} -eq 0 ]]; then
    echo "No subtest mutates shared state: the suite's result cannot depend on order."
else
    echo "Order-dependent surface: ${OFFENDERS[*]}"
fi

test_summary
