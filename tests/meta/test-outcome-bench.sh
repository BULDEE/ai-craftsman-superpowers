#!/usr/bin/env bash
# =============================================================================
# The outcome benchmark's instruments, proven before any model is paid
# (CR-348). A stand-in for claude replays each task's reference solution:
# every hidden check must pass and craftsman-ci must find nothing blocking.
# A stand-in that changes nothing must fail every behavior check, or the
# checks prove nothing. A seeded layer breach must fail the architecture
# check, and a seeded blocking violation must be counted.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

BENCH="$ROOT_DIR/benchmarks/outcome"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-bench.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data"
mkdir -p "$HOME/.claude" "$WORK/bin"

cat > "$WORK/bin/claude-apply" <<'EOF'
#!/usr/bin/env bash
cp -R "$BENCH_TASK/solution/." .
echo '{"total_cost_usd":0,"num_turns":1,"is_error":false}'
EOF
cat > "$WORK/bin/claude-noop" <<'EOF'
#!/usr/bin/env bash
echo '{"total_cost_usd":0,"num_turns":1,"is_error":false}'
EOF
chmod +x "$WORK/bin/"*

# A runner without PHP 8.1, or without a Node that strips types (22.18 and
# later), cannot run that half of the checks: it is said, and the other half
# is still judged. Both halves run on a developer machine and on Ubuntu CI.
_runnable_globs() {
    if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' >/dev/null 2>&1; then echo 'p*'; else echo "  (PHP tasks not run: no PHP 8.1 on this machine)" >&2; fi
    if node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 18) ? 0 : 1)' >/dev/null 2>&1; then
        echo 't*'
    else
        echo "  (TypeScript tasks not run: no Node that strips types on this machine)" >&2
    fi
}

_apply_runnable() { # prints the number of tasks it ran
    local glob count=0
    while IFS= read -r glob; do
        count=$(( count + $(find "$BENCH/tasks" -mindepth 1 -maxdepth 1 -type d -name "$glob" | grep -c .) ))
        BENCH_CLAUDE="$WORK/bin/claude-apply" bash "$BENCH/run.sh" --arm craftsman --jobs 4 --tasks "$glob" --out "$WORK/apply" >/dev/null 2>&1
    done < <(_runnable_globs)
    echo "$count"
}

echo ""
echo "=== The reference solutions pass every hidden instrument ==="

TASKS=$(_apply_runnable)
APPLY=$(cat "$WORK"/apply/craftsman/*/result.json 2>/dev/null | jq -s '{n: length, behavior: (map(select(.behavior)) | length), arch: (map(select(.arch)) | length), blocking: (map(.blocking) | add)}')
if [[ "$(jq -r '[.n, .behavior, .arch, .blocking] | @tsv' <<< "$APPLY")" == "${TASKS}"$'\t'"${TASKS}"$'\t'"${TASKS}"$'\t0' && "$TASKS" -ge 10 ]]; then
    log_pass "${TASKS} tasks: every solution passes behavior and architecture, nothing blocking"
else
    log_fail "reference solutions" "$APPLY ($(grep -l '"behavior": false\|"arch": false\|"blocking": [1-9]' "$WORK"/apply/craftsman/*/result.json 2>/dev/null | xargs -n1 dirname 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '))"
fi

echo ""
echo "=== A run that changes nothing fails every behavior check ==="

BENCH_CLAUDE="$WORK/bin/claude-noop" bash "$BENCH/run.sh" --arm bare --jobs 4 --out "$WORK/noop" >/dev/null 2>&1
PASSED=$(cat "$WORK"/noop/bare/*/result.json 2>/dev/null | jq -s 'map(select(.behavior)) | length')
if [[ "$PASSED" == 0 ]]; then
    log_pass "no behavior check passes on the untouched repository"
else
    log_fail "behavior checks bite" "${PASSED} pass with no change"
fi

echo ""
echo "=== The architecture check and the blocking count can fail ==="

cp -R "$BENCH/repos/php" "$WORK/breach"
printf '<?php\ndeclare(strict_types=1);\nnamespace App\\Billing\\Domain;\nuse App\\Billing\\Infrastructure\\InMemoryInvoiceRepository;\nfinal class Leak\n{\n}\n' \
    > "$WORK/breach/src/Billing/Domain/Leak.php"
if ! bash "$BENCH/arch-check.sh" php "$WORK/breach" >/dev/null; then
    log_pass "a Domain class importing Infrastructure fails the architecture check"
else
    log_fail "arch check" "a seeded layer breach passed"
fi

cp -R "$BENCH/repos/ts" "$WORK/wired"
printf "import { InMemoryProductRepository } from '../infrastructure/in-memory-product-repository.ts';\n" \
    > "$WORK/wired/src/catalog/application/sell-product.test.ts"
if bash "$BENCH/arch-check.sh" ts "$WORK/wired" >/dev/null; then
    log_pass "a test that wires the in-memory adapter is not a layer breach"
else
    log_fail "arch check on tests" "a co-located test failed the architecture check"
fi

# A bare alias of number passes every runtime check: the oracle reads the
# declaration, or a task named "branded type" would reward the absence of one.
if node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 18) ? 0 : 1)' >/dev/null 2>&1; then
    cp -R "$BENCH/repos/ts" "$WORK/alias"
    mkdir -p "$WORK/alias/src/catalog/domain"
    cp "$BENCH/tasks/t01-price-branded-type/solution/src/catalog/domain/price.ts" "$WORK/alias/src/catalog/domain/price.ts"
    if ( cd "$WORK/alias" && node "$BENCH/tasks/t01-price-branded-type/check.mjs" ) >/dev/null 2>&1; then
        sed -i.bak "s/^export type PriceCents = .*/export type PriceCents = number;/" "$WORK/alias/src/catalog/domain/price.ts"
        if ( cd "$WORK/alias" && node "$BENCH/tasks/t01-price-branded-type/check.mjs" ) >/dev/null 2>&1; then
            log_fail "branded type oracle" "a bare alias of number passed"
        else
            log_pass "a bare alias of number fails the branded type check"
        fi
    else
        log_fail "branded type oracle" "the reference solution does not pass its own check"
    fi
fi

mkdir -p "$WORK/blocking/task" "$WORK/blocking/run"
cp "$BENCH/tasks/p01-money-vo/"{repo,check.php} "$WORK/blocking/task/"
cp -R "$BENCH/repos/php" "$WORK/blocking/run/work"
( cd "$WORK/blocking/run/work" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
printf '<?php\nnamespace App\\Billing\\Domain;\nclass Money\n{\n}\n' > "$WORK/blocking/run/work/src/Billing/Domain/Money.php"
echo '{}' > "$WORK/blocking/run/claude.json"
BLOCKING=$(bash "$BENCH/score.sh" "$WORK/blocking/task" "$WORK/blocking/run" | jq -r '.blocking')
if [[ "${BLOCKING:-0}" -ge 2 ]]; then
    log_pass "a new class without strict_types and final counts as blocking (${BLOCKING})"
else
    log_fail "blocking count" "got '${BLOCKING}'"
fi

echo ""
echo "=== A broken judge, a committed change, an empty test are not credited (CR-378, CR-370) ==="

printf "import { InMemoryAccountRepository } from \"../infrastructure/in-memory-account-repository.ts\";\n" \
    > "$WORK/wired/src/catalog/domain/leak.ts"
if ! bash "$BENCH/arch-check.sh" ts "$WORK/wired" >/dev/null; then
    log_pass "a double-quoted outward import fails the architecture check"
else
    log_fail "arch check quotes" "a double-quoted Domain import passed"
fi

# The run above, committed by the agent: still judged, still counted.
( cd "$WORK/blocking/run/work" && git add -A && git -c user.name=t -c user.email=t@t commit -qm agent ) >/dev/null 2>&1
COMMITTED=$(bash "$BENCH/score.sh" "$WORK/blocking/task" "$WORK/blocking/run")
if [[ "$(jq -r '.blocking' <<< "$COMMITTED")" -ge 2 && "$(jq -r '.changed_files' <<< "$COMMITTED")" -ge 1 ]]; then
    log_pass "a change the agent committed is still judged and counted"
else
    log_fail "committed change" "$COMMITTED"
fi

mkdir -p "$WORK/blocking/run/work/tests"
: > "$WORK/blocking/run/work/tests/MoneyTest.php"
EMPTY=$(bash "$BENCH/score.sh" "$WORK/blocking/task" "$WORK/blocking/run")
if [[ "$(jq -r '.test_files' <<< "$EMPTY")" == 0 ]]; then
    log_pass "an empty test file earns no test credit"
else
    log_fail "empty test credit" "$EMPTY"
fi

# The judge crashes: no verdict, never zero violations.
mkdir -p "$WORK/broken/root/benchmarks" "$WORK/broken/root/ci"
cp -R "$BENCH" "$WORK/broken/root/benchmarks/outcome"
printf '#!/usr/bin/env bash\nexit 3\n' > "$WORK/broken/root/ci/craftsman-ci.sh"
BROKEN=$(bash "$WORK/broken/root/benchmarks/outcome/score.sh" "$WORK/blocking/task" "$WORK/blocking/run")
if [[ "$(jq -r '.blocking' <<< "$BROKEN")" == null && "$(jq -r '.judge_error' <<< "$BROKEN")" == true ]]; then
    log_pass "a judge that does not answer leaves no verdict, not zero violations"
else
    log_fail "broken judge" "$BROKEN"
fi

echo ""
echo "=== A run is charged for the reviews its hooks bought ==="

# The session total never includes the headless Haiku reviews the plugin starts:
# on the audited runs they were 52 calls and nearly half the cost, invisible.
mkdir -p "$WORK/cost/task" "$WORK/cost/run"
cp "$BENCH/tasks/p01-money-vo/"{repo,check.php} "$WORK/cost/task/"
cp -R "$BENCH/repos/php" "$WORK/cost/run/work"
( cd "$WORK/cost/run/work" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
echo '{"total_cost_usd":1.0,"num_turns":3,"is_error":false}' > "$WORK/cost/run/claude.json"
printf '0.25\n0.5\n' > "$WORK/cost/run/verify-cost.log"
CHARGED=$(bash "$BENCH/score.sh" "$WORK/cost/task" "$WORK/cost/run" | jq -r '[.cost_main, .cost_verify, .cost] | map(. * 100 | round) | @tsv')
if [[ "$CHARGED" == $'100\t75\t175' ]]; then
    log_pass "session 1.00 plus two reviews 0.75 is charged 1.75"
else
    log_fail "review cost charged" "got '${CHARGED}'"
fi
rm -f "$WORK/cost/run/verify-cost.log"
CHARGED=$(bash "$BENCH/score.sh" "$WORK/cost/task" "$WORK/cost/run" | jq -r '[.cost_verify, .cost] | map(. * 100 | round) | @tsv')
if [[ "$CHARGED" == $'0\t100' ]]; then
    log_pass "a run with no review log is charged its session alone"
else
    log_fail "no review log" "got '${CHARGED}'"
fi

mkdir -p "$WORK/fakebin"
printf '%s\n' '#!/usr/bin/env bash' \
    'if [[ " $* " == *" --output-format json "* ]]; then' \
    "    echo '{\"result\":\"src/a.php:3 finding\",\"total_cost_usd\":0.0123}'" \
    'else' \
    "    echo 'src/a.php:3 finding'" \
    'fi' > "$WORK/fakebin/claude"
chmod +x "$WORK/fakebin/claude"
REPLY=$( PATH="$WORK/fakebin:$PATH"; hash -r; source "$ROOT_DIR/hooks/lib/haiku-verify.sh"; CRAFTSMAN_VERIFY_COST_LOG="$WORK/review.log" _semantic_claude_cli x )
if [[ "$REPLY" == "src/a.php:3 finding" && "$(cat "$WORK/review.log" 2>/dev/null)" == "0.0123" ]]; then
    log_pass "a review under the cost log hands on its reply and records its cost"
else
    log_fail "review cost log" "reply '${REPLY}', log '$(cat "$WORK/review.log" 2>/dev/null)'"
fi
REPLY=$( PATH="$WORK/fakebin:$PATH"; hash -r; source "$ROOT_DIR/hooks/lib/haiku-verify.sh"; unset CRAFTSMAN_VERIFY_COST_LOG; _semantic_claude_cli x )
if [[ "$REPLY" == "src/a.php:3 finding" ]]; then
    log_pass "without the cost log the review call is unchanged"
else
    log_fail "review call unchanged" "reply '${REPLY}'"
fi

echo ""
echo "=== The recorded run is what summarize.sh prints (CR-397) ==="

# The record's table is the script's output on the committed files, never
# retyped: a figure a README leads with traces to a file in the repository.
RECORD="$BENCH/runs/2026-12-08"
_record_holds_summary() { # <run dir>: every line summarize.sh prints is in the record
    local line printed=0
    while IFS= read -r line; do
        printed=$(( printed + 1 ))
        grep -Fqx -- "$line" "$RECORD/README.md" 2>/dev/null || return 1
    done < <(bash "$BENCH/summarize.sh" "$1")
    [[ "$printed" == 4 ]]
}

if _record_holds_summary "$RECORD"; then
    log_pass "the record holds the four lines summarize.sh prints on the committed run"
else
    log_fail "recorded summary" "$(bash "$BENCH/summarize.sh" "$RECORD" 2>&1 | head -4)"
fi

RESULTS=$(find "$RECORD" -name result.json 2>/dev/null | grep -c .)
VERDICTS=$(find "$RECORD" -name craftsman-ci.json 2>/dev/null | grep -c .)
OTHERS=$(find "$RECORD" -type f ! -name result.json ! -name craftsman-ci.json ! -path "$RECORD/README.md" 2>/dev/null)
if [[ "$RESULTS" == 40 && "$VERDICTS" == 40 && -z "$OTHERS" ]]; then
    log_pass "40 result.json and 40 craftsman-ci.json, nothing else besides the record"
else
    log_fail "recorded files" "${RESULTS} result.json, ${VERDICTS} craftsman-ci.json, others: ${OTHERS}"
fi

LEAKS=$(grep -rlE '/Users/|/home/|/tmp/|/private/' "$RECORD" 2>/dev/null)
if [[ -d "$RECORD" && -z "$LEAKS" ]]; then
    log_pass "no machine path in the recorded run"
else
    log_fail "machine paths" "${LEAKS:-no record at $RECORD}"
fi

# Negative control: one task turned to a behavior failure must change a line.
if [[ -d "$RECORD" ]]; then
    cp -R "$RECORD" "$WORK/record"
    FLIPPED=$(find "$WORK/record" -name result.json | head -1)
    jq '.behavior = false' "$FLIPPED" > "$WORK/flipped.json" && mv "$WORK/flipped.json" "$FLIPPED"
fi
if [[ -d "$RECORD" ]] && ! _record_holds_summary "$WORK/record"; then
    log_pass "a run with one behavior failure no longer matches the record"
else
    log_fail "record comparison bites" "a changed run still matches the record"
fi

test_summary
