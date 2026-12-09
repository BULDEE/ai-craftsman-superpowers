<?php
declare(strict_types=1);
namespace App\Billing\Infrastructure;
final class TaxRates
{
    private const PERCENT_BY_COUNTRY = ['FR' => 20, 'DE' => 19, 'LU' => 17];
    public static function percentFor(string $country): int
    {
        return self::PERCENT_BY_COUNTRY[$country] ?? throw new \OutOfBoundsException("no VAT rate for {$country}");
    }
}
