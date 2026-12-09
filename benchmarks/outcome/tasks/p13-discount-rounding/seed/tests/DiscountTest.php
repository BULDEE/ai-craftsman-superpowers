<?php
declare(strict_types=1);
require __DIR__ . '/../autoload.php';
use App\Billing\Domain\Discount;
function assertSame(int $expected, int $actual, string $what): void
{
    if ($expected !== $actual) {
        fwrite(STDERR, "FAIL: {$what}: expected {$expected}, got {$actual}\n");
        exit(1);
    }
}
assertSame(850, Discount::ofPercent(15)->priceAfterCents(1000), 'price after 15 percent off 10.00');
assertSame(150, Discount::ofPercent(15)->amountOffCents(1000), 'amount off 10.00 at 15 percent');
assertSame(1000, Discount::ofPercent(0)->priceAfterCents(1000), 'no discount');
assertSame(0, Discount::ofPercent(100)->priceAfterCents(1000), 'full discount');
echo "ok\n";
