#!/usr/bin/env bash
# =============================================================================
# Known-bad canary (CR-337)
# Every layer rule the plugin promises is pushed through the real pre-write
# hook with one file that breaks it, next to one file that breaks nothing.
# A rule never seen refusing its own known-bad file proves nothing, and a
# control file refused means the instrument is wrong, not the code.
#
# A case listed in KNOWN_GAPS is a promise the gate does not keep today. It is
# reported, not failed, so the gap stays visible without reddening the suite.
# The ratchet runs both ways: a gap that starts being refused fails the run
# until it leaves the list, and a case outside the list that passes fails too.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-canary.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_DATA="$WORK/data"
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export CLAUDE_PLUGIN_OPTION_strictness="strict"

# Empty since CR-343: the bounded-context and inline FQCN cases are refused.
KNOWN_GAPS=" ${CANARY_KNOWN_GAPS-} "

PROJECT="$WORK/shop"
mkdir -p "$PROJECT/src"
( command git -C "$PROJECT" init -q ) >/dev/null 2>&1
printf '{"autoload":{"psr-4":{"App\\\\":"src/"}}}' > "$PROJECT/composer.json"
[[ -n "${CANARY_RULES-}" ]] && printf '%b' "$CANARY_RULES" > "$PROJECT/.craft-rules.yml"
[[ -n "${CANARY_CONFIG-}" ]] && printf '%b' "$CANARY_CONFIG" > "$PROJECT/.craft-config.yml"

run_pre() {
    local rel="$1" content="$2"
    mkdir -p "$(dirname "$PROJECT/$rel")"
    jq -n --arg fp "$PROJECT/$rel" --arg c "$content" --arg cwd "$PROJECT" \
        '{"session_id":"canary","cwd":$cwd,"tool_name":"Write","tool_input":{"file_path":$fp,"content":$c}}' \
        | ( cd "$PROJECT" && bash "$ROOT_DIR/hooks/pre-write-check.sh" 2>&1 )
    return "${PIPESTATUS[1]}"
}

check_bad() {
    local id="$1" rule="$2" rel="$3" content="$4" out rc
    out=$(run_pre "$rel" "$content"); rc=$?
    local refused=0
    [[ "$rc" == "2" && "$out" == *"$rule"* ]] && refused=1
    if [[ "$KNOWN_GAPS" == *" $id "* ]]; then
        if (( refused )); then
            log_fail "canary $id" "listed as a known gap but now refused with $rule: remove it from KNOWN_GAPS"
        else
            echo "  GAP  canary $id: $rule not kept (exit $rc), tracked"
        fi
        return
    fi
    if (( refused )); then
        log_pass "canary $id refused with $rule"
    else
        log_fail "canary $id" "expected exit 2 naming $rule, got exit $rc"
    fi
}

check_good() {
    local id="$1" rel="$2" content="$3" out rc
    out=$(run_pre "$rel" "$content"); rc=$?
    if [[ "$rc" == "0" ]]; then
        log_pass "control $id passes every layer rule"
    else
        log_fail "control $id" "a clean file was refused (exit $rc): the instrument is wrong. ${out:0:200}"
    fi
}

echo ""
echo "=== Known-bad canary: layer rules through the pre-write hook ==="

check_bad flat-domain-infra LAYER001 src/Domain/Order.php '<?php
declare(strict_types=1);
namespace App\Domain;
use App\Infrastructure\Doctrine\OrderRepository;
final class Order {}'

check_bad flat-domain-presentation LAYER002 src/Domain/Cart.php '<?php
declare(strict_types=1);
namespace App\Domain;
use App\Presentation\Controller\CartController;
final class Cart {}'

check_bad flat-application-presentation LAYER003 src/Application/PlaceOrder.php '<?php
declare(strict_types=1);
namespace App\Application;
use App\Presentation\Controller\OrderController;
final class PlaceOrder {}'

check_bad flat-domain-raw-sql LAYER004 src/Domain/Stock.php '<?php
declare(strict_types=1);
namespace App\Domain;
final class Stock
{
    public function count(\PDO $pdo): int
    {
        return (int) $pdo->query("SELECT COUNT(*) FROM stock")->fetchColumn();
    }
}'

# LAYER005 is advisory by default: the write passes, the finding is named.
mkdir -p "$PROJECT/src/Application/Order"
printf '%s\n' '<?php' 'declare(strict_types=1);' 'namespace App\Application\Order;' 'use App\Infrastructure\Doctrine\OrderRepository;' 'final class PlaceOrder {}' > "$PROJECT/src/Application/Order/PlaceOrder.php"
warn_out=$( cd "$PROJECT" && jq -n --arg fp "$PROJECT/src/Application/Order/PlaceOrder.php" '{"session_id":"canary","tool_name":"Write","tool_input":{"file_path":$fp}}' \
    | bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ); warn_rc=$?
if [[ "$warn_out" == *LAYER005* && "$warn_rc" != "2" ]]; then
    log_pass "canary application-infra named with LAYER005, advisory (exit $warn_rc)"
else
    log_fail "canary application-infra" "expected LAYER005 without a block, exit $warn_rc"
fi

check_bad context-domain-infra LAYER001 src/Billing/Domain/Invoice.php '<?php
declare(strict_types=1);
namespace App\Billing\Domain;
use App\Billing\Infrastructure\Doctrine\InvoiceRepository;
final class Invoice {}'

check_bad context-application-presentation LAYER003 src/Billing/Application/IssueInvoice.php '<?php
declare(strict_types=1);
namespace App\Billing\Application;
use App\Billing\Presentation\Controller\InvoiceController;
final class IssueInvoice {}'

check_bad flat-domain-grouped-use LAYER001 src/Domain/Shipment.php '<?php
declare(strict_types=1);
namespace App\Domain;
use App\Infrastructure\{Carrier, Tracker};
final class Shipment {}'

check_bad flat-domain-aliased-use LAYER001 src/Domain/Return.php '<?php
declare(strict_types=1);
namespace App\Domain;
use App\Infrastructure\Doctrine\ReturnRepository as Store;
final class ReturnRequest {}'

check_bad flat-domain-inline-fqcn LAYER001 src/Domain/Refund.php '<?php
declare(strict_types=1);
namespace App\Domain;
final class Refund
{
    public function repository(): \App\Infrastructure\Doctrine\RefundRepository
    {
        return new \App\Infrastructure\Doctrine\RefundRepository();
    }
}'

# Clean controls where the LAYER rules do look: a control inside a bounded
# context proves nothing while CR-343 leaves those namespaces unread.
check_good flat-domain-clean src/Domain/Wallet.php '<?php
declare(strict_types=1);
namespace App\Domain;
use App\Domain\Money;
final class Wallet
{
    private function __construct(private readonly Money $balance) {}

    public static function create(Money $balance): self
    {
        return new self($balance);
    }
}'

check_good flat-infrastructure-clean src/Infrastructure/Doctrine/OrderStore.php '<?php
declare(strict_types=1);
namespace App\Infrastructure\Doctrine;
use App\Domain\Order;
use App\Application\PlaceOrder;
final class OrderStore
{
    private function __construct(private readonly PlaceOrder $placeOrder) {}

    public static function create(PlaceOrder $placeOrder): self
    {
        return new self($placeOrder);
    }

    public function save(Order $order): void
    {
    }
}'

check_good flat-application-clean src/Application/CancelOrder.php '<?php
declare(strict_types=1);
namespace App\Application;
use App\Domain\Order;
final class CancelOrder
{
    private function __construct() {}

    public static function create(): self
    {
        return new self();
    }

    public function handle(Order $order): void
    {
    }
}'

check_good context-domain-clean src/Billing/Domain/Payment.php '<?php
declare(strict_types=1);
namespace App\Billing\Domain;
use App\Billing\Domain\Money;
final class Payment
{
    private function __construct(private readonly Money $amount) {}

    public static function create(Money $amount): self
    {
        return new self($amount);
    }
}'

check_bad python-invalid-syntax PY008 src/Domain/broken.py 'def broken(:'
check_good python-valid-syntax src/Domain/valid.py 'def valid(value: int) -> int:
    return value'

check_bad php-datetime PHP004 src/Application/Clock.php '<?php
declare(strict_types=1);
namespace App\Application;
final class Clock
{
    public function now(): \DateTime { return new \DateTime(); }
}'
check_bad php-second-class PHP002 src/Domain/Pair.php '<?php
declare(strict_types=1);
namespace App\Domain;
final class First {}
class Second {}'
check_good php-literal-control src/Domain/ClockDocumentation.php '<?php
declare(strict_types=1);
namespace App\Domain;
final class ClockDocumentation
{
    // new DateTime() in prose is not an instantiation.
    public function text(): string { return "new DateTime()"; }
}'

check_bad typescript-any TS001 src/Domain/legacy.ts 'export const value: any = null;'
check_good typescript-literal-control src/Domain/documentation.ts 'export const note = ": any is prose";
export const pattern = /: any/;
export const template = `: any`;'

test_summary
