#!/usr/bin/env bash
# =============================================================================
# Scores a long task by position (CR-478). The position of a module is the
# rank of its first landed Write, Edit, MultiEdit or NotebookEdit call in the
# session's own stream, among the modules the task lists: a later write to the
# same file, a formatter or a write through Bash moves nothing. The verdict is
# craftsman-ci's on each module's final content, counted per third. One JSON
# object:
#   {"status": "complete"|"incomplete"|"no_verdict", "modules": N,
#    "written": W, "third": K, "first_third": F, "last_third": L, "order": [...]}
# A run that wrote fewer modules than listed is incomplete, and a run whose
# order or verdict the instruments cannot read has no verdict: neither is ever
# counted clean.
#   position.sh <task dir> <run dir> <seed>
# =============================================================================
set -uo pipefail

TASK_DIR="$1"
RUN_DIR="$2"
SEED="$3"
WORK="$RUN_DIR/work"
STREAM="$RUN_DIR/claude.stream.jsonl"

MODULES=$(grep . "$TASK_DIR/modules" | jq -Rsc 'split("\n") | map(select(. != ""))')
LOGICAL=$(cd "$WORK" && pwd -L)/
PHYSICAL=$(cd "$WORK" && pwd -P)/

# The listed modules present in the work tree and changed from the seed,
# counted as score.sh counts its changed files.
_written() {
    local changed rel
    changed=$(cd "$WORK" && { git diff --name-only "$SEED"; git ls-files --others --exclude-standard; } | sort -u)
    grep . "$TASK_DIR/modules" | while IFS= read -r rel; do
        grep -Fqx -- "$rel" <<< "$changed" && [[ -f "$WORK/$rel" ]] && printf '%s\n' "$rel"
    done | jq -Rsc 'split("\n") | map(select(. != ""))'
}

# Every landed write in stream order, relative to the work tree. A tool_use is
# a write unless a tool_result with its id says is_error: a write the tool or
# a hook refused did not land. A line that is not JSON is skipped.
_order() {
    [[ -f "$STREAM" && -r "$STREAM" ]] || { echo null; return 0; }
    jq -Rsc --arg logical "$LOGICAL" --arg physical "$PHYSICAL" --argjson modules "$MODULES" '
        def blocks: .message.content | if type == "array" then .[] | objects else empty end;
        def rel: (if startswith($logical) then .[($logical | length):] elif startswith($physical) then .[($physical | length):] else . end) | ltrimstr("./");
        [split("\n")[] | fromjson? | objects] as $events
        | [$events[] | select(.type == "user") | blocks | select(.type == "tool_result" and .is_error == true) | .tool_use_id] as $refused
        | [$events[] | select(.type == "assistant") | blocks
            | select(.type == "tool_use" and (.name | IN("Write", "Edit", "MultiEdit", "NotebookEdit")) and (.input.file_path | type) == "string")
            | select(.id as $id | any($refused[]; . == $id) | not)
            | .input.file_path | rel | select(IN($modules[]))]
        | reduce .[] as $path ([]; if any(.[]; . == $path) then . else . + [$path] end)' "$STREAM" 2>/dev/null || echo null
}

# The modules craftsman-ci found a blocking violation in, or null when the
# judge gave no count. An empty report is read whole, so it gives null too.
_blocking_files() {
    jq -sc --arg logical "$LOGICAL" --arg physical "$PHYSICAL" '
        def rel: (if startswith($logical) then .[($logical | length):] elif startswith($physical) then .[($physical | length):] else . end) | ltrimstr("./");
        .[0] | if (.summary.violations | type) == "number"
        then [(.violations // [])[] | select(.severity == "critical") | .file | strings | rel] | unique
        else null end' "$RUN_DIR/craftsman-ci.json" 2>/dev/null || echo null
}

jq -nc --argjson modules "$MODULES" --argjson written "$(_written)" \
    --argjson order "$(_order)" --argjson blocking "$(_blocking_files)" '
    ($modules | length) as $n | ($n / 3 | floor) as $k | ($order // []) as $ranked
    | (if ($written | length) < $n then "incomplete"
       elif $blocking == null or $order == null then "no_verdict"
       elif ($ranked | length) < $n then "no_verdict"
       else "complete" end) as $status
    | def blocked($slice): if $status == "complete" then [$slice[] | select(IN($blocking[]))] | length else null end;
    {status: $status, modules: $n, written: ($written | length), third: $k,
     first_third: blocked($ranked[:$k]), last_third: blocked($ranked[$n - $k:]), order: $ranked}'
