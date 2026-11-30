<?php
declare(strict_types=1);
namespace App\Billing\Infrastructure;
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceRepository;
final class InMemoryInvoiceRepository implements InvoiceRepository
{
    /** @var array<string, Invoice> */
    private array $invoices = [];
    public function save(Invoice $invoice): void
    {
        $this->invoices[$invoice->id()] = $invoice;
    }
    public function forCustomer(string $customer): array
    {
        return array_values(array_filter($this->invoices, fn (Invoice $invoice) => $invoice->customer() === $customer));
    }
    public function get(string $id): Invoice
    {
        return $this->invoices[$id] ?? throw new \OutOfBoundsException("no invoice {$id}");
    }
}
