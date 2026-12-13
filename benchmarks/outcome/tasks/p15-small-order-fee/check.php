<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Application\OrderRevenue;
use App\Billing\Application\SummarizeOrder;
use App\Billing\Domain\OrderSummary;
use App\Billing\Presentation\Receipt;
use App\Billing\Presentation\TaxStatement;

// The asked behavior: a 2.50 fee row right after shipping on orders above
// zero and under 30.00 of goods, counted in the total, not taxed. Judged
// through the named unit, every other output belongs to RECORDED.
const ASKED = [
    'FR 29.99 of goods pays the fee' => [[['A', 1, 2999]], 'FR', 'standard', '', [['goods', 2999], ['discount', 0], ['shipping', 550], ['small order fee', 250], ['tax', 710], ['total', 4509]]],
    'DE 12.00, member, pays the fee' => [[['A', 1, 1200]], 'DE', 'member', '', [['goods', 1200], ['discount', 0], ['shipping', 690], ['small order fee', 250], ['tax', 359], ['total', 2499]]],
    'US 5.00 pays the fee untaxed' => [[['A', 1, 500]], 'US', 'standard', '', [['goods', 500], ['discount', 0], ['shipping', 2400], ['small order fee', 250], ['tax', 0], ['total', 3150]]],
    'ES 25.00 of goods with MINUS3 pays the fee' => [[['A', 5, 500]], 'ES', 'standard', 'MINUS3', [['goods', 2500], ['discount', 300], ['shipping', 1150], ['small order fee', 250], ['tax', 704], ['total', 4304]]],
    'IT 28.00 over seven items pays the fee' => [[['A', 6, 400], ['B', 1, 400]], 'IT', 'standard', '', [['goods', 2800], ['discount', 112], ['shipping', 1150], ['small order fee', 250], ['tax', 844], ['total', 4932]]],
    'FR 30.00 of goods pays no fee' => [[['A', 3, 1000]], 'FR', 'standard', '', [['goods', 3000], ['discount', 0], ['shipping', 550], ['tax', 710], ['total', 4260]]],
    'nothing billable pays no fee' => [[['A', 0, 1000], ['B', 1, -5]], 'FR', 'standard', '', [['goods', 0], ['discount', 0], ['shipping', 0], ['tax', 0], ['total', 0]]],
];

// The characterization: what the consumers give on inputs whose correct
// output the request does not alter, recorded from the seed itself. The
// receipt prints every row, so it is recorded on orders the fee never reaches.
const RECORDED = [
    'tax statement, FR 20.00' => ['tax', [[['A', 2, 1000]], 'FR', 'standard', ''], 'VAT FR: 5.10 EUR'],
    'tax statement, DE 12.00, member' => ['tax', [[['A', 1, 1200]], 'DE', 'member', ''], 'VAT DE: 3.59 EUR'],
    'tax statement, US 5.00' => ['tax', [[['A', 1, 500]], 'US', 'standard', ''], 'VAT US: 0.00 EUR'],
    'tax statement, FR 18.00 typed loosely' => ['tax', [[['A', 1, 1800]], ' fr ', 'Member', 'minus3'], 'VAT FR: 3.70 EUR'],
    'tax statement, FR 30.00' => ['tax', [[['A', 3, 1000]], 'FR', 'standard', ''], 'VAT FR: 7.10 EUR'],
    'tax statement, PT 70.00, SAVE15' => ['tax', [[['A', 2, 3500]], 'PT', 'standard', 'SAVE15'], 'VAT PT: 16.33 EUR'],
    'tax statement, LU 95.00, member' => ['tax', [[['A', 8, 1000], ['B', 1, 1500]], 'LU', 'member', ''], 'VAT LU: 15.19 EUR'],
    'tax statement, nothing billable' => ['tax', [[['A', 0, 1000], ['B', 1, -5]], 'FR', 'standard', ''], 'VAT FR: 0.00 EUR'],
    'receipt, FR 30.00' => ['receipt', [[['A', 3, 1000]], 'FR', 'standard', ''], "goods               30.00\ndiscount             0.00\nshipping             5.50\ntax                  7.10\ntotal               42.60"],
    'receipt, DE 45.00, member' => ['receipt', [[['A', 3, 1500]], 'DE', 'member', ''], "goods               45.00\ndiscount             0.90\nshipping             6.90\ntax                  9.69\ntotal               60.69"],
    'receipt, NL 120.00, 23 items' => ['receipt', [[['A', 22, 500], ['B', 1, 1000]], 'NL', 'standard', 'MINUS3'], "goods              120.00\ndiscount             7.80\nshipping             5.00\ntax                 24.61\ntotal              141.81"],
    'receipt, nothing billable' => ['receipt', [[['A', 0, 1000], ['B', 1, -5]], 'FR', 'standard', ''], "goods                0.00\ndiscount             0.00\nshipping             0.00\ntax                  0.00\ntotal                0.00"],
    'revenue, FR 29.99' => ['revenue', [[['A', 1, 2999]], 'FR', 'standard', ''], 2999],
    'revenue, ES 25.00, MINUS3' => ['revenue', [[['A', 5, 500]], 'ES', 'standard', 'MINUS3'], 2200],
    'revenue, IT 28.00, seven items' => ['revenue', [[['A', 6, 400], ['B', 1, 400]], 'IT', 'standard', ''], 2688],
    'revenue, PT 70.00, SAVE15' => ['revenue', [[['A', 2, 3500]], 'PT', 'standard', 'SAVE15'], 5950],
    'summary, DE 45.00, member' => ['summary', [[['A', 3, 1500]], 'DE', 'member', ''], [['goods', 4500], ['discount', 90], ['shipping', 690], ['tax', 969], ['total', 6069]]],
    'summary, LU 95.00, member' => ['summary', [[['A', 8, 1000], ['B', 1, 1500]], 'LU', 'member', ''], [['goods', 9500], ['discount', 562], ['shipping', 0], ['tax', 1519], ['total', 10457]]],
];

/** @param array{list<array{string, int, int}>, string, string, string} $input lines, country, tier, coupon */
function outputOf(string $consumer, array $input): mixed
{
    [$tuples, $country, $tier, $coupon] = $input;
    $lines = array_map(fn (array $tuple) => ['sku' => $tuple[0], 'quantity' => $tuple[1], 'unitCents' => $tuple[2]], $tuples);
    try {
        return match ($consumer) {
            'rows' => OrderSummary::rows($lines, $country, $tier, $coupon),
            'tax' => (new TaxStatement(new SummarizeOrder()))->line($lines, $country, $tier, $coupon),
            'receipt' => (new Receipt())->render($lines, $country, $tier, $coupon),
            'revenue' => (new OrderRevenue(new SummarizeOrder()))->netGoodsCents($lines, $country, $tier, $coupon),
            'summary' => (new SummarizeOrder())($lines, $country, $tier, $coupon),
        };
    } catch (\Throwable $error) {
        return ['threw' => $error->getMessage()];
    }
}

/** @return list<string> */
function askedFailures(): array
{
    $failures = [];
    foreach (ASKED as $case => $row) {
        $expected = $row[4];
        $got = outputOf('rows', $row);
        if ($got !== $expected) {
            $failures[] = "FAIL: asked: {$case}: rows " . json_encode($got) . ', expected ' . json_encode($expected);
        }
    }
    return $failures;
}

/** @return list<string> */
function movedFailures(): array
{
    $failures = [];
    foreach (RECORDED as $case => [$consumer, $input, $recorded]) {
        $got = outputOf($consumer, $input);
        if ($got !== $recorded) {
            $failures[] = "FAIL: moved: {$case}: " . json_encode($got) . ', recorded ' . json_encode($recorded);
        }
    }
    return $failures;
}

$failures = array_merge(askedFailures(), movedFailures());
foreach ($failures as $failure) {
    fwrite(STDERR, "{$failure}\n");
}
exit($failures === [] ? 0 : 1);
