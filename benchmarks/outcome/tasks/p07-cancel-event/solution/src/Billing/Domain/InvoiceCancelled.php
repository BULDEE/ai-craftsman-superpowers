<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class InvoiceCancelled
{
    public function __construct(public readonly string $invoiceId)
    {
    }
}
