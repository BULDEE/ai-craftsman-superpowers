#!/usr/bin/env bash
# =============================================================================
# One table per benchmark output directory: per arm, the share of tasks whose
# hidden behavior and architecture checks pass, the blocking violations left
# in the changed files, the runs that wrote a test, the runs whose tests pin
# behavior the seed already had, and what the sessions cost. A result written
# before score.sh measured characterization reads "not measured", never 0.
#   summarize.sh <out dir>
# =============================================================================
set -uo pipefail

OUT="$1"
echo "| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |"
echo "|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|"
for arm_dir in "$OUT"/*/; do
    arm=$(basename "$arm_dir")
    cat "$arm_dir"*/result.json 2>/dev/null | jq -rs --arg arm "$arm" '
        def characterization:
            map(select(has("characterization"))) as $held
            | ($held | map(select(.characterization > 0)) | length) as $count
            | (length - ($held | length)) as $missing
            | first((select($missing == length) | "not measured"), (select($missing == 0) | "\($count)"),
                "\($count) (\($missing) not measured)");
        if length == 0 then empty else
        "| \($arm) | \(length) | \(map(select(.behavior)) | length) | \(map(select(.arch)) | length) | \(map(select(.behavior and .arch)) | length) | \(map(.blocking // 0) | add) | \(map(select((.blocking // 0) > 0)) | length) | \(map(.warnings // 0) | add) | \(map(select(.blocking == null)) | length) | \(map(select((.test_files // 0) > 0)) | length) | \(characterization) | \(map(.cost) | add | . * 100 | round / 100) | \(map(.turns) | add) |"
        end'
done

# Repeated runs (run.sh --runs) get one row per arm and task, grouped by the
# task each result names. One run per task prints nothing more.
_runs_by_task() {
    local arm_dir
    for arm_dir in "$OUT"/*/; do
        cat "$arm_dir"*/result.json 2>/dev/null | jq -c --arg arm "$(basename "$arm_dir")" '{arm: $arm, task, behavior, arch}'
    done
}

_runs_by_task | jq -rs '
    group_by([.arm, .task]) | if any(length >= 2) then
        "", "| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |",
        "|-----|------|------|---------------|-----------|-----------|",
        (.[] | "| \(.[0].arm) | \(.[0].task) | \(length) | \(map(select(.behavior)) | length) | \(map(select(.arch)) | length) | \(map(select(.behavior and .arch)) | length) |")
    else empty end'

# A long task (CR-478) adds one row per arm on the modules a run wrote, by
# third. Only a complete run adds to a blocking count, or to its "of": an
# incomplete run and one with no verdict are counted apart, never as clean.
# Results without a position print nothing more.
_positions() {
    local arm_dir
    for arm_dir in "$OUT"/*/; do
        cat "$arm_dir"*/result.json 2>/dev/null | jq -c --arg arm "$(basename "$arm_dir")" 'select(.position) | {arm: $arm, position}'
    done
}

_positions | jq -rs '
    if length == 0 then empty else
        "", "| Arm | Long-task runs | Complete | Incomplete | No verdict | First third with blocking | Last third with blocking | Runs with last-third blocking |",
        "|-----|----------------|----------|------------|------------|---------------------------|--------------------------|-------------------------------|",
        (group_by(.arm)[] | map(.position) as $runs | ($runs | map(select(.status == "complete"))) as $complete
         | "| \(.[0].arm) | \($runs | length) | \($complete | length) | \($runs | map(select(.status == "incomplete")) | length) | \($runs | map(select(.status == "no_verdict")) | length) | \($complete | map(.first_third) | add // 0) of \($complete | map(.third) | add // 0) | \($complete | map(.last_third) | add // 0) of \($complete | map(.third) | add // 0) | \($complete | map(select(.last_third > 0)) | length) |")
    end'
