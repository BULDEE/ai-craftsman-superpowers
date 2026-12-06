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

# A test file counts when it asserts something: an empty or placeholder test
# file earned the same credit as a real one (CR-370).
_is_asserting_test() { # <changed file>
    [[ -n "$1" && -f "$WORK/$1" ]] || return 1
    printf '%s' "$1" | grep -qE '(\.test\.|\.spec\.|Test\.php$|^tests?/)' || return 1
    grep -qE '(assert[A-Za-z]*\(|expect\(|\$this->assert|assert\.)' "$WORK/$1"
}

_asserting_tests() {
    local file count=0
    while IFS= read -r file; do
        _is_asserting_test "$file" && count=$((count + 1))
    done <<< "$1"
    printf '%s' "$count"
}

# Changes are counted from the seed commit, not from HEAD: an agent that
# commits its work left nothing to judge and nothing to count (CR-378).
SEED=$(git -C "$WORK" rev-list --max-parents=0 HEAD 2>/dev/null | head -1)

_behavior; behavior=$?
bash "$BENCH_DIR/arch-check.sh" "$REPO_KIND" "$WORK" > "$RUN_DIR/arch.log" 2>&1; arch=$?
IFS=$'\t' read -r blocking warnings <<< "$(_blocking)"
CHANGED_FILES=$(cd "$WORK" && { git diff --name-only "$SEED"; git ls-files --others --exclude-standard; } | sort -u)
changed=$(printf '%s\n' "$CHANGED_FILES" | grep -c .)
tests=$(_asserting_tests "$CHANGED_FILES")

jq -n \
    --arg task "$(basename "$TASK_DIR")" --arg repo "$REPO_KIND" \
    --argjson behavior "$([[ $behavior -eq 0 ]] && echo true || echo false)" \
    --argjson arch "$([[ $arch -eq 0 ]] && echo true || echo false)" \
    --argjson blocking "${blocking:-null}" --argjson warnings "${warnings:-null}" --argjson changed "${changed:-0}" --argjson tests "${tests:-0}" \
    --argjson verify_cost "$(awk '{s += $1} END {printf "%.6f", s + 0}' "$RUN_DIR/verify-cost.log" 2>/dev/null || echo 0)" \
    --slurpfile session <(jq -c '{cost_main: (.total_cost_usd // 0), turns: (.num_turns // 0), error: (.is_error // false)}' "$RUN_DIR/claude.json" 2>/dev/null || echo '{"cost_main":0,"turns":0,"error":true}') \
    '{task: $task, repo: $repo, behavior: $behavior, arch: $arch, blocking: $blocking, judge_error: ($blocking == null), warnings: $warnings, changed_files: $changed, test_files: $tests} + ($session[0] // {cost_main: 0, turns: 0, error: true}) | . + {cost_verify: $verify_cost, cost: (.cost_main + $verify_cost)}'
