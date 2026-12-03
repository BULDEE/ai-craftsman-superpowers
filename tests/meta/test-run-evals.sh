#!/usr/bin/env bash
# =============================================================================
# scripts/run-evals.sh, proven without paying a model call. A stand-in claude
# on PATH records what the script would have run, so the options it builds are
# checked and no case ever reaches the caller's account.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-evals.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
cat > "$WORK/bin/claude" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$WORK/call"
STUB
chmod +x "$WORK/bin/claude"

run_evals() { # <args...>: prints what claude was called with, and the script's own output
    rm -f "$WORK/call"
    hash -r
    PATH="$WORK/bin:$PATH" bash "$ROOT_DIR/scripts/run-evals.sh" "$@" > "$WORK/out" 2>&1
    echo "rc=$?" >> "$WORK/out"
    cat "$WORK/call" 2>/dev/null
}

call=$(run_evals)
if [[ "$call" == "plugin eval . --trust-plugin --no-publish --model claude-sonnet-5 --threshold 0.8 --max-cost-usd 25" ]]; then
    log_pass "the default run pins the model, the threshold and the cost ceiling"
else
    log_fail "default eval call" "claude was called with: $call"
fi

call=$(run_evals --fast --case routing-debug)
if [[ "$call" == *"--runs 1 --ablation none --case routing-debug" ]] && grep -q "fast mode" "$WORK/out"; then
    log_pass "--fast is one run with no baseline arm, and the rest passes through"
else
    log_fail "fast eval call" "claude was called with: $call"
fi

call=$(CRAFTSMAN_EVAL_MODEL=m1 CRAFTSMAN_EVAL_THRESHOLD=0.5 CRAFTSMAN_EVAL_MAX_COST=3 run_evals)
if [[ "$call" == *"--model m1 --threshold 0.5 --max-cost-usd 3" ]]; then
    log_pass "the model, threshold and ceiling can be overridden by the environment"
else
    log_fail "environment overrides" "claude was called with: $call"
fi

mkdir -p "$WORK/empty"
rm -f "$WORK/call"
out=$(PATH="$WORK/empty" /bin/bash "$ROOT_DIR/scripts/run-evals.sh" 2>&1); rc=$?
if [[ "$rc" -ne 0 && "$out" == *"claude CLI is not on PATH"* && ! -e "$WORK/call" ]]; then
    log_pass "no claude on PATH is a refusal with its reason, never a silent pass"
else
    log_fail "missing claude" "rc=$rc out=$out"
fi

test_summary
