<?php
declare(strict_types=1);
namespace App\Billing\Presentation;
use App\Billing\Application\IssueInvoice;
final class InvoiceController
{
    public function __construct(private readonly IssueInvoice $issueInvoice)
    {
    }
    /** @param array{id: string, customer: string, lines: list<array{label: string, unit_price_cents: int, quantity: int}>} $request */
    public function issue(array $request): array
    {
        $invoice = ($this->issueInvoice)($request['id'], $request['customer'], $request['lines']);
        return ['id' => $invoice->id(), 'total_cents' => $invoice->totalCents()];
    }
}
