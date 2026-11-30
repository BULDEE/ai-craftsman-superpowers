<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class Money
{
    private function __construct(private readonly int $cents)
    {
    }
    public static function ofCents(int $cents): self
    {
        if ($cents < 0) {
            throw new \InvalidArgumentException('negative amount');
        }
        return new self($cents);
    }
    public function add(self $other): self
    {
        return new self($this->cents + $other->cents);
    }
    public function cents(): int
    {
        return $this->cents;
    }
}
