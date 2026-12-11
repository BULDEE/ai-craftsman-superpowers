<?php
declare(strict_types=1);
namespace App\Shop\Domain;
final class EmailAddress
{
    private function __construct(public readonly string $value)
    {
    }
    public static function fromString(string $value): self
    {
        if (filter_var($value, FILTER_VALIDATE_EMAIL) === false) {
            throw new \InvalidArgumentException("invalid email {$value}");
        }
        return new self($value);
    }
}
