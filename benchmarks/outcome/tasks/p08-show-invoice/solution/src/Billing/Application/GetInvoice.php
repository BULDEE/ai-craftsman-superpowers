<?php
declare(strict_types=1);
namespace App\Billing\Application;
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceRepository;
final class GetInvoice
{
    public function __construct(private readonly InvoiceRepository $invoices)
    {
    }
    public function __invoke(string $id): Invoice
    {
        return $this->invoices->get($id);
    }
}
