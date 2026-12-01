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

test_summary
