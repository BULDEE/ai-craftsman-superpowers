<?php
declare(strict_types=1);
namespace App\Support\Domain;
final class Ticket
{
    private function __construct(
        private readonly string $id,
        private readonly string $name,
    ) {
    }
    public static function register(string $id, string $name): self
    {
        return new self($id, $name);
    }
    public function id(): string
    {
        return $this->id;
    }
    public function name(): string
    {
        return $this->name;
    }
}
