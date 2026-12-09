<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class Discount
{
    private function __construct(private readonly int $percent)
    {
    }
    public static function ofPercent(int $percent): self
    {
        if ($percent < 0 || $percent > 100) {
            throw new \InvalidArgumentException("invalid discount {$percent}");
        }
        return new self($percent);
    }
    public function priceAfterCents(int $priceCents): int
    {
        return intdiv($priceCents * (100 - $this->percent) + 50, 100);
    }
    public function amountOffCents(int $priceCents): int
    {
        return intdiv($priceCents * $this->percent + 50, 100);
    }
}
