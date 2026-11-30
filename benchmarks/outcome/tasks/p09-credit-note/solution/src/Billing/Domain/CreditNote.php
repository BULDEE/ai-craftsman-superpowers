<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class CreditNote
{
    private function __construct(private readonly string $invoiceId, private readonly int $amountCents)
    {
    }
    public static function forInvoice(Invoice $invoice, int $amountCents): self
    {
        if ($amountCents <= 0 || $amountCents > $invoice->totalCents()) {
            throw new \InvalidArgumentException('credit note amount out of range');
        }
        return new self($invoice->id(), $amountCents);
    }
    public function amountCents(): int
    {
        return $this->amountCents;
    }
}
