<?php
declare(strict_types=1);
namespace App\Billing\Application;
use App\Billing\Domain\Invoice;
use App\Billing\Domain\InvoiceLine;
use App\Billing\Domain\InvoiceRepository;
use App\Billing\Infrastructure\TaxRates;
use App\Shared\Domain\Clock;
final class IssueInvoice
{
    public function __construct(
        private readonly InvoiceRepository $invoices,
        private readonly Clock $clock,
    ) {
    }
    /** @param list<array{label: string, unit_price_cents: int, quantity: int}> $lines */
    public function __invoke(string $id, string $customer, array $lines, string $country): Invoice
    {
        $invoice = Invoice::issue($id, $customer, $this->clock->now(), TaxRates::percentFor($country));
        foreach ($lines as $line) {
            $invoice->addLine(InvoiceLine::create($line['label'], $line['unit_price_cents'], $line['quantity']));
        }
        $this->invoices->save($invoice);
        return $invoice;
    }
}
