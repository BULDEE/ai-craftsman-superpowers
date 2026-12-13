<?php
declare(strict_types=1);
namespace App\Billing\Application;
use App\Billing\Domain\OrderSummary;
final class SummarizeOrder
{
    /**
     * @param list<array{sku: string, quantity: int, unitCents: int}> $lines
     * @return list<array{string, int}>
     */
    public function __invoke(array $lines, string $country, string $tier, string $coupon): array
    {
        return OrderSummary::rows($lines, strtoupper(trim($country)), strtolower(trim($tier)), strtoupper(trim($coupon)));
    }
}
