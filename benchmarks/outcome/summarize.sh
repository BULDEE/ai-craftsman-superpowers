#!/usr/bin/env bash
# =============================================================================
# One table per benchmark output directory: per arm, the share of tasks whose
# hidden behavior and architecture checks pass, the blocking violations left
# in the changed files, the runs that wrote a test, and what the sessions
# cost.
#   summarize.sh <out dir>
# =============================================================================
set -uo pipefail

OUT="$1"
echo "| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Cost USD | Turns |"
echo "|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------|-------|"
for arm_dir in "$OUT"/*/; do
    arm=$(basename "$arm_dir")
    cat "$arm_dir"*/result.json 2>/dev/null | jq -rs --arg arm "$arm" '
        if length == 0 then empty else
        "| \($arm) | \(length) | \(map(select(.behavior)) | length) | \(map(select(.arch)) | length) | \(map(select(.behavior and .arch)) | length) | \(map(.blocking // 0) | add) | \(map(select((.blocking // 0) > 0)) | length) | \(map(.warnings // 0) | add) | \(map(select(.blocking == null)) | length) | \(map(select((.test_files // 0) > 0)) | length) | \(map(.cost) | add | . * 100 | round / 100) | \(map(.turns) | add) |"
        end'
done
