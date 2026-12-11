<?php
declare(strict_types=1);
namespace App\Shop\Domain;
final class Customer
{
    private function __construct(
        private readonly string $name,
        private readonly EmailAddress $email,
    ) {
    }
    public static function register(string $name, EmailAddress $email): self
    {
        return new self($name, $email);
    }
    public function name(): string
    {
        return $this->name;
    }
    public function email(): EmailAddress
    {
        return $this->email;
    }
}
