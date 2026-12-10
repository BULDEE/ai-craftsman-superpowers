#!/usr/bin/env bash
# =============================================================================
# Seeded-defect canary of the final Haiku review (CR-349, follows CR-338)
# CR-338 rewired agent-final-review.sh to read the files the session wrote.
# Whether the review then finds anything was never measured: this runs the
# real hook, through the real model, on ten one-defect fixtures in the three
# categories its prompt names, plus two clean controls.
#
# A seeded case counts as caught when the hook wakes the session (exit 2) and
# a finding names the seeded file in the expected category, the one the
# plugin records and shows (`haiku_finding_rule` on the finding the shape
# filter kept). A finding on the right file in another category is WRONG
# CATEGORY: a word match on the whole line credited a missing-test finding as
# a controller finding because the file was called refund-controller.ts, and
# a finding the filter dropped was credited from the raw output (CR-371). A
# control passes when the model answered CLEAN. Each case also reports the
# verdict the hook recorded (CR-363): a model that said nothing exits 0 like
# a clean review, and only the record tells "clean" from "unavailable".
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

# The filter and the classifier the hooks use, so the score is what reaches
# the session and the metrics, not what the model happened to write.
# shellcheck source=../../hooks/lib/haiku-verify.sh
source "$ROOT_DIR/hooks/lib/haiku-verify.sh"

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

# The verdict the hook recorded for this case, or "none" when it stepped aside
# before asking the model. Each case has its own data directory, so the
# database holds this case's run and nothing else.
_recorded_verdict() { # <data dir>
    local db
    db=$(find "$1" -name metrics.db 2>/dev/null | head -1)
    [[ -n "$db" ]] || { echo none; return 0; }
    python3 - "$db" <<'PY'
import sqlite3, sys
row = sqlite3.connect(sys.argv[1]).execute(
    "SELECT verdict FROM haiku_runs WHERE hook = 'agent-final-review' ORDER BY rowid DESC LIMIT 1").fetchone()
print(row[0] if row else "none")
PY
}

_run_case() { # <case>: writes <case>.verdict and <case>.out under $WORK, its data under data-<case>
    local case_name="$1" project session writes data="$WORK/data-$1"
    project=$(_prepare "$case_name")
    session="canary-${case_name}"
    writes=$(cd "$project" && CLAUDE_PLUGIN_DATA="$data" bash -c '
        source "$1/hooks/lib/session-files.sh"
        session_files_bind "{\"session_id\":\"$2\"}"
        session_file session-writes' _ "$ROOT_DIR" "$session")
    mkdir -p "$(dirname "$writes")"
    find "$project/src" -type f | sort > "$writes"
    ( cd "$project" && printf '{"session_id":"%s","hook_event_name":"Stop","cwd":"%s"}' "$session" "$project" \
        | env -u CRAFTSMAN_HEADLESS_VERIFY CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$data" \
            CLAUDE_PLUGIN_OPTION_strictness=strict CRAFTSMAN_DISABLED_HOOKS= CLAUDE_PLUGIN_OPTION_AGENT_HOOKS=true \
            bash "$ROOT_DIR/hooks/agent-final-review.sh" > "$WORK/$case_name.out" 2>&1 )
    echo $? > "$WORK/$case_name.verdict"
}

_result() { # <case> <expect>: one word for the table, the model's silence named
    case "$(_recorded_verdict "$WORK/data-$1"):$2" in
        unavailable:*) echo "MODEL SILENT" ;;
        none:*) echo "NOT RUN" ;;
        clean:CLEAN) echo quiet ;;
        *:CLEAN) echo "FALSE ALARM" ;;
        *) _caught "$1" ;;
    esac
}

_caught() { # <case>: caught, WRONG CATEGORY or MISSED, judged on what the plugin kept
    local case_name="$1" expect file category line found=MISSED
    expect=$(head -1 "$FIXTURES/$case_name/expect")
    file="${expect%%|*}"
    category="${expect#*|}"
    [[ "$(cat "$WORK/$case_name.verdict")" == 2 ]] || { echo MISSED; return 0; }
    while IFS= read -r line; do
        [[ "$line" == *"$(basename "$file")":* ]] || continue
        [[ "$(haiku_finding_rule "$line")" == "$category" ]] && { echo caught; return 0; }
        found="WRONG CATEGORY"
    done < <(haiku_findings "$(cat "$WORK/$case_name.out")")
    echo "$found"
}

CASES=$(cd "$FIXTURES" && ls -d */ | tr -d '/')
for case_name in $CASES; do
    _run_case "$case_name" &
done
wait

{
    echo "# Haiku final review canary, $(date -u +%Y-%m-%dT%H:%MZ)"
    echo ""
    echo "Model: ${CRAFTSMAN_VERIFY_MODEL:-the plugin default}. One hook run per case."
    echo ""
    echo "| Case | Expected | Exit | Recorded | Result |"
    echo "|------|----------|------|----------|--------|"
} > "$REPORT"
for case_name in $CASES; do
    expect=$(head -1 "$FIXTURES/$case_name/expect")
    echo "| $case_name | ${expect%%|*} | $(cat "$WORK/$case_name.verdict") | $(_recorded_verdict "$WORK/data-$case_name") | $(_result "$case_name" "$expect") |" >> "$REPORT"
done
# The counts are read back from the table, so the summary cannot say what
# the rows do not.
_count() { grep -c "$1" "$REPORT"; }
caught=$(_count '| caught |$'); controls_ok=$(_count '| quiet |$')
silent=$(_count '| MODEL SILENT |$'); not_run=$(_count '| NOT RUN |$')
wrong=$(_count '| WRONG CATEGORY |$')
controls=$(_count '^| [^|]* | CLEAN |'); seeded=$(( $(_count '^| [0-9c]') - controls ))
{
    echo ""
    echo "Seeded defects caught: ${caught} of ${seeded} (threshold ${THRESHOLD}). Wrong category: ${wrong}. Clean controls quiet: ${controls_ok} of ${controls}. Model silent: ${silent}. Not run: ${not_run}."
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

echo "Seeded defects caught: ${caught} of ${seeded}. Wrong category: ${wrong}. Clean controls quiet: ${controls_ok} of ${controls}. Model silent: ${silent}. Not run: ${not_run}. Report: ${REPORT}"
[[ $caught -ge $THRESHOLD ]]
