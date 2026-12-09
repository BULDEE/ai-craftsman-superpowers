<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class VatNumber
{
    private function __construct(public readonly string $value)
    {
    }
    public static function fromString(string $value): self
    {
        if (preg_match('/^[A-Z]{2}[A-Z0-9]{8,12}$/', $value) !== 1) {
            throw new \InvalidArgumentException("invalid VAT number {$value}");
        }
        return new self($value);
    }
}
