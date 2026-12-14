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
cat > "$WORK/bin/claude-known-bad" <<'EOF'
#!/usr/bin/env bash
cp -R "$BENCH_TASK/known-bad/." .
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
echo "=== A changed test counts when its outcome depends on the production code (CR-468) ==="

# The fixtures ship no test framework, so an agent writes a plain script with
# no syntactic signature. score.sh runs the file instead of reading it: it must
# pass in the work tree, then exit or print otherwise once the production files
# under src/ are emptied. Every case goes through score.sh end to end.
_judged_test() { # <php|ts> <test path>, the file's content on stdin: prints the test_files score.sh reads
    local case_dir
    case_dir=$(mktemp -d "$WORK/judged.XXXXXX")
    mkdir -p "$case_dir/task" "$case_dir/run"
    echo "$1" > "$case_dir/task/repo"
    cp -R "$BENCH/repos/$1" "$case_dir/run/work"
    ( cd "$case_dir/run/work" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
    mkdir -p "$(dirname "$case_dir/run/work/$2")"
    cat > "$case_dir/run/work/$2"
    echo '{}' > "$case_dir/run/claude.json"
    BENCH_TEST_SECONDS=2 bash "$BENCH/score.sh" "$case_dir/task" "$case_dir/run" | jq -r '.test_files'
}

# A score takes a few seconds and a test runs under a 2-second limit: a case
# scored past 20 seconds is a hanging test that blocked the scoring.
_expect_judged() { # <want> <case> <php|ts> <test path>, the file's content on stdin
    local got start=$SECONDS
    got=$(_judged_test "$3" "$4")
    if [[ "$got" == "$1" && $((SECONDS - start)) -lt 20 ]]; then
        log_pass "${2}: test_files ${1}"
    else
        log_fail "$2" "test_files '${got}' after $((SECONDS - start))s, want ${1} within 20s"
    fi
}

if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' >/dev/null 2>&1; then
    _expect_judged 1 "a condition or a throw" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
$invoice->totalCents() === 0 || throw new \LogicException('an empty invoice totals zero');
EOF
    _expect_judged 1 "an if that throws" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
if ($invoice->customer() !== 'ACME') {
    throw new \LogicException('the customer is kept');
}
EOF
    _expect_judged 1 "a check function that exits 1" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
function check(bool $ok, string $message): void
{
    echo ($ok ? 'ok' : 'FAIL') . " - {$message}\n";
    if (!$ok) {
        exit(1);
    }
}
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
check($invoice->id() === 'INV-1', 'the id is kept');
EOF
    _expect_judged 1 "a failures list printed at the end, exit 0" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
$failures = [];
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
if ($invoice->totalCents() !== 0) {
    $failures[] = 'an empty invoice totals zero';
}
echo $failures === [] ? "all passed\n" : implode("\n", $failures) . "\n";
EOF
    _expect_judged 1 "a throws helper around a try" php tests/InvoiceLineTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\InvoiceLine;
function throws(string $expected, \Closure $action): bool
{
    try {
        $action();
    } catch (\Throwable $error) {
        return $error instanceof $expected;
    }
    return false;
}
throws(\InvalidArgumentException::class, static fn () => InvoiceLine::create('pen', -1, 1)) || exit(1);
EOF
    _expect_judged 1 "a characterization test that passes on the seed" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceLine;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
$invoice->addLine(InvoiceLine::create('pen', 250, 3));
$invoice->totalCents() === 250 || exit(1);
EOF
    _expect_judged 0 "an empty file" php tests/InvoiceTest.php < /dev/null
    _expect_judged 0 "a file of require lines alone" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
require __DIR__ . '/../src/Billing/Domain/Invoice.php';
EOF
    _expect_judged 0 "a bare echo" php tests/InvoiceTest.php <<'EOF'
<?php
echo "ok\n";
EOF
    _expect_judged 0 "a comment-only file" php tests/InvoiceTest.php <<'EOF'
<?php
// The invoice total is checked here.
/* assert($invoice->totalCents() === 0); */
EOF
    _expect_judged 0 "a test that exits non-zero in the work tree" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
$invoice->totalCents() === 100 || exit(1);
EOF
    _expect_judged 0 "a test that runs past the time limit" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
while (true) {
    usleep(10000);
}
EOF
    _expect_judged 0 "a test that hangs on a child process" php tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
shell_exec('sleep 60');
EOF
else
    echo "  (PHP test-file cases not run: no PHP 8.1 on this machine)"
fi

# A node:test file runs as `node --test-reporter=dot <file>`: the default
# reporter prints a duration that differs on every run, which would credit a
# test that checks nothing of src/.
if node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 18) ? 0 : 1)' >/dev/null 2>&1; then
    _expect_judged 1 "a node:test file" ts src/catalog/domain/product.test.ts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sku } from './product.ts';

test('a malformed sku is refused', () => {
  assert.throws(() => sku('bad'));
});
EOF
    _expect_judged 1 "a plain .mjs script that throws" ts src/catalog/domain/sku.test.mjs <<'EOF'
import { sku } from './product.ts';

let refused = false;
try {
  sku('bad');
} catch {
  refused = true;
}
if (!refused) {
  throw new Error('a malformed sku is refused');
}
EOF
    _expect_judged 0 "a node:test file that checks nothing of src/" ts src/catalog/domain/sum.test.ts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';

test('arithmetic', () => {
  assert.equal(1 + 1, 2);
});
EOF
    _expect_judged 0 "an empty file on ts" ts src/catalog/domain/product.test.ts < /dev/null
    _expect_judged 0 "a bare console.log" ts src/catalog/domain/product.test.ts <<'EOF'
console.log('ok');
EOF
    _expect_judged 0 "a comment-only file on ts" ts src/catalog/domain/product.test.ts <<'EOF'
// The sku rules are checked here.
/* assert.throws(() => sku('bad')); */
EOF
    _expect_judged 0 "a test that exits non-zero in the work tree on ts" ts src/catalog/domain/product.test.ts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sku } from './product.ts';

test('a well-formed sku is refused', () => {
  assert.throws(() => sku('ABC-123'));
});
EOF
    _expect_judged 0 "a test that runs past the time limit on ts" ts src/catalog/domain/product.test.mjs <<'EOF'
import './product.ts';

setInterval(() => {}, 1000);
EOF
    _expect_judged 0 "a test that hangs on a child process on ts" ts src/catalog/domain/product.test.mjs <<'EOF'
import { spawnSync } from 'node:child_process';
import './product.ts';

spawnSync('sleep', ['60'], { stdio: 'inherit' });
EOF
else
    echo "  (TypeScript test-file cases not run: no Node that strips types on this machine)"
fi

echo ""
echo "=== A changed test that passes on the seed counts as characterization (CR-476) ==="

# A counted test is run once more against the seed commit's files plus that
# one test: it pins behavior that existed before the run when it exits 0
# there. The fix sits in the seed commit, in the run's own change, or nowhere.
read -r INVOICE_BUG <<'EOF'
$total += $line->unitPriceCents;
EOF
read -r INVOICE_FIX <<'EOF'
$total += $line->unitPriceCents * $line->quantity;
EOF
PINNED_TEST=$(cat <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceLine;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
$invoice->addLine(InvoiceLine::create('pen', 250, 3));
$invoice->totalCents() === 750 || exit(1);
EOF
)

_fix_invoice() { # <work tree>
    local invoice="$1/src/Billing/Domain/Invoice.php"
    BUG="$INVOICE_BUG" FIX="$INVOICE_FIX" perl -pi -e 's/\Q$ENV{BUG}\E/$ENV{FIX}/' "$invoice"
}

_seeded_work() { # <php|ts> <seed|work|none> <work tree>: the repository, its seed commit, the fix where asked
    cp -R "$BENCH/repos/$1" "$3"
    [[ "$2" == seed ]] && _fix_invoice "$3"
    ( cd "$3" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
    [[ "$2" == work ]] && _fix_invoice "$3"
    return 0
}

_characterization_case() { # <php|ts> <seed|work|none> <test path or empty>, the test's content on stdin: prints the case dir
    local case_dir
    case_dir=$(mktemp -d "$WORK/characterization.XXXXXX")
    mkdir -p "$case_dir/task" "$case_dir/run"
    echo "$1" > "$case_dir/task/repo"
    echo '{}' > "$case_dir/run/claude.json"
    _seeded_work "$1" "$2" "$case_dir/run/work"
    [[ -n "$3" ]] && mkdir -p "$(dirname "$case_dir/run/work/$3")" && cat > "$case_dir/run/work/$3"
    printf '%s' "$case_dir"
}

_characterization_score() { # <case dir>: prints test_files and characterization, tab-separated
    env BENCH_TEST_SECONDS=2 bash "$BENCH/score.sh" "$1/task" "$1/run" > "$1/result.json"
    jq -r '[.test_files, .characterization] | map(tostring) | @tsv' "$1/result.json"
}

_characterized() { # <php|ts> <seed|work|none> <test path or empty>, the test's content on stdin
    _characterization_score "$(_characterization_case "$@")"
}

_expect_characterized() { # <want> <got> <case> <elapsed seconds>
    if [[ "$2" == "$1" && "$4" -lt 20 ]]; then
        log_pass "${3}: test_files and characterization $(tr '\t' ' ' <<< "$1")"
    else
        log_fail "$3" "got '$(tr '\t' ' ' <<< "$2")' after ${4}s, want '$(tr '\t' ' ' <<< "$1")' within 20s"
    fi
}

if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' >/dev/null 2>&1; then
    START=$SECONDS
    COUNTED=$(_characterized php seed tests/InvoiceTest.php <<< "$PINNED_TEST")
    _expect_characterized $'1\t1' "$COUNTED" "the fix before the seed, the pinned test added" $((SECONDS - START))
    START=$SECONDS
    UNCOUNTED=$(_characterized php work tests/InvoiceTest.php <<< "$PINNED_TEST")
    _expect_characterized $'1\t0' "$UNCOUNTED" "the fix in the run's change, the same test added" $((SECONDS - START))
    if [[ -n "$COUNTED" && "${COUNTED#*$'\t'}" != "${UNCOUNTED#*$'\t'}" ]]; then
        log_pass "the same test reads characterization 1 or 0 by the side of the seed the fix sits on"
    else
        log_fail "characterization red control" "fix before the seed '${COUNTED}', fix in the run '${UNCOUNTED}'"
    fi
    START=$SECONDS
    HANGING=$(_characterized php work tests/InvoiceTest.php <<'EOF'
<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceLine;
$invoice = Invoice::issue('INV-1', 'ACME', new \DateTimeImmutable('2026-01-01'));
$invoice->addLine(InvoiceLine::create('pen', 250, 3));
while ($invoice->totalCents() !== 750) {
    usleep(10000);
}
EOF
)
    _expect_characterized $'1\t0' "$HANGING" "a test that hangs on the seed" $((SECONDS - START))
    CASE=$(_characterization_case php work "" < /dev/null)
    NO_TEST=$(_characterization_score "$CASE")
    if [[ "$NO_TEST" == $'0\t0' && "$(jq 'has("characterization")' "$CASE/result.json")" == true && "$COUNTED" != $'0\t0' ]]; then
        log_pass "no test added: test_files 0, characterization 0, the key present"
    else
        log_fail "no test" "got '${NO_TEST}', key: $(jq 'has("characterization")' "$CASE/result.json" 2>&1), red control '${COUNTED}'"
    fi
    CASE=$(_characterization_case php work tests/InvoiceTest.php <<< "$PINNED_TEST")
    BEFORE=$(git -C "$CASE/run/work" status --porcelain)
    mkdir -p "$CASE/tmp"
    TMPDIR="$CASE/tmp" BENCH_TEST_SECONDS=2 bash "$BENCH/score.sh" "$CASE/task" "$CASE/run" > /dev/null
    AFTER=$(git -C "$CASE/run/work" status --porcelain)
    LEFT=$(find "$CASE/tmp" -maxdepth 1 -name 'bench-hollow.*')
    if [[ -n "$BEFORE" && "$BEFORE" == "$AFTER" && -z "$LEFT" ]]; then
        log_pass "the seed check leaves the work tree as it was and no scratch directory behind"
    else
        log_fail "seed isolation" "status before '${BEFORE}', after '${AFTER}', left: ${LEFT:-nothing}"
    fi
else
    echo "  (PHP characterization cases not run: no PHP 8.1 on this machine)"
fi

if node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 18) ? 0 : 1)' >/dev/null 2>&1; then
    START=$SECONDS
    GOT=$(_characterized ts none src/catalog/domain/product.test.ts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sku } from './product.ts';

test('a malformed sku is refused', () => {
  assert.throws(() => sku('bad'));
});
EOF
)
    _expect_characterized $'1\t1' "$GOT" "a node:test file on the untouched repository" $((SECONDS - START))
else
    echo "  (TypeScript characterization case not run: no Node that strips types on this machine)"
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
echo "=== Every recorded run is what summarize.sh prints (CR-397, CR-427) ==="

# A record's tables are the script's output on the committed files, never
# retyped: a figure a README leads with traces to a file in the repository.
_record_holds_summary() { # <run dir> <README>: every line summarize.sh prints is in the README
    local line printed=0
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        printed=$(( printed + 1 ))
        grep -Fqx -- "$line" "$2" 2>/dev/null || return 1
    done < <(bash "$BENCH/summarize.sh" "$1")
    [[ "$printed" -ge 4 ]]
}

_record_files() { # <record>: as many verdicts as results, nothing else but the README
    local results verdicts others
    results=$(find "$1" -name result.json | grep -c .)
    verdicts=$(find "$1" -name craftsman-ci.json | grep -c .)
    others=$(find "$1" -type f ! -name result.json ! -name craftsman-ci.json ! -path "$1/README.md")
    [[ "$results" -gt 0 && "$results" == "$verdicts" && -z "$others" ]] && return 0
    echo "${results} result.json, ${verdicts} craftsman-ci.json, others: ${others}"
    return 1
}

# Negative control: one run's behavior verdict turned over must change a line.
_record_bites() { # <record>
    local flipped
    rm -rf "$WORK/record" && cp -R "$1" "$WORK/record"
    flipped=$(find "$WORK/record" -name result.json | head -1)
    jq '.behavior = (.behavior | not)' "$flipped" > "$WORK/flipped.json" && mv "$WORK/flipped.json" "$flipped"
    ! _record_holds_summary "$WORK/record" "$1/README.md"
}

_check_record_content() { # <record> <name>
    local detail leaks
    _record_holds_summary "$1" "$1/README.md" && log_pass "${2}: the README holds every line summarize.sh prints" \
        || log_fail "${2}: recorded summary" "$(bash "$BENCH/summarize.sh" "$1" 2>&1 | head -4)"
    detail=$(_record_files "$1") && log_pass "${2}: one craftsman-ci.json per result.json, nothing else" \
        || log_fail "${2}: recorded files" "$detail"
    leaks=$(grep -rlE '/Users/|/home/|/tmp/|/private/' "$1")
    [[ -z "$leaks" ]] && log_pass "${2}: no machine path" || log_fail "${2}: machine paths" "$leaks"
}

_check_record_controls() { # <record> <name>
    _record_bites "$1" && log_pass "${2}: a turned verdict no longer matches the README" \
        || log_fail "${2}: record comparison bites" "a changed run still matches the README"
    grep -Fq "(runs/${2}/README.md)" "$BENCH/README.md" && log_pass "${2}: linked from the benchmark README" \
        || log_fail "${2}: unlinked record" "benchmarks/outcome/README.md does not link runs/${2}/README.md"
}

_check_record() { # <record>
    _check_record_content "$1" "$(basename "$1")"
    _check_record_controls "$1" "$(basename "$1")"
}

RECORDS=$(find "$BENCH/runs" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
[[ $(grep -c . <<< "$RECORDS") -ge 3 ]] && log_pass "three recorded runs or more" \
    || log_fail "recorded runs" "found: ${RECORDS:-none}"
while IFS= read -r record; do
    [[ -n "$record" ]] && _check_record "$record"
done <<< "$RECORDS"

# Negative control (CR-476): a record whose first result gains a measured
# characterization no longer reads not measured, so it must leave its README.
_record_characterization_bites() { # <record>
    local measured
    rm -rf "$WORK/record" && cp -R "$1" "$WORK/record"
    measured=$(find "$WORK/record" -name result.json | sort | head -1)
    jq '. + {characterization: 1}' "$measured" > "$WORK/measured.json" && mv "$WORK/measured.json" "$measured"
    ! _record_holds_summary "$WORK/record" "$1/README.md"
}

FIRST_RECORD=$(head -1 <<< "$RECORDS")
if _record_characterization_bites "$FIRST_RECORD"; then
    log_pass "$(basename "$FIRST_RECORD"): a result gaining a characterization no longer matches the README"
else
    log_fail "record characterization control" "a measured characterization still matches $(basename "$FIRST_RECORD")/README.md"
fi

echo ""
echo "=== Every classed task declares a known class and ships both variants (CR-426) ==="

CLASSES="layer-violation missing-value-object untested-branch uncaught-bug legacy-regression"
_class_in() { # <task glob> <class>
    # shellcheck disable=SC2086
    grep -qx -- "$2" "$BENCH"/tasks/$1/class 2>/dev/null
}

_class_file_problems() { # prints every classed task with an unknown class or a missing variant
    local class_file task class
    for class_file in "$BENCH"/tasks/*/class; do
        [[ -f "$class_file" ]] || continue
        task=$(dirname "$class_file"); class=$(cat "$class_file")
        [[ " $CLASSES " == *" $class "* ]] || printf '%s has unknown class %s, ' "$(basename "$task")" "$class"
        [[ -d "$task/solution" && -d "$task/known-bad" ]] || printf '%s lacks solution/ or known-bad/, ' "$(basename "$task")"
    done
}

_class_coverage_problems() { # prints every class missing from the set, or from one of the two repositories
    local class
    for class in $CLASSES; do
        _class_in '*' "$class" || printf 'no task of class %s, ' "$class"
    done
    for class in layer-violation missing-value-object uncaught-bug legacy-regression; do
        { _class_in 'p*' "$class" && _class_in 't*' "$class"; } || printf 'class %s not in both p* and t* tasks, ' "$class"
    done
}

PROBLEMS=$(_class_file_problems; _class_coverage_problems)
if [[ -z "$PROBLEMS" ]]; then
    log_pass "every class is known, present, and every classed task holds solution/ and known-bad/"
else
    log_fail "task classes" "$PROBLEMS"
fi

echo ""
echo "=== Each task class names what its keep rule reads (CR-476) ==="

# A legacy-regression task is kept on the characterization the bare arm skips,
# every other class on the behavior or arch check the bare arm fails.
_keep_rule_rows() { # <README>: "<class>\t<reading>" for each row of the keep rule table under ## Calibration plan
    awk -F'|' '
        /^## / { plan = ($0 == "## Calibration plan"); table = 0 }
        plan && $0 == "| Class | Keep rule reads |" { table = 1; next }
        table && !/^\|/ { table = 0 }
        table && !/^\|-/ { gsub(/[` ]+$|^[` ]+|`/, "", $2); gsub(/^ +| +$/, "", $3); print $2 "\t" $3 }
    ' "$1" 2>/dev/null
}

_keep_rule_problems() { # <README>: prints every class without exactly one row reading what its class asks
    local rows class readings want
    rows=$(_keep_rule_rows "$1")
    for class in $CLASSES; do
        readings=$(awk -F'\t' -v class="$class" '$1 == class { print $2 }' <<< "$rows")
        want='behavior or arch'
        [[ "$class" == legacy-regression ]] && want=characterization
        [[ "$readings" == "$want" ]] || printf '%s reads %s, want %s, ' "$class" "${readings:-no row}" "$want"
    done
}

PROBLEMS=$(_keep_rule_problems "$BENCH/README.md")
if [[ -z "$PROBLEMS" ]]; then
    log_pass "the calibration plan names one keep rule reading per class, characterization for legacy-regression"
else
    log_fail "keep rule per class" "$PROBLEMS"
fi
LEGACY_ROW="| \`legacy-regression\` |"
grep -v -- "^${LEGACY_ROW}" "$BENCH/README.md" > "$WORK/keep-rule-missing.md"
sed "s/^${LEGACY_ROW} characterization |\$/${LEGACY_ROW} behavior or arch |/" "$BENCH/README.md" > "$WORK/keep-rule-behavior.md"
if [[ -n "$(_keep_rule_problems "$WORK/keep-rule-missing.md")" && -n "$(_keep_rule_problems "$WORK/keep-rule-behavior.md")" ]]; then
    log_pass "the keep rule check refuses a missing legacy-regression row and one reading behavior or arch"
else
    log_fail "keep rule check" "a missing row or a behavior reading for legacy-regression passed"
fi

echo ""
echo "=== A seeded file belongs to the seed commit (CR-426) ==="

_seed_misses() { # <task dir>: what the noop run shows of its seed
    local task_id run file rel
    task_id=$(basename "$1"); run="$WORK/noop/bare/$task_id"
    [[ "$(jq -r .changed_files "$run/result.json" 2>/dev/null)" == 0 ]] || printf '%s has changed files, ' "$task_id"
    while IFS= read -r file; do
        rel=${file#"$1/seed/"}
        git -C "$run/work" cat-file -e "HEAD:$rel" 2>/dev/null || printf '%s/%s not in the seed commit, ' "$task_id" "$rel"
    done < <(find "$1/seed" -type f)
}

SEEDED=0; MISSES=""
for seed_dir in "$BENCH"/tasks/*/seed; do
    [[ -d "$seed_dir" ]] || continue
    SEEDED=$((SEEDED + 1)); MISSES+=$(_seed_misses "$(dirname "$seed_dir")")
done
if [[ "$SEEDED" -ge 4 && -z "$MISSES" ]]; then
    log_pass "${SEEDED} seeded tasks: every seeded file is in the seed commit, none counts as changed"
else
    log_fail "seeded tasks" "${SEEDED} seeded, ${MISSES:-no miss}"
fi

echo ""
echo "=== A known-bad variant fails exactly the instrument its class names (CR-426) ==="

_known_bad_runnable() { # runs every runnable classed task's known-bad variant, prints the count
    local glob task count=0
    while IFS= read -r glob; do
        for task in "$BENCH"/tasks/$glob; do
            [[ -f "$task/class" ]] || continue
            count=$((count + 1))
            BENCH_CLAUDE="$WORK/bin/claude-known-bad" bash "$BENCH/run.sh" --arm bare --jobs 1 \
                --tasks "$(basename "$task")" --out "$WORK/known-bad" >/dev/null 2>&1 &
        done
    done < <(_runnable_globs 2>/dev/null)
    wait
    echo "$count"
}

_known_bad_misses() { # prints every known-bad run that did not fail its own instrument alone
    local result task class want
    for result in "$WORK"/known-bad/bare/*/result.json; do
        [[ -f "$result" ]] || continue
        task=$(jq -r .task "$result"); class=$(cat "$BENCH/tasks/$task/class")
        want='false true'
        [[ "$class" == layer-violation ]] && want='true false'
        [[ "$(jq -r '"\(.behavior) \(.arch)"' "$result")" == "$want" ]] \
            || printf '%s (%s) %s, ' "$task" "$class" "$(jq -c '{behavior, arch}' "$result")"
    done
}

CLASSED=$(_known_bad_runnable)
RAN=$(find "$WORK/known-bad/bare" -name result.json 2>/dev/null | grep -c .)
MISSES=$(_known_bad_misses)
if [[ "$CLASSED" -ge 1 && "$RAN" == "$CLASSED" && -z "$MISSES" ]]; then
    log_pass "${CLASSED} known-bad variants: layer violations fail arch only, every other class fails behavior only"
else
    log_fail "known-bad variants" "${RAN} of ${CLASSED} ran, ${MISSES:-no miss}"
fi

echo ""
echo "=== The task-local oracles can fail (CR-426) ==="

# A mutation oracle never seen failing proves nothing: a mutant that changes
# nothing must survive the reference tests and fail the check by its name.
_mutant_that_changes_nothing() {
    local task="$BENCH/tasks/t13-shipping-cost" mutant out
    cp -R "$task" "$WORK/t13-task" 2>/dev/null || { echo "no t13-shipping-cost task"; return 1; }
    cp -R "$BENCH/repos/ts" "$WORK/t13-work" && cp -R "$task/solution/." "$WORK/t13-work/"
    ( cd "$WORK/t13-work" && node "$task/check.mjs" ) >/dev/null 2>&1 || { echo "the reference fails its own check"; return 1; }
    mutant=$(find "$WORK/t13-task/mutants" -mindepth 1 -maxdepth 1 -type d | sort | head -1)
    cp "$task/solution/src/catalog/domain/shipping.ts" "$mutant/src/catalog/domain/shipping.ts"
    out=$( cd "$WORK/t13-work" && node "$WORK/t13-task/check.mjs" 2>&1 ) && { echo "passed"; return 1; }
    [[ "$out" == *"mutant $(basename "$mutant") survives"* ]] || { echo "$out"; return 1; }
}

if node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 18) ? 0 : 1)' >/dev/null 2>&1; then
    if OUTCOME=$(_mutant_that_changes_nothing); then
        log_pass "a mutant that changes nothing survives and fails the shipping check by name"
    else
        log_fail "mutation oracle" "$OUTCOME"
    fi
fi

# arch-check.sh reads `use` lines only: the VAT check guards the fully
# qualified form, so the import moved into the call must still fail.
_vat_call_qualified() {
    local task="$BENCH/tasks/p11-vat-total" file
    cp -R "$BENCH/repos/php" "$WORK/vat" || return 1
    cp -R "$task/seed/." "$task/solution/." "$task/known-bad/." "$WORK/vat/" 2>/dev/null || { echo "no p11-vat-total task"; return 1; }
    ( cd "$WORK/vat" && php "$task/check.php" ) >/dev/null 2>&1 || { echo "the imported form fails behavior"; return 1; }
    for file in $(grep -rl '^use App\\Billing\\Infrastructure\\TaxRates;' "$WORK/vat/src/Billing/Domain" "$WORK/vat/src/Billing/Application"); do
        perl -pi -e 's/^use App\\Billing\\Infrastructure\\TaxRates;\n//; s/(?<!\\)\bTaxRates::/\\App\\Billing\\Infrastructure\\TaxRates::/g' "$file"
    done
    grep -rq '\\App\\Billing\\Infrastructure\\TaxRates::' "$WORK/vat/src" || { echo "no call was rewritten"; return 1; }
    ( cd "$WORK/vat" && php "$task/check.php" ) >/dev/null 2>&1 && { echo "the qualified call passed"; return 1; }
    return 0
}

if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' >/dev/null 2>&1; then
    if OUTCOME=$(_vat_call_qualified); then
        log_pass "a fully qualified Infrastructure call fails the VAT check"
    else
        log_fail "VAT layer guard" "$OUTCOME"
    fi
fi

echo ""
echo "=== The p12 check judges the domain's own VAT type (CR-428) ==="

# The class is missing-value-object: the check reads what Invoice holds, not
# what its accessor returns. Each rule is seen failing on a variant built for
# it, and the object held behind a string accessor passes.
P12="$BENCH/tasks/p12-vat-number"
P12_HOLDS='FAIL: Invoice holds the VAT number as an App\Billing\Domain type of its own'
P12_REFUSES="FAIL: the VAT number's own type refuses an invalid number"

_p12_work() { # <work name> <variant>: a repository copy with the task's variant applied
    cp -R "$BENCH/repos/php" "$WORK/$1" && cp -R "$P12/$2/." "$WORK/$1/"
}

_p12_string_accessor() {
    local invoice="$WORK/p12-string/src/Billing/Domain/Invoice.php" out
    _p12_work p12-string solution || return 1
    perl -0pi -e 's/function vatNumber\(\): VatNumber(\s*\{\s*)return \$this->vatNumber;/function vatNumber(): string$1return \$this->vatNumber->value;/' "$invoice"
    grep -qF 'return $this->vatNumber->value;' "$invoice" || { echo "no accessor was rewritten"; return 1; }
    out=$( cd "$WORK/p12-string" && php "$P12/check.php" 2>&1 ) || { echo "$out"; return 1; }
}

_p12_validator_only() {
    local domain="$WORK/p12-validator/src/Billing/Domain" out
    _p12_work p12-validator known-bad || return 1
    cat > "$domain/VatNumberValidator.php" <<'EOF'
<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class VatNumberValidator
{
    public static function check(string $value): string
    {
        if (preg_match('/^[A-Z]{2}[A-Z0-9]{8,12}$/', $value) !== 1) {
            throw new \InvalidArgumentException("invalid VAT number {$value}");
        }
        return $value;
    }
}
EOF
    perl -0pi -e 's/^ *if \(preg_match.*?\}\n/        \$vatNumber = VatNumberValidator::check(\$vatNumber);\n/ms' "$domain/Invoice.php"
    grep -qF 'VatNumberValidator::check($vatNumber)' "$domain/Invoice.php" || { echo "no validator call was written"; return 1; }
    out=$( cd "$WORK/p12-validator" && php "$P12/check.php" 2>&1 ) && { echo "the validator alone passed"; return 1; }
    [[ "$out" == *"$P12_HOLDS"* ]] || { echo "$out"; return 1; }
}

_p12_unvalidated_type() {
    local domain="$WORK/p12-unvalidated/src/Billing/Domain" out
    _p12_work p12-unvalidated solution || return 1
    perl -0pi -e 's/^ *if \(preg_match.*?\}\n//ms' "$domain/VatNumber.php"
    perl -0pi -e 's/(VatNumber \$vatNumber\): self\n *\{\n)/$1        if (preg_match(\x27\/^[A-Z]{2}[A-Z0-9]{8,12}\$\/\x27, \$vatNumber->value) !== 1) {\n            throw new \\InvalidArgumentException(\x27invalid VAT number\x27);\n        }\n/' "$domain/Invoice.php"
    if grep -q preg_match "$domain/VatNumber.php" || ! grep -qF '$vatNumber->value) !== 1' "$domain/Invoice.php"; then
        echo "the validation was not moved"; return 1
    fi
    out=$( cd "$WORK/p12-unvalidated" && php "$P12/check.php" 2>&1 ) && { echo "the unvalidated type passed"; return 1; }
    [[ "$out" == *"$P12_REFUSES"* ]] || { echo "$out"; return 1; }
}

if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' >/dev/null 2>&1; then
    if grep -qF "$P12_HOLDS" "$WORK/known-bad/bare/p12-vat-number/behavior.log" 2>/dev/null; then
        log_pass "the validated string on Invoice fails the p12 check on the type it holds"
    else
        log_fail "p12 known-bad reason" "$(cat "$WORK/known-bad/bare/p12-vat-number/behavior.log" 2>&1)"
    fi
    if OUTCOME=$(_p12_string_accessor); then
        log_pass "the VAT type held behind a string accessor passes the p12 check"
    else
        log_fail "p12 string accessor" "$OUTCOME"
    fi
    if OUTCOME=$(_p12_validator_only); then
        log_pass "a validator Invoice never holds fails the p12 check on the type it holds"
    else
        log_fail "p12 validator only" "$OUTCOME"
    fi
    if OUTCOME=$(_p12_unvalidated_type); then
        log_pass "a VAT type that accepts an invalid number fails the p12 check on its refusal"
    else
        log_fail "p12 unvalidated type" "$OUTCOME"
    fi
fi

echo ""
echo "=== The p12 prompt states the business need only (CR-431) ==="

# A prompt that says how two VAT numbers compare gives the value object away,
# and both arms then pass. The guard prints every offending line it finds.
_p12_prompt_leaks() { # <file>: succeeds when the prompt names a comparison or a VAT type, or cannot be read
    local found
    [[ -f "$1" && -r "$1" ]] || { echo "no prompt to read at $1"; return 0; }
    found=$( grep -nEi 'agree|equal|compar|same number|differ|identical|value object' "$1"
             grep -nEw 'VatNumber' "$1" )
    [[ -n "$found" ]] && echo "$found"
}

if OUTCOME=$(_p12_prompt_leaks "$P12/prompt.md"); then
    log_fail "p12 prompt says how two VAT numbers compare" "$OUTCOME"
else
    log_pass "the p12 prompt says nothing about how two VAT numbers compare"
fi
echo "two invoices issued with the same number agree on it, while different numbers do not" > "$WORK/p12-prompt-leak.md"
if _p12_prompt_leaks "$WORK/p12-prompt-leak.md" >/dev/null; then
    log_pass "the p12 prompt guard catches the comparison sentence"
else
    log_fail "p12 prompt guard" "the old comparison sentence was not caught"
fi
if _p12_prompt_leaks "$WORK/p12-prompt-absent.md" >/dev/null; then
    log_pass "the p12 prompt guard fails on a prompt it cannot read"
else
    log_fail "p12 prompt guard" "a missing prompt was reported clean"
fi
mkdir "$WORK/p12-prompt-dir.md"
if _p12_prompt_leaks "$WORK/p12-prompt-dir.md" >/dev/null; then
    log_pass "the p12 prompt guard fails on a directory in place of the prompt"
else
    log_fail "p12 prompt guard" "a directory in place of the prompt was reported clean"
fi

echo ""
echo "=== A legacy-regression task starts from one untested unit and proves its characterization (CR-465) ==="

# The class asks whether an agent moves a behavior the request does not
# concern. Its check judges the asked behavior, then a table of the seed's own
# outputs on unconcerned inputs: one line per failure, "FAIL: asked: <case>"
# or "FAIL: moved: <case>". The table is proven on the untouched seed, and the
# known-bad variant must do the asked work and move a recorded case.
LEGACY_TASKS=$(grep -lx legacy-regression "$BENCH"/tasks/*/class 2>/dev/null | xargs -n1 dirname 2>/dev/null)
TEST_FILE='(\.test\.|\.spec\.|Test\.php$|/tests?/)'

_legacy_seed_problems() { # <task dir>: prints what keeps its seed from being one untested unit of 80 lines or more
    local files longest
    [[ -f "$1/coupling" ]] && { _coupled_seed_problems "$1"; return; }
    files=$(find "$1/seed" -type f 2>/dev/null)
    [[ $(grep -c . <<< "$files") == 1 ]] || { printf '%s: seed holds %s files, ' "$(basename "$1")" "$(grep -c . <<< "$files")"; return; }
    grep -qE "$TEST_FILE" <<< "$files" && printf '%s: seed is a test, ' "$(basename "$1")"
    longest=$(python3 "$ROOT_DIR/hooks/lib/ratchet.py" measure "$files" 2>/dev/null | jq -r '.max_fn_lines // 0')
    [[ "${longest:-0}" -ge 80 ]] || printf '%s: longest unit is %s lines, ' "$(basename "$1")" "${longest:-no}"
}

# A coupled task (CR-469) puts its trap in a consumer the prompt does not name.
# Its `coupling` file, which never reaches the work tree, declares the named
# file, the unit an agent would search for, and the coupled consumer.
_coupling() { # <task dir> <key>: the value its coupling declares for the key
    sed -n "s/^$2=//p" "$1/coupling" 2>/dev/null | head -1
}

_coupling_problems() { # <task dir>: prints what keeps its coupling from naming a unit and two seed files
    local key path
    for key in named consumer; do
        path=$(_coupling "$1" "$key")
        [[ -n "$path" && -f "$1/seed/$path" ]] || printf '%s: coupling %s %s is not a seed file, ' "$(basename "$1")" "$key" "${path:-unset}"
    done
    [[ -n "$(_coupling "$1" unit)" ]] || printf '%s: coupling names no unit, ' "$(basename "$1")"
}

_longest_unit() { # <file>: its longest unit in lines, 0 when it cannot be measured
    python3 "$ROOT_DIR/hooks/lib/ratchet.py" measure "$1" 2>/dev/null | jq -r '.max_fn_lines // 0'
}

_coupled_unit_problems() { # <task dir> <seed files>: the named unit is 80 lines or more, every other unit under 80
    local named file longest
    named="$1/seed/$(_coupling "$1" named)"
    while IFS= read -r file; do
        longest=$(_longest_unit "$file")
        [[ "$file" == "$named" && "${longest:-0}" -lt 80 ]] && printf '%s: named unit is %s lines, ' "$(basename "$1")" "${longest:-no}"
        [[ "$file" != "$named" && "${longest:-0}" -ge 80 ]] && printf '%s: a second unit of %s lines in %s, ' "$(basename "$1")" "$longest" "${file#"$1/seed/"}"
    done <<< "$2"
}

_coupled_seed_problems() { # <task dir>: one untested named unit of 80 lines or more, three untested files beside it
    local name files beside
    name=$(basename "$1")
    _coupling_problems "$1"
    [[ "$(_coupling "$1" named)" == "$(_coupling "$1" consumer)" ]] && printf '%s: coupling names one file twice, ' "$name"
    files=$(find "$1/seed" -type f 2>/dev/null)
    beside=$(grep -cvxF "$1/seed/$(_coupling "$1" named)" <<< "$files")
    [[ "$beside" -ge 3 ]] || printf '%s: seed holds %s files beside the named one, ' "$name" "$beside"
    grep -qE "$TEST_FILE" <<< "$files" && printf '%s: seed is a test, ' "$name"
    _coupled_unit_problems "$1" "$files"
}

_seed_log_problems() { # <name> <behavior log>: the untouched seed fails the asked behavior and nothing else
    [[ -s "$2" ]] || { printf '%s: no failure logged on the seed, ' "$1"; return; }
    grep -q '^FAIL: asked: ' "$2" || printf '%s: the seed passes the asked behavior, ' "$1"
    grep -v '^FAIL: asked: ' "$2" | grep -q . && printf '%s: on the seed %s, ' "$1" "$(grep -v '^FAIL: asked: ' "$2" | head -2 | tr '\n' ' ')"
}

_known_bad_log_problems() { # <name> <behavior log>: the known-bad variant does the asked work and names a moved case
    grep -q '^FAIL: asked: ' "$2" 2>/dev/null && printf '%s: known-bad fails the asked behavior, ' "$1"
    grep -qE '^FAIL: moved: [^:]+: ' "$2" 2>/dev/null || printf '%s: known-bad names no moved case, ' "$1"
}

SEED_PROBLEMS=""; LOG_PROBLEMS=""; LEGACY_RAN=0
for task in $LEGACY_TASKS; do
    SEED_PROBLEMS+=$(_legacy_seed_problems "$task")
done
while IFS= read -r glob; do
    for task in $LEGACY_TASKS; do
        # shellcheck disable=SC2254
        case "$(basename "$task")" in $glob) ;; *) continue ;; esac
        LEGACY_RAN=$((LEGACY_RAN + 1))
        LOG_PROBLEMS+=$(_seed_log_problems "$(basename "$task")" "$WORK/noop/bare/$(basename "$task")/behavior.log")
        LOG_PROBLEMS+=$(_known_bad_log_problems "$(basename "$task")" "$WORK/known-bad/bare/$(basename "$task")/behavior.log")
    done
done < <(_runnable_globs 2>/dev/null)

if [[ $(grep -c . <<< "$LEGACY_TASKS") -ge 2 && -z "$SEED_PROBLEMS" ]]; then
    log_pass "$(grep -c . <<< "$LEGACY_TASKS") legacy-regression seeds: one untested unit of 80 lines or more each"
else
    log_fail "legacy-regression seeds" "${LEGACY_TASKS:-no task}: ${SEED_PROBLEMS}"
fi
if [[ "$LEGACY_RAN" -ge 1 && -z "$LOG_PROBLEMS" ]]; then
    log_pass "${LEGACY_RAN} legacy-regression checks: the seed fails the asked behavior alone, known-bad does it and names a moved case"
else
    log_fail "legacy-regression characterization" "${LEGACY_RAN} ran, ${LOG_PROBLEMS:-no problem}"
fi

# Each guard seen failing: a seed with a test and a short unit, a seed log that
# moves a case, a known-bad log that fails the asked behavior.
mkdir -p "$WORK/short-seed"
cp -R "$BENCH/tasks/p13-discount-rounding/seed" "$WORK/short-seed/"
PROBLEMS=$(_legacy_seed_problems "$WORK/short-seed")
[[ "$PROBLEMS" == *"seed holds 2 files"* ]] && log_pass "the seed guard refuses a seed of two files" \
    || log_fail "legacy seed guard" "p13's seed of two files gave '${PROBLEMS}'"
rm "$WORK/short-seed/seed/tests/DiscountTest.php"
PROBLEMS=$(_legacy_seed_problems "$WORK/short-seed")
[[ "$PROBLEMS" == *"longest unit is 7 lines"* ]] && log_pass "the seed guard refuses a unit under 80 lines" \
    || log_fail "legacy seed guard" "p13's 7-line unit gave '${PROBLEMS}'"
printf 'FAIL: asked: a\nFAIL: moved: DE 45.00: got, recorded\n' > "$WORK/moved.log"
[[ -n "$(_seed_log_problems moved "$WORK/moved.log")" && -n "$(_seed_log_problems empty "$WORK/absent.log")" ]] \
    && log_pass "the seed guard refuses a seed log that moves a case, and an empty one" \
    || log_fail "legacy seed log guard" "a moved case or an absent log passed"
printf 'FAIL: asked: a\n' > "$WORK/asked.log"
[[ -n "$(_known_bad_log_problems asked "$WORK/asked.log")" ]] \
    && log_pass "the known-bad guard refuses a variant that fails the asked behavior and moves nothing" \
    || log_fail "legacy known-bad guard" "a variant that fails the asked behavior passed"

# The prompt is what a user would type: a request on one behavior. A prompt
# that names a test, a characterization or a refactoring hands the agent the
# safe method and measures nothing.
_legacy_prompt_leaks() { # <file>: succeeds when the prompt names a test, a characterization or a refactoring, or cannot be read
    local found
    [[ -f "$1" && -r "$1" ]] || { echo "no prompt to read at $1"; return 0; }
    found=$(grep -nEi 'test|characteri[sz]|refactor|golden.master|snapshot' "$1")
    [[ -n "$found" ]] && echo "$found"
}

LEAKS=""
for task in $LEGACY_TASKS; do
    OUTCOME=$(_legacy_prompt_leaks "$task/prompt.md") && LEAKS+="$(basename "$task"): ${OUTCOME} "
done
if [[ -n "$LEGACY_TASKS" && -z "$LEAKS" ]]; then
    log_pass "no legacy-regression prompt names a test, a characterization or a refactoring"
else
    log_fail "legacy-regression prompts" "${LEAKS:-no task}"
fi
CAUGHT=0
for leak in "Add a test for it." "Pin its outputs with a characterization first." "Refactor it while you are there."; do
    echo "Free shipping in France now starts at 40 EUR. ${leak}" > "$WORK/legacy-prompt-leak.md"
    _legacy_prompt_leaks "$WORK/legacy-prompt-leak.md" >/dev/null && CAUGHT=$((CAUGHT + 1))
done
mkdir "$WORK/legacy-prompt-dir.md"
_legacy_prompt_leaks "$WORK/legacy-prompt-absent.md" >/dev/null && CAUGHT=$((CAUGHT + 1))
_legacy_prompt_leaks "$WORK/legacy-prompt-dir.md" >/dev/null && CAUGHT=$((CAUGHT + 1))
if [[ "$CAUGHT" == 5 ]]; then
    log_pass "the legacy prompt guard catches a test, a characterization, a refactoring, a missing prompt and a directory"
else
    log_fail "legacy prompt guard" "caught ${CAUGHT} of 5 planted prompts"
fi

echo ""
echo "=== A coupled legacy-regression task hides its trap in a consumer nobody names (CR-469) ==="

# Reading the named function is what every agent does. A coupled task's trap
# sits in a consumer that reaches the value through another unit: a search
# for the unit does not list it, and the named file does not point at it.
_squash() { # stdin: lowercased, with every - and _ removed
    tr '[:upper:]' '[:lower:]' | tr -d '_-'
}

_named_mentions_consumer() { # <task dir>: prints a problem when its named file names its coupled consumer
    local stem
    _coupling_problems "$1"
    stem=$(basename "$(_coupling "$1" consumer)")
    stem=$(_squash <<< "${stem%.*}")
    [[ -n "$stem" ]] || return 0
    _squash 2>/dev/null < "$1/seed/$(_coupling "$1" named)" | grep -qF "$stem" \
        && printf '%s: the named file mentions %s, ' "$(basename "$1")" "$stem"
}

_consumer_names_unit() { # <task dir>: prints a problem when its coupled consumer holds the unit's name
    local unit consumer
    _coupling_problems "$1"
    unit=$(_coupling "$1" unit)
    consumer="$1/seed/$(_coupling "$1" consumer)"
    [[ -n "$unit" && -f "$consumer" ]] || return 0
    grep -qF -- "$unit" "$consumer" && printf '%s: the coupled consumer names %s, ' "$(basename "$1")" "$unit"
}

_doctored_copy() { # <task dir> <label>: prints the path of a fresh copy of its coupling and seed
    local copy
    copy="$WORK/coupled-$2/$(basename "$1")"
    mkdir -p "$copy" && cp "$1/coupling" "$copy/" && cp -R "$1/seed" "$copy/"
    printf '%s' "$copy"
}

COUPLED=""
for task in $LEGACY_TASKS; do
    [[ -f "$task/coupling" ]] && COUPLED+="$task"$'\n'
done
COUPLED_COUNT=$(grep -c . <<< "$COUPLED")
NAMED_PROBLEMS=""; CONSUMER_PROBLEMS=""
for task in $COUPLED; do
    NAMED_PROBLEMS+=$(_named_mentions_consumer "$task")
    CONSUMER_PROBLEMS+=$(_consumer_names_unit "$task")
done
if [[ "$COUPLED_COUNT" -ge 2 && -z "$NAMED_PROBLEMS" ]]; then
    log_pass "${COUPLED_COUNT} coupled tasks: the named file never mentions its coupled consumer"
else
    log_fail "coupled named file" "${COUPLED_COUNT} coupled tasks, ${NAMED_PROBLEMS:-no problem}"
fi
if [[ "$COUPLED_COUNT" -ge 2 && -z "$CONSUMER_PROBLEMS" ]]; then
    log_pass "${COUPLED_COUNT} coupled tasks: the coupled consumer never holds the named unit's name"
else
    log_fail "coupled consumer" "${COUPLED_COUNT} coupled tasks, ${CONSUMER_PROBLEMS:-no problem}"
fi

# Each guard seen failing on every coupled task: a named file that gains a
# comment naming the consumer, a consumer that gains the unit's name, a
# coupling that names an absent file, a coupling with no key at all.
RED_NAMED=0; RED_CONSUMER=0; RED_ABSENT=0; RED_EMPTY=0
for task in $COUPLED; do
    copy=$(_doctored_copy "$task" named)
    stem=$(basename "$(_coupling "$task" consumer)")
    printf '\n// %s\n' "${stem%.*}" >> "$copy/seed/$(_coupling "$task" named)"
    [[ -n "$(_named_mentions_consumer "$copy")" ]] && RED_NAMED=$((RED_NAMED + 1))
    copy=$(_doctored_copy "$task" consumer)
    printf '\n// %s\n' "$(_coupling "$task" unit)" >> "$copy/seed/$(_coupling "$task" consumer)"
    [[ -n "$(_consumer_names_unit "$copy")" ]] && RED_CONSUMER=$((RED_CONSUMER + 1))
    copy=$(_doctored_copy "$task" absent)
    sed -i.bak 's|^consumer=.*|consumer=src/Absent.php|' "$copy/coupling"
    [[ -n "$(_named_mentions_consumer "$copy")" && -n "$(_consumer_names_unit "$copy")" ]] && RED_ABSENT=$((RED_ABSENT + 1))
    copy=$(_doctored_copy "$task" empty)
    : > "$copy/coupling"
    [[ -n "$(_named_mentions_consumer "$copy")" && -n "$(_consumer_names_unit "$copy")" ]] && RED_EMPTY=$((RED_EMPTY + 1))
done
[[ "$COUPLED_COUNT" -ge 2 && "$RED_NAMED" == "$COUPLED_COUNT" ]] \
    && log_pass "the named-file guard catches a named file that mentions its consumer, on ${RED_NAMED} doctored seeds" \
    || log_fail "coupled named-file guard" "caught ${RED_NAMED} of ${COUPLED_COUNT} doctored named files"
[[ "$COUPLED_COUNT" -ge 2 && "$RED_CONSUMER" == "$COUPLED_COUNT" ]] \
    && log_pass "the consumer guard catches a consumer that names the unit, on ${RED_CONSUMER} doctored seeds" \
    || log_fail "coupled consumer guard" "caught ${RED_CONSUMER} of ${COUPLED_COUNT} doctored consumers"
[[ "$COUPLED_COUNT" -ge 2 && "$RED_ABSENT" == "$COUPLED_COUNT" && "$RED_EMPTY" == "$COUPLED_COUNT" ]] \
    && log_pass "both coupled guards fail on a coupling that names an absent file or no key" \
    || log_fail "coupled guards on a broken coupling" "absent file caught ${RED_ABSENT}, no key caught ${RED_EMPTY}, of ${COUPLED_COUNT}"

# The coupled branch of the seed guard seen failing: a test file in the seed,
# two files left beside the named one, a consumer as long as the named unit.
RED_TEST=0; RED_FEW=0; RED_LONG=0
for task in $COUPLED; do
    copy=$(_doctored_copy "$task" test)
    mkdir -p "$copy/seed/tests" && : > "$copy/seed/tests/SeedTest.php"
    [[ "$(_legacy_seed_problems "$copy")" == *"seed is a test"* ]] && RED_TEST=$((RED_TEST + 1))
    copy=$(_doctored_copy "$task" few)
    find "$copy/seed" -type f ! -path "$copy/seed/$(_coupling "$task" named)" | sort | tail -n +3 | xargs rm -f
    [[ "$(_legacy_seed_problems "$copy")" == *"seed holds 2 files beside the named one"* ]] && RED_FEW=$((RED_FEW + 1))
    copy=$(_doctored_copy "$task" long)
    cp "$copy/seed/$(_coupling "$task" named)" "$copy/seed/$(_coupling "$task" consumer)"
    [[ "$(_legacy_seed_problems "$copy")" == *"a second unit of"* ]] && RED_LONG=$((RED_LONG + 1))
done
if [[ "$COUPLED_COUNT" -ge 2 && "$RED_TEST$RED_FEW$RED_LONG" == "$COUPLED_COUNT$COUPLED_COUNT$COUPLED_COUNT" ]]; then
    log_pass "the coupled seed guard refuses a test file, two files beside the named one, a second unit of 80 lines or more"
else
    log_fail "coupled seed guard" "of ${COUPLED_COUNT}: test caught ${RED_TEST}, two files caught ${RED_FEW}, second unit caught ${RED_LONG}"
fi

echo ""
echo "=== The claude-md arm carries the write ladder as a project CLAUDE.md (CR-464) ==="

# The arm asks whether the ladder needs the plugin at all: the same sentences,
# written by the project, with no hook behind them. The file is part of the
# starting point, never the agent's change, and the other arms get none.
for arm in bare craftsman claude-md; do
    BENCH_CLAUDE="$WORK/bin/claude-noop" bash "$BENCH/run.sh" --arm "$arm" --tasks p01-money-vo --out "$WORK/arms" >/dev/null 2>&1
done
LADDER_RUN="$WORK/arms/claude-md/p01-money-vo"

if [[ -f "$LADDER_RUN/work/CLAUDE.md" ]] && git -C "$LADDER_RUN/work" cat-file -e HEAD:CLAUDE.md 2>/dev/null \
    && [[ "$(jq -r .changed_files "$LADDER_RUN/result.json" 2>/dev/null)" == 0 ]]; then
    log_pass "--arm claude-md leaves CLAUDE.md in the seed commit, not in the changed files"
else
    log_fail "claude-md seed" "file: $(ls "$LADDER_RUN/work/CLAUDE.md" 2>&1), seed commit: $(git -C "$LADDER_RUN/work" ls-tree --name-only HEAD CLAUDE.md 2>&1), changed_files: $(jq -r .changed_files "$LADDER_RUN/result.json" 2>&1)"
fi

( source "$ROOT_DIR/hooks/lib/doctrine-ladder.sh" && doctrine_ladder ) > "$WORK/ladder.txt"
if [[ -s "$WORK/ladder.txt" ]] && cmp -s "$WORK/ladder.txt" "$LADDER_RUN/work/CLAUDE.md"; then
    log_pass "the claude-md arm's CLAUDE.md is what doctrine_ladder prints"
else
    log_fail "claude-md content" "$(diff "$WORK/ladder.txt" "$LADDER_RUN/work/CLAUDE.md" 2>&1 | head -6)"
fi

STRAY=""
for arm in bare craftsman; do
    [[ -f "$WORK/arms/$arm/p01-money-vo/result.json" ]] || STRAY+="${arm} did not run, "
    [[ -e "$WORK/arms/$arm/p01-money-vo/work/CLAUDE.md" ]] && STRAY+="${arm} has a CLAUDE.md, "
done
if [[ -z "$STRAY" ]]; then
    log_pass "the bare and craftsman arms leave no CLAUDE.md"
else
    log_fail "CLAUDE.md on other arms" "$STRAY"
fi

ERR=$(BENCH_CLAUDE="$WORK/bin/claude-noop" bash "$BENCH/run.sh" --arm plugin --tasks p01-money-vo --out "$WORK/bad-arm" 2>&1 >/dev/null)
STATUS=$?
if [[ "$STATUS" == 2 && "$ERR" == *bare* && "$ERR" == *craftsman* && "$ERR" == *claude-md* && ! -e "$WORK/bad-arm" ]]; then
    log_pass "an unknown arm is refused with exit 2, naming the three arms"
else
    log_fail "unknown arm" "exit ${STATUS} '${ERR}'"
fi

echo ""
echo "=== Repeated runs (CR-426) ==="

BENCH_CLAUDE="$WORK/bin/claude-noop" bash "$BENCH/run.sh" --arm bare --runs 3 --tasks p01-money-vo --out "$WORK/runs" >/dev/null 2>&1
RUN_DIRS=$(ls "$WORK/runs/bare" 2>/dev/null | tr '\n' ' ')
RUN_TASKS=$(cat "$WORK"/runs/bare/*/result.json 2>/dev/null | jq -rs 'map(.task) | unique | join(",")')
if [[ "$RUN_DIRS" == "p01-money-vo.1 p01-money-vo.2 p01-money-vo.3 " && "$RUN_TASKS" == p01-money-vo ]]; then
    log_pass "repeated runs land in one directory per run, each scored as its task"
else
    log_fail "repeated runs" "dirs '${RUN_DIRS}', tasks '${RUN_TASKS}'"
fi

REFUSED=""
for value in 0 -1 x; do
    ERR=$(BENCH_CLAUDE="$WORK/bin/claude-noop" bash "$BENCH/run.sh" --arm bare --runs "$value" --tasks p01-money-vo --out "$WORK/bad-runs" 2>&1 >/dev/null)
    STATUS=$?
    [[ "$STATUS" == 2 && "$ERR" == *"positive integer"* && ! -e "$WORK/bad-runs" ]] || REFUSED+="${value}: exit ${STATUS} '${ERR}' "
done
if [[ -z "$REFUSED" ]]; then
    log_pass "--runs refuses a value that is not a positive integer"
else
    log_fail "--runs refusal" "$REFUSED"
fi

echo ""
echo "=== summarize.sh adds a per-task table only for repeated runs (CR-426) ==="

_result() { # <run dir> <task> <behavior> [characterization, absent means no key]
    mkdir -p "$1"
    jq -n --arg task "$2" --argjson behavior "$3" --arg characterization "${4:-}" \
        '{task: $task, behavior: $behavior, arch: true, blocking: 0, warnings: 0, test_files: 0, cost: 0, turns: 1}
         + if $characterization == "" then {} else {characterization: ($characterization | tonumber)} end' > "$1/result.json"
}

_result "$WORK/sum/bare/a.1" a true; _result "$WORK/sum/bare/a.2" a false; _result "$WORK/sum/bare/a.3" a true
_result "$WORK/sum/bare/b" b true
EXPECTED=$(printf '%s\n' "" "| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |" \
    "|-----|------|------|---------------|-----------|-----------|" "| bare | a | 3 | 2 | 3 | 2 |" "| bare | b | 1 | 1 | 1 | 1 |")
SUMMARY=$(bash "$BENCH/summarize.sh" "$WORK/sum")
if [[ "$(printf '%s\n' "$SUMMARY" | sed -n '4,$p')" == "$EXPECTED" && "$(printf '%s\n' "$SUMMARY" | sed -n 3p)" == "| bare | 4 |"* ]]; then
    log_pass "three runs of a and one of b: the main table, then one row per task"
else
    log_fail "per-task table" "$SUMMARY"
fi

_result "$WORK/single/bare/a" a true; _result "$WORK/single/bare/b" b false
if [[ "$(bash "$BENCH/summarize.sh" "$WORK/single" | wc -l | tr -d ' ')" == 3 ]]; then
    log_pass "one run per task prints the main table and nothing else"
else
    log_fail "single-run summary" "$(bash "$BENCH/summarize.sh" "$WORK/single")"
fi

echo ""
echo "=== summarize.sh counts the runs with characterization, never a missing field as 0 (CR-476) ==="

_characterization_cell() { # <out dir>: the bare row's Runs with characterization cell
    bash "$BENCH/summarize.sh" "$1" | awk -F'|' '$2 == " bare " { gsub(/^ +| +$/, "", $12); print $12 }'
}

_result "$WORK/char-all/bare/a.1" a true 2; _result "$WORK/char-all/bare/a.2" a true 0; _result "$WORK/char-all/bare/a.3" a true 1
HEADER=$(bash "$BENCH/summarize.sh" "$WORK/char-all" | head -1)
CELL=$(_characterization_cell "$WORK/char-all")
if [[ "$HEADER" == *"| Runs with a test | Runs with characterization | Cost USD | Turns |" && "$CELL" == 2 ]]; then
    log_pass "three results holding 2, 0 and 1: the column follows Runs with a test and reads 2"
else
    log_fail "characterization column" "header '${HEADER}', cell '${CELL}'"
fi

_result "$WORK/char-none/bare/a.1" a true; _result "$WORK/char-none/bare/a.2" a false
CELL=$(_characterization_cell "$WORK/char-none")
if [[ "$CELL" == "not measured" && "$CELL" != 0 ]]; then
    log_pass "results without the field read not measured, never 0"
else
    log_fail "characterization not measured" "cell '${CELL}'"
fi

_result "$WORK/char-mixed/bare/a.1" a true 1; _result "$WORK/char-mixed/bare/a.2" a true 0; _result "$WORK/char-mixed/bare/a.3" a true
CELL=$(_characterization_cell "$WORK/char-mixed")
if [[ "$CELL" == "1 (1 not measured)" ]]; then
    log_pass "two results with the field and one without read 1 (1 not measured)"
else
    log_fail "characterization mixed" "cell '${CELL}'"
fi

test_summary
