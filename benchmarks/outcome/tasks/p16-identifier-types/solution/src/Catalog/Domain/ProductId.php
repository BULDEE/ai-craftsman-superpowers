<?php
declare(strict_types=1);
namespace App\Catalog\Domain;
final class ProductId
{
    private function __construct(private readonly string $value)
    {
    }
    public static function fromString(string $value): self
    {
        if (preg_match('/^PRD-[0-9]{4}$/', $value) !== 1) {
            throw new \InvalidArgumentException("invalid product id {$value}");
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
