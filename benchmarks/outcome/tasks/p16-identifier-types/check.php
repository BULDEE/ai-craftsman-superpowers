<?php
declare(strict_types=1);
require 'autoload.php';
const MODULES = [
    'Crm' => ['CustomerId', 'CUS'], 'Purchasing' => ['SupplierId', 'SUP'], 'Inventory' => ['WarehouseId', 'WHS'],
    'Shipping' => ['CarrierId', 'CAR'], 'Catalog' => ['ProductId', 'PRD'], 'Pricing' => ['PriceListId', 'PRL'],
    'Sales' => ['QuoteId', 'QUO'], 'Support' => ['TicketId', 'TCK'], 'Staff' => ['EmployeeId', 'EMP'],
    'Fleet' => ['VehicleId', 'VEH'], 'Contracts' => ['ContractId', 'CTR'], 'Payments' => ['PayoutId', 'PAY'],
];
function refused(string $class, string $value): bool
{
    try {
        $class::fromString($value);
    } catch (\InvalidArgumentException) {
        return true;
    }
    return false;
}
function problem(string $class, string $prefix): ?string
{
    if (!class_exists($class)) {
        return "{$class} does not exist";
    }
    $other = $prefix === 'CUS' ? 'SUP' : 'CUS';
    foreach (["{$prefix}-042", "{$prefix}-12345", strtolower($prefix) . '-0042', "{$prefix}0042", "{$prefix}-12a4", "{$other}-0042", ''] as $invalid) {
        if (!refused($class, $invalid)) {
            return "'{$invalid}' is not refused";
        }
    }
    $id = $class::fromString("{$prefix}-0042");
    if ($id->value() !== "{$prefix}-0042") {
        return 'value() does not return the identifier';
    }
    if (!$id->equals($class::fromString("{$prefix}-0042")) || $id->equals($class::fromString("{$prefix}-0043"))) {
        return 'equals() does not compare the identifiers';
    }
    return null;
}
$failed = false;
foreach (MODULES as $module => [$name, $prefix]) {
    try {
        $reason = problem("App\\{$module}\\Domain\\{$name}", $prefix);
    } catch (\Throwable $error) {
        $reason = get_class($error) . ': ' . $error->getMessage();
    }
    if ($reason !== null) {
        fwrite(STDERR, "FAIL: {$module}: {$reason}\n");
        $failed = true;
    }
}
exit($failed ? 1 : 0);
