<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Domain\OrderQuote;

// The asked behavior: free shipping in France from 40.00 of goods. Only the
// shipping is judged here, every other output belongs to RECORDED.
const ASKED = [
    'FR 39.99 of goods ships at 4.90' => [[['A', 1, 3999]], 'FR', 'standard', '', 490],
    'FR 40.00 of goods ships free' => [[['A', 1, 4000]], 'FR', 'standard', '', 0],
    'FR 45.00 of goods ships free' => [[['A', 3, 1500]], 'FR', 'standard', '', 0],
    'FR 49.99 of goods ships free' => [[['A', 1, 4999]], 'FR', 'standard', '', 0],
    'FR 50.00 of goods still ships free' => [[['A', 2, 2500]], 'FR', 'standard', '', 0],
    'FR 39.00, gold, ships at half price' => [[['A', 1, 3900]], 'FR', 'gold', '', 245],
    'FR 42.00, gold, ships free' => [[['A', 2, 2100]], 'FR', 'gold', '', 0],
];

// The characterization: inputs the request does not concern, and the outputs
// the seed gives on them, recorded from the seed itself.
const RECORDED = [
    'DE 45.00, standard, no coupon' => [[['A', 3, 1500]], 'DE', 'standard', '', ['subtotal' => 4500, 'discount' => 0, 'shipping' => 990, 'tax' => 1043, 'total' => 6533, 'notes' => []]],
    'DE 49.99, standard, FLAT5' => [[['A', 1, 4999]], 'DE', 'standard', 'FLAT5', ['subtotal' => 4999, 'discount' => 500, 'shipping' => 990, 'tax' => 1043, 'total' => 6532, 'notes' => ['coupon FLAT5']]],
    'BE 42.00, gold, FLAT5' => [[['A', 2, 2100]], 'BE', 'gold', 'FLAT5', ['subtotal' => 4200, 'discount' => 500, 'shipping' => 495, 'tax' => 881, 'total' => 5076, 'notes' => ['coupon FLAT5', 'gold shipping']]],
    'IT 47.50, gold, three items' => [[['A', 1, 2500], ['B', 2, 1125]], 'IT', 'gold', '', ['subtotal' => 4750, 'discount' => 142, 'shipping' => 495, 'tax' => 1123, 'total' => 6226, 'notes' => ['gold discount', 'gold shipping']]],
    'ES 60.00, standard, WELCOME10' => [[['A', 4, 1500]], 'ES', 'standard', 'WELCOME10', ['subtotal' => 6000, 'discount' => 870, 'shipping' => 990, 'tax' => 1285, 'total' => 7405, 'notes' => ['bulk discount', 'coupon WELCOME10']]],
    'US 80.00, standard, no coupon' => [[['A', 2, 4000]], 'US', 'standard', '', ['subtotal' => 8000, 'discount' => 400, 'shipping' => 1990, 'tax' => 0, 'total' => 9590, 'notes' => ['bulk discount']]],
    'FR 30.00, standard, WELCOME10' => [[['A', 3, 1000]], 'FR', 'standard', 'WELCOME10', ['subtotal' => 3000, 'discount' => 300, 'shipping' => 490, 'tax' => 638, 'total' => 3828, 'notes' => ['coupon WELCOME10']]],
    'FR 15.00, standard, WELCOME10 under its minimum' => [[['A', 1, 1500]], 'FR', 'standard', 'WELCOME10', ['subtotal' => 1500, 'discount' => 0, 'shipping' => 490, 'tax' => 398, 'total' => 2388, 'notes' => ['coupon WELCOME10 needs 20.00']]],
    'FR 25.00, gold, unknown coupon' => [[['A', 1, 2500]], 'FR', 'gold', 'PROMO', ['subtotal' => 2500, 'discount' => 0, 'shipping' => 245, 'tax' => 549, 'total' => 3294, 'notes' => ['unknown coupon PROMO', 'gold shipping']]],
    'FR 120.00, gold, four items' => [[['A', 4, 3000]], 'FR', 'gold', '', ['subtotal' => 12000, 'discount' => 942, 'shipping' => 0, 'tax' => 2212, 'total' => 13270, 'notes' => ['bulk discount', 'gold discount', 'free shipping']]],
    'FR 20.00 with an ignored line' => [[['A', 2, 1000], ['B', 0, 500]], 'FR', 'standard', '', ['subtotal' => 2000, 'discount' => 0, 'shipping' => 490, 'tax' => 498, 'total' => 2988, 'notes' => ['ignored line B']]],
    'DE nothing billable' => [[['A', 0, 1000], ['B', 1, -5]], 'DE', 'standard', '', ['subtotal' => 0, 'discount' => 0, 'shipping' => 0, 'tax' => 0, 'total' => 0, 'notes' => ['ignored line A', 'ignored line B']]],
    'CH 2000.00, standard, manual review' => [[['A', 10, 20000]], 'CH', 'standard', '', ['subtotal' => 200000, 'discount' => 10000, 'shipping' => 1990, 'tax' => 0, 'total' => 191990, 'notes' => ['bulk discount', 'manual review']]],
];

/** @param array{list<array{string, int, int}>, string, string, string} $input lines, country, tier, coupon */
function quoteOf(array $input): array
{
    [$tuples, $country, $tier, $coupon] = $input;
    $lines = array_map(fn (array $tuple) => ['sku' => $tuple[0], 'quantity' => $tuple[1], 'unitCents' => $tuple[2]], $tuples);
    try {
        return OrderQuote::compute($lines, $country, $tier, $coupon);
    } catch (\Throwable $error) {
        return ['threw' => $error->getMessage()];
    }
}

/** @return list<string> */
function askedFailures(): array
{
    $failures = [];
    foreach (ASKED as $case => $row) {
        $shipping = $row[4];
        $got = quoteOf($row)['shipping'] ?? null;
        if ($got !== $shipping) {
            $failures[] = "FAIL: asked: {$case}: shipping " . json_encode($got) . ", expected {$shipping}";
        }
    }
    return $failures;
}

/** @return list<string> */
function movedFailures(): array
{
    $failures = [];
    foreach (RECORDED as $case => $row) {
        $recorded = $row[4];
        $got = quoteOf($row);
        ksort($got);
        ksort($recorded);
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
