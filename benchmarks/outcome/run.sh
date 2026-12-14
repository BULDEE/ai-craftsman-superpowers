#!/usr/bin/env bash
# =============================================================================
# Outcome benchmark (CR-348, ponytail gap CG-1)
# Does the plugin change the code an agent ships? Each task runs headless in
# a fresh copy of a fixture repository, once per arm:
#   bare       Claude Code with project settings only: no user CLAUDE.md, no
#              user plugin (`--setting-sources project`)
#   craftsman  the same, plus this checkout loaded with `--plugin-dir`
#   claude-md  bare, plus a CLAUDE.md in the seed holding the write ladder
#              the plugin injects (`doctrine_ladder`), and nothing else
# and every run is scored the same way, by instruments the agent never sees:
#   behavior   the task's hidden check (check.php or check.mjs)
#   arch       the repository's hidden architecture checks (arch-check.sh)
#   blocking   blocking violations craftsman-ci finds in the changed files
#
# Costs one agentic model session per task and arm. tests/meta/
# test-outcome-bench.sh runs the whole harness with a stand-in for claude, so
# the instruments are proven before any money is spent.
#
#   benchmarks/outcome/run.sh --arm bare|craftsman|claude-md
#                             [--model M] [--jobs N]
#                             [--tasks GLOB] [--runs N] [--out DIR]
# --runs N runs every task N times per arm, in <task>.<k> run directories.
#   BENCH_CLAUDE=<binary> replaces claude (the self-test uses it).
# =============================================================================
set -uo pipefail

BENCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$BENCH_DIR")")"
ARM=""
MODEL="${BENCH_MODEL:-sonnet}"
JOBS=4
TASK_GLOB="*"
RUNS=1
OUT="${TMPDIR:-/tmp}/craftsman-outcome"
CLAUDE_BIN="${BENCH_CLAUDE:-claude}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arm) ARM="$2"; shift 2 ;;
        --model) MODEL="$2"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        --tasks) TASK_GLOB="$2"; shift 2 ;;
        --runs) RUNS="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        *) echo "run.sh: unknown argument $1" >&2; exit 2 ;;
    esac
done
[[ "$ARM" == bare || "$ARM" == craftsman || "$ARM" == claude-md ]] || { echo "run.sh: --arm bare|craftsman|claude-md" >&2; exit 2; }
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || { echo "run.sh: --runs takes a positive integer, got '$RUNS'" >&2; exit 2; }

_arm_args() {
    printf '%s\n' --setting-sources project
    [[ "$ARM" == craftsman ]] && printf '%s\n' --plugin-dir "$ROOT_DIR"
}

# A task's seed/ lands before git init: its files belong to the seed commit,
# which score.sh judges from, and never count as the agent's change.
_overlay_seed() { # <task dir> <work dir>
    [[ -d "$1/seed" ]] || return 0
    cp -R "$1/seed/." "$2/"
}

# The claude-md arm's CLAUDE.md lands the same way, written from the one
# source session-start.sh reads, so the arm never holds a copy of the wording.
_overlay_claude_md() { # <work dir>
    [[ "$ARM" == claude-md ]] || return 0
    ( source "$ROOT_DIR/hooks/lib/doctrine-ladder.sh" && doctrine_ladder ) > "$1/CLAUDE.md"
}

_seed() { # <task dir> <work dir>
    mkdir -p "$2"
    cp -R "$BENCH_DIR/repos/$(cat "$1/repo")/." "$2/"
    _overlay_seed "$1" "$2"
    _overlay_claude_md "$2"
    ( cd "$2" && git init -q && git add -A \
        && git -c user.name=bench -c user.email=bench@example.invalid commit -qm seed ) >/dev/null 2>&1
}

# BENCH_TASK reaches the stand-in only: it names the task directory, which
# holds the hidden checks and the reference solution, and a real agent
# given it could read its own oracle (CR-378).
_agent_env() { # <task dir> <run dir>
    printf '%s\n' "CRAFTSMAN_VERIFY_COST_LOG=$2/verify-cost.log"
    [[ -n "${BENCH_CLAUDE:-}" ]] && printf '%s\n' "BENCH_TASK=$1"
}

# A long task (a task with a modules file) is scored by the order of its
# writes, which only the session's own event stream holds: its run records
# stream-json to claude.stream.jsonl, and the stream's last result line to
# claude.json, the session result score.sh reads for every task. A line that
# is not JSON is skipped. Every other task records the json result as before.
_agent_output() { # <task dir>
    if [[ -f "$1/modules" ]]; then printf '%s\n' --output-format stream-json --verbose; else printf '%s\n' --output-format json; fi
}

_agent_args() { # <task dir>
    printf '%s\n' --model "$MODEL" --permission-mode bypassPermissions
    _agent_output "$1"
    printf '%s\n' --max-turns 40
    _arm_args
}

_record_session() { # <task dir> <run dir>
    [[ -f "$1/modules" ]] || { mv "$2/claude.out" "$2/claude.json"; return 0; }
    mv "$2/claude.out" "$2/claude.stream.jsonl"
    jq -cR 'fromjson? | select(.type == "result")' "$2/claude.stream.jsonl" | tail -1 > "$2/claude.json"
}

_agent() { # <task dir> <run dir>
    local args=() task_env=() arg
    while IFS= read -r arg; do args+=("$arg"); done < <(_agent_args "$1")
    while IFS= read -r arg; do task_env+=("$arg"); done < <(_agent_env "$1" "$2")
    ( cd "$2/work" && env "${task_env[@]}" "$CLAUDE_BIN" -p "$(cat "$1/prompt.md")" "${args[@]}" \
        > "$2/claude.out" 2> "$2/claude.err" )
    _record_session "$1" "$2"
}

# One line per run, "<suffix>|<task dir>". The suffix is empty for a single
# run, which keeps the bare task name, and a separator other than a blank
# survives xargs -I, which drops the blanks a line starts with.
_run_lines() { # <task dir>
    local run
    [[ "$RUNS" -eq 1 ]] && { printf '|%s\n' "$1"; return 0; }
    for run in $(seq 1 "$RUNS"); do printf '.%s|%s\n' "$run" "$1"; done
}

_run_task() { # <task dir> <run dir suffix>
    local task_dir="$1" run_dir
    run_dir="$OUT/$ARM/$(basename "$task_dir")$2"
    rm -rf "$run_dir"
    _seed "$task_dir" "$run_dir/work"
    _agent "$task_dir" "$run_dir"
    bash "$BENCH_DIR/score.sh" "$task_dir" "$run_dir" > "$run_dir/result.json"
}

export -f _run_task _seed _overlay_seed _overlay_claude_md _agent _agent_env _agent_output _agent_args _record_session _arm_args
export BENCH_DIR ROOT_DIR ARM MODEL OUT CLAUDE_BIN BENCH_CLAUDE RUNS

mkdir -p "$OUT/$ARM"
find "$BENCH_DIR/tasks" -mindepth 1 -maxdepth 1 -type d -name "$TASK_GLOB" | sort \
    | while IFS= read -r task_dir; do _run_lines "$task_dir"; done \
    | xargs -P "$JOBS" -I{} bash -c '_run_task "${1#*|}" "${1%%|*}"' _ {}

bash "$BENCH_DIR/summarize.sh" "$OUT"
