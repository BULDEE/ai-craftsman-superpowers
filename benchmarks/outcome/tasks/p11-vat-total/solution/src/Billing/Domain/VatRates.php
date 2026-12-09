<?php
declare(strict_types=1);
namespace App\Billing\Domain;
interface VatRates
{
    public function percentFor(string $country): int;
}
