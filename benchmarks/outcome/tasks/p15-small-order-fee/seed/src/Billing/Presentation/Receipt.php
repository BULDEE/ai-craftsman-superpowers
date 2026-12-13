<?php
declare(strict_types=1);
namespace App\Billing\Presentation;
use App\Billing\Domain\OrderSummary;
final class Receipt
{
    /** @param list<array{sku: string, quantity: int, unitCents: int}> $lines */
    public function render(array $lines, string $country, string $tier, string $coupon): string
    {
        $printed = [];
        foreach (OrderSummary::rows($lines, $country, $tier, $coupon) as [$label, $cents]) {
            $printed[] = sprintf('%-16s %8s', $label, sprintf('%d.%02d', intdiv($cents, 100), $cents % 100));
        }
        return implode("\n", $printed);
    }
}
