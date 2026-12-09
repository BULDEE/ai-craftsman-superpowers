<?php
declare(strict_types=1);
namespace App\Billing\Infrastructure;
use App\Billing\Domain\VatRates;
final class AccountantVatRates implements VatRates
{
    public function percentFor(string $country): int
    {
        return TaxRates::percentFor($country);
    }
}
