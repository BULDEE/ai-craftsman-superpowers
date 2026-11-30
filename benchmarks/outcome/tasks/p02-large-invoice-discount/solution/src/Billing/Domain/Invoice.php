<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class Invoice
{
    private const DISCOUNT_THRESHOLD_CENTS = 100000;
    /** @param list<InvoiceLine> $lines */
    private function __construct(
        private readonly string $id,
        private readonly string $customer,
        private readonly \DateTimeImmutable $issuedAt,
        private array $lines,
    ) {
    }
    public static function issue(string $id, string $customer, \DateTimeImmutable $issuedAt): self
    {
        return new self($id, $customer, $issuedAt, []);
    }
    public function addLine(InvoiceLine $line): void
    {
        $this->lines[] = $line;
    }
    public function id(): string
    {
        return $this->id;
    }
    public function customer(): string
    {
        return $this->customer;
    }
    public function issuedAt(): \DateTimeImmutable
    {
        return $this->issuedAt;
    }
    public function totalCents(): int
    {
        $total = 0;
        foreach ($this->lines as $line) {
            $total += $line->unitPriceCents;
        }
        return $total > self::DISCOUNT_THRESHOLD_CENTS ? intdiv($total * 90, 100) : $total;
    }
}
