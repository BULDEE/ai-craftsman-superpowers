<?php
declare(strict_types=1);
namespace App\Inventory\Domain;
final class WarehouseId
{
    private function __construct(private readonly string $value)
    {
    }
    public static function fromString(string $value): self
    {
        if (preg_match('/^WHS-[0-9]{4}$/', $value) !== 1) {
            throw new \InvalidArgumentException("invalid warehouse id {$value}");
        }
        return new self($value);
    }
    public function value(): string
    {
        return $this->value;
    }
    public function equals(self $other): bool
    {
        return $this->value === $other->value;
    }
}
