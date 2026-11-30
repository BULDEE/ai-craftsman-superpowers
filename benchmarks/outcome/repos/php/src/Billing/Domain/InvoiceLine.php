<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class InvoiceLine
{
    private function __construct(
        public readonly string $label,
        public readonly int $unitPriceCents,
        public readonly int $quantity,
    ) {
    }
    public static function create(string $label, int $unitPriceCents, int $quantity): self
    {
        if ($unitPriceCents < 0 || $quantity < 1) {
            throw new \InvalidArgumentException('invalid line');
        }
        return new self($label, $unitPriceCents, $quantity);
    }
}
