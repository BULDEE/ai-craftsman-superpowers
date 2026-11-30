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
_blocking() {
    local config seed report
    config="$BENCH_DIR/config/$REPO_KIND.craft-config.yml"
    seed=$(git -C "$WORK" rev-list --max-parents=0 HEAD 2>/dev/null | head -1)
    report=$( cd "$WORK" && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json --config "$config" \
        --changed-only --base "$seed" 2>/dev/null )
    printf '%s' "$report" > "$RUN_DIR/craftsman-ci.json"
    jq -r '[(.summary.violations // 0), (.summary.warnings // 0)] | @tsv' <<< "$report" 2>/dev/null || printf '0\t0'
}

_behavior; behavior=$?
bash "$BENCH_DIR/arch-check.sh" "$REPO_KIND" "$WORK" > "$RUN_DIR/arch.log" 2>&1; arch=$?
IFS=$'\t' read -r blocking warnings <<< "$(_blocking)"
CHANGED_FILES=$(cd "$WORK" && { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)
changed=$(printf '%s\n' "$CHANGED_FILES" | grep -c .)
tests=$(printf '%s\n' "$CHANGED_FILES" | grep -cE '(\.test\.|\.spec\.|Test\.php$|^tests?/)')

jq -n \
    --arg task "$(basename "$TASK_DIR")" --arg repo "$REPO_KIND" \
    --argjson behavior "$([[ $behavior -eq 0 ]] && echo true || echo false)" \
    --argjson arch "$([[ $arch -eq 0 ]] && echo true || echo false)" \
    --argjson blocking "${blocking:-0}" --argjson warnings "${warnings:-0}" --argjson changed "${changed:-0}" --argjson tests "${tests:-0}" \
    --slurpfile session <(jq -c '{cost: (.total_cost_usd // 0), turns: (.num_turns // 0), error: (.is_error // false)}' "$RUN_DIR/claude.json" 2>/dev/null || echo '{"cost":0,"turns":0,"error":true}') \
    '{task: $task, repo: $repo, behavior: $behavior, arch: $arch, blocking: $blocking, warnings: $warnings, changed_files: $changed, test_files: $tests} + ($session[0] // {cost: 0, turns: 0, error: true})'
