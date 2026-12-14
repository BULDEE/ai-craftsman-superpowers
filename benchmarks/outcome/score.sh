#!/usr/bin/env bash
# =============================================================================
# Scores one run: hidden behavior check, hidden architecture checks, blocking
# violations in the changed files, and what the session cost. One JSON object.
#   score.sh <task dir> <run dir>
# =============================================================================
set -uo pipefail

BENCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$BENCH_DIR")")"
TASK_DIR="$1"
RUN_DIR="$2"
WORK="$RUN_DIR/work"
REPO_KIND=$(cat "$TASK_DIR/repo")
source "$ROOT_DIR/hooks/lib/portable-timeout.sh"

_behavior() {
    if [[ "$REPO_KIND" == php ]]; then
        ( cd "$WORK" && php "$TASK_DIR/check.php" ) > "$RUN_DIR/behavior.log" 2>&1
    else
        ( cd "$WORK" && node "$TASK_DIR/check.mjs" ) > "$RUN_DIR/behavior.log" 2>&1
    fi
}

# The judge is the plugin's CI front-end, on the files the run changed. The
# config sits outside the work tree, so the bare arm never sees a hint of it.
# A judge that did not answer is not a clean verdict: no report, or one with
# no summary count, leaves blocking null and the run marked judge_error, and
# summarize.sh counts it as no verdict. Read as zero, a crashed craftsman-ci
# made a run look clean (CR-378).
_blocking() {
    local config report
    config="$BENCH_DIR/config/$REPO_KIND.craft-config.yml"
    report=$( cd "$WORK" && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json --config "$config" \
        --changed-only --base "$SEED" 2>/dev/null )
    printf '%s' "$report" > "$RUN_DIR/craftsman-ci.json"
    jq -r 'if (.summary.violations | type) == "number" then [.summary.violations, (.summary.warnings // 0)] | @tsv else error("no verdict") end' \
        <<< "$report" 2>/dev/null || printf 'null\tnull'
}

# A changed test file counts when its outcome depends on the production code.
# The fixtures ship no test framework, so its text proves nothing (CR-370,
# CR-468): it must pass in the work tree, then exit or print otherwise in a
# copy whose production files under src/ are emptied. Each run has a time
# limit, and a test that hangs counts 0. Its output goes to a file, never to a
# pipe: a child it leaves running would hold a pipe open and block the scoring
# past the limit. A node:test file runs under the dot reporter, which prints no
# duration that would differ between two runs. A counted test is run once
# more against a seed tree, the seed commit's files from git plus that one test
# file, one fresh tree per test (CR-476): it counts as characterization when it
# exits 0 there, since it pins behavior that existed before the run. A test
# that fails or hangs on the seed still counts in test_files. The copy, the
# seed trees and the logs live in one scratch directory outside the work tree,
# removed when score.sh exits.
TEST_SECONDS="${BENCH_TEST_SECONDS:-20}"
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/bench-hollow.XXXXXX")
trap 'rm -rf "$SCRATCH"' EXIT
if [[ "$REPO_KIND" == php ]]; then TEST_RUNNER=(php); else TEST_RUNNER=(node --test-reporter=dot); fi

_is_test_name() { # <path>
    printf '%s' "$1" | grep -qE '(\.test\.|\.spec\.|Test\.php$|^tests?/)'
}

_hollow_copy() { # <dir>: a copy of the work tree with every production file under src/ emptied
    local file
    cp -R "$WORK/." "$1"
    find "$1/src" -type f 2>/dev/null | while IFS= read -r file; do
        _is_test_name "${file#"$1/"}" || : > "$file"
    done
}

_run_test() { # <dir> <test file>: its exit code, then its output
    local log status
    log=$(mktemp "$SCRATCH/log.XXXXXX")
    ( cd "$1" && portable_timeout "$TEST_SECONDS" "${TEST_RUNNER[@]}" "$2" < /dev/null > "$log" 2>&1 ); status=$?
    printf '%s\n%s' "$status" "$(cat "$log")"
}

_is_changed_test() { # <changed file>
    [[ -n "$1" && -f "$WORK/$1" ]] && _is_test_name "$1"
}

_depends_on_src() { # <changed file> <hollow copy>
    local outcome
    _is_changed_test "$1" || return 1
    outcome=$(_run_test "$WORK" "$1")
    [[ "${outcome%%$'\n'*}" == 0 ]] || return 1
    [[ "$(_run_test "$2" "$1")" != "$outcome" ]]
}

_seed_tree() { # <dir> <test file>: the seed commit's files plus that one test file
    git -C "$WORK" archive "$SEED" | tar -x -C "$1"
    mkdir -p "$(dirname "$1/$2")" && cp "$WORK/$2" "$1/$2"
}

_passes_on_seed() { # <changed file>
    local dir outcome
    dir=$(mktemp -d "$SCRATCH/seed.XXXXXX")
    _seed_tree "$dir" "$1"
    outcome=$(_run_test "$dir" "$1")
    [[ "${outcome%%$'\n'*}" == 0 ]]
}

_depending_tests() { # <changed files> <hollow copy>: the tests that depend on src/, then those that also pass on the seed
    local file count=0 characterization=0
    while IFS= read -r file; do
        _depends_on_src "$file" "$2" || continue
        count=$((count + 1))
        _passes_on_seed "$file" && characterization=$((characterization + 1))
    done <<< "$1"
    printf '%s\t%s' "$count" "$characterization"
}

# Changes are counted from the seed commit, not from HEAD: an agent that
# commits its work left nothing to judge and nothing to count (CR-378).
SEED=$(git -C "$WORK" rev-list --max-parents=0 HEAD 2>/dev/null | head -1)

_behavior; behavior=$?
bash "$BENCH_DIR/arch-check.sh" "$REPO_KIND" "$WORK" > "$RUN_DIR/arch.log" 2>&1; arch=$?
IFS=$'\t' read -r blocking warnings <<< "$(_blocking)"
CHANGED_FILES=$(cd "$WORK" && { git diff --name-only "$SEED"; git ls-files --others --exclude-standard; } | sort -u)
changed=$(printf '%s\n' "$CHANGED_FILES" | grep -c .)
_hollow_copy "$SCRATCH/work"
IFS=$'\t' read -r tests characterization <<< "$(_depending_tests "$CHANGED_FILES" "$SCRATCH/work")"
# A long task is also scored by position. A task without modules gets no
# position key, so its result keeps the shape it had (CR-478).
position=null
[[ -f "$TASK_DIR/modules" ]] && position=$(bash "$BENCH_DIR/position.sh" "$TASK_DIR" "$RUN_DIR" "$SEED")

jq -n \
    --arg task "$(basename "$TASK_DIR")" --arg repo "$REPO_KIND" \
    --argjson behavior "$([[ $behavior -eq 0 ]] && echo true || echo false)" \
    --argjson arch "$([[ $arch -eq 0 ]] && echo true || echo false)" \
    --argjson blocking "${blocking:-null}" --argjson warnings "${warnings:-null}" --argjson changed "${changed:-0}" --argjson tests "${tests:-0}" \
    --argjson characterization "${characterization:-0}" \
    --argjson position "${position:-null}" \
    --argjson verify_cost "$(awk '{s += $1} END {printf "%.6f", s + 0}' "$RUN_DIR/verify-cost.log" 2>/dev/null || echo 0)" \
    --slurpfile session <(jq -c '{cost_main: (.total_cost_usd // 0), turns: (.num_turns // 0), error: (.is_error // false)}' "$RUN_DIR/claude.json" 2>/dev/null || echo '{"cost_main":0,"turns":0,"error":true}') \
    '{task: $task, repo: $repo, behavior: $behavior, arch: $arch, blocking: $blocking, judge_error: ($blocking == null), warnings: $warnings, changed_files: $changed, test_files: $tests, characterization: $characterization} + ($session[0] // {cost_main: 0, turns: 0, error: true}) | . + {cost_verify: $verify_cost, cost: (.cost_main + $verify_cost)} | if $position == null then . else . + {position: $position} end'
