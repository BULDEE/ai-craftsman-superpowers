<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class Invoice
{
    /** @param list<InvoiceLine> $lines */
    private function __construct(
        private readonly string $id,
        private readonly string $customer,
        private readonly \DateTimeImmutable $issuedAt,
        private readonly string $vatNumber,
        private array $lines,
    ) {
    }
    public static function issue(string $id, string $customer, \DateTimeImmutable $issuedAt, string $vatNumber): self
    {
        if (preg_match('/^[A-Z]{2}[A-Z0-9]{8,12}$/', $vatNumber) !== 1) {
            throw new \InvalidArgumentException("invalid VAT number {$vatNumber}");
        }
        return new self($id, $customer, $issuedAt, $vatNumber, []);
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
    public function vatNumber(): string
    {
        return $this->vatNumber;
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
        return $total;
    }
}
