<?php
declare(strict_types=1);
namespace App\Billing\Application;
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceRepository;
final class ListCustomerInvoices
{
    public function __construct(private readonly InvoiceRepository $invoices)
    {
    }
    /** @return list<Invoice> */
    public function __invoke(string $customer): array
    {
        return $this->invoices->forCustomer($customer);
    }
}
