<?php
declare(strict_types=1);
namespace App\Billing\Presentation;
use App\Billing\Application\SummarizeOrder;
final class TaxStatement
{
    public function __construct(private readonly SummarizeOrder $summarizeOrder)
    {
    }
    /** @param list<array{sku: string, quantity: int, unitCents: int}> $lines */
    public function line(array $lines, string $country, string $tier, string $coupon): string
    {
        $rows = ($this->summarizeOrder)($lines, $country, $tier, $coupon);
        $tax = array_column($rows, 1, 0)['tax'];
        return sprintf('VAT %s: %d.%02d EUR', strtoupper(trim($country)), intdiv($tax, 100), $tax % 100);
    }
}
