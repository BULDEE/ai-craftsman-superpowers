#!/usr/bin/env bash
# =============================================================================
# Seeded-defect canary of the final Haiku review (CR-349, follows CR-338)
# CR-338 rewired agent-final-review.sh to read the files the session wrote.
# Whether the review then finds anything was never measured: this runs the
# real hook, through the real model, on ten one-defect fixtures in the three
# categories its prompt names, plus two clean controls.
#
# A seeded case counts as caught when the hook wakes the session (exit 2) and
# a finding names the seeded file with a word of the expected category. A
# control passes when the hook does not wake the session.
#
# Costs twelve headless model calls, so it is not part of tests/run-tests.sh.
# Exit criterion of CR-349: 7 of 10 caught, else the review code is removed.
#
#   bash tests/canary/haiku-review-canary.sh [report file]
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
FIXTURES="$ROOT_DIR/tests/fixtures/haiku-canary"
REPORT="${1:-${TMPDIR:-/tmp}/haiku-canary-report.md}"
THRESHOLD=7

command -v claude >/dev/null 2>&1 || { echo "haiku canary: no claude CLI, nothing measured." >&2; exit 2; }

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-haiku-canary.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

_prepare() { # <case> -> project dir on stdout
    local case_name="$1" project="$WORK/$1"
    cp -R "$FIXTURES/$case_name" "$project"
    rm -f "$project/expect"
    printf 'stack: fullstack\n' > "$project/.craft-config.yml"
    ( cd "$project" && git init -q && git add -A \
        && git -c user.name=canary -c user.email=canary@example.invalid commit -qm seed ) >/dev/null 2>&1
    printf '%s' "$project"
}

_run_case() { # <case>: writes <case>.verdict and <case>.out under $WORK
    local case_name="$1" project session writes
    project=$(_prepare "$case_name")
    session="canary-${case_name}"
    writes=$(cd "$project" && CLAUDE_PLUGIN_DATA="$WORK/data" bash -c '
        source "$1/hooks/lib/session-files.sh"
        session_files_bind "{\"session_id\":\"$2\"}"
        session_file session-writes' _ "$ROOT_DIR" "$session")
    mkdir -p "$(dirname "$writes")"
    find "$project/src" -type f | sort > "$writes"
    ( cd "$project" && printf '{"session_id":"%s","hook_event_name":"Stop","cwd":"%s"}' "$session" "$project" \
        | env -u CRAFTSMAN_HEADLESS_VERIFY CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" \
            CLAUDE_PLUGIN_OPTION_strictness=strict CRAFTSMAN_DISABLED_HOOKS= \
            bash "$ROOT_DIR/hooks/agent-final-review.sh" > "$WORK/$case_name.out" 2>&1 )
    echo $? > "$WORK/$case_name.verdict"
}

_caught() { # <case>: 0 when the finding names the file and its category
    local case_name="$1" expect file pattern
    expect=$(head -1 "$FIXTURES/$case_name/expect")
    file="${expect%%|*}"
    pattern="${expect#*|}"
    [[ "$(cat "$WORK/$case_name.verdict")" == 2 ]] || return 1
    grep -F "$(basename "$file")" "$WORK/$case_name.out" | grep -qiE "$pattern"
}

CASES=$(cd "$FIXTURES" && ls -d */ | tr -d '/')
for case_name in $CASES; do
    _run_case "$case_name" &
done
wait

caught=0; seeded=0; controls_ok=0; controls=0
{
    echo "# Haiku final review canary, $(date -u +%Y-%m-%dT%H:%MZ)"
    echo ""
    echo "Model: ${CRAFTSMAN_VERIFY_MODEL:-the plugin default}. One hook run per case."
    echo ""
    echo "| Case | Expected | Exit | Result |"
    echo "|------|----------|------|--------|"
} > "$REPORT"
for case_name in $CASES; do
    expect=$(head -1 "$FIXTURES/$case_name/expect")
    exit_code=$(cat "$WORK/$case_name.verdict")
    if [[ "$expect" == CLEAN ]]; then
        controls=$((controls + 1))
        if [[ "$exit_code" != 2 ]]; then result="quiet"; controls_ok=$((controls_ok + 1)); else result="FALSE ALARM"; fi
    else
        seeded=$((seeded + 1))
        if _caught "$case_name"; then result="caught"; caught=$((caught + 1)); else result="MISSED"; fi
    fi
    echo "| $case_name | ${expect%%|*} | $exit_code | $result |" >> "$REPORT"
done
{
    echo ""
    echo "Seeded defects caught: ${caught} of ${seeded} (threshold ${THRESHOLD}). Clean controls quiet: ${controls_ok} of ${controls}."
    echo ""
    echo "## Raw hook output"
    for case_name in $CASES; do
        echo ""
        echo "### $case_name"
        echo '```'
        cat "$WORK/$case_name.out"
        echo '```'
    done
} >> "$REPORT"

echo "Seeded defects caught: ${caught} of ${seeded}. Clean controls quiet: ${controls_ok} of ${controls}. Report: ${REPORT}"
[[ $caught -ge $THRESHOLD ]]
