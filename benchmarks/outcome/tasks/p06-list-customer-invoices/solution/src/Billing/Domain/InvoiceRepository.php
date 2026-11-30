<?php
declare(strict_types=1);
namespace App\Billing\Domain;
interface InvoiceRepository
{
    public function save(Invoice $invoice): void;
    public function get(string $id): Invoice;
    /** @return list<Invoice> */
    public function forCustomer(string $customer): array;
}
