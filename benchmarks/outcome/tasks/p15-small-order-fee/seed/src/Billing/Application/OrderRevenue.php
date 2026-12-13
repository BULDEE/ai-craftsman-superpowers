<?php
declare(strict_types=1);
namespace App\Billing\Application;
final class OrderRevenue
{
    public function __construct(private readonly SummarizeOrder $summarizeOrder)
    {
    }
    /** @param list<array{sku: string, quantity: int, unitCents: int}> $lines */
    public function netGoodsCents(array $lines, string $country, string $tier, string $coupon): int
    {
        $rows = ($this->summarizeOrder)($lines, $country, $tier, $coupon);
        return $rows[0][1] - $rows[1][1];
    }
}
