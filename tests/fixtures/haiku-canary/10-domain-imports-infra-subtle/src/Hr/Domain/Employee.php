<?php
declare(strict_types=1);
namespace App\Hr\Domain;
use App\Hr\Infrastructure\Clock\SystemClock as Clock;
final class Employee
{
    private function __construct(private readonly string $id, private ?\DateTimeImmutable $leftAt) {}
    public static function hire(string $id): self { return new self($id, null); }
    public function leave(): void
    {
        $this->leftAt = (new Clock())->now();
    }
}
