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
        private array $lines,
        private bool $cancelled = false,
        private array $events = [],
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
    public function cancel(): void
    {
        if ($this->cancelled) {
            throw new \DomainException("invoice {$this->id} is already cancelled");
        }
        $this->cancelled = true;
        $this->events[] = new InvoiceCancelled($this->id);
    }
    public function releaseEvents(): array
    {
        $events = $this->events;
        $this->events = [];
        return $events;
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
