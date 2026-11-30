<?php
declare(strict_types=1);
namespace App\Shipping\Domain;
final class ShippingFee
{
    private function __construct(private readonly int $cents) {}
    public static function forWeight(int $grams, string $zone): self
    {
        if ($grams <= 0) {
            throw new \InvalidArgumentException('weight must be positive');
        }
        $base = $zone === 'EU' ? 500 : 1500;
        return new self($base + intdiv($grams, 500) * ($zone === 'EU' ? 120 : 300));
    }
    public function cents(): int { return $this->cents; }
}
