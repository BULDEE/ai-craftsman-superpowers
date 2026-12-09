<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Domain\Discount;
function expect(bool $condition, string $what): void { if (!$condition) { fwrite(STDERR, "FAIL: {$what}\n"); exit(1); } }
$fifteen = Discount::ofPercent(15);

expect($fifteen->priceAfterCents(995) === 846, 'price after: 845.75 rounds up to 846');
expect($fifteen->priceAfterCents(999) === 849, 'price after: 849.15 rounds down to 849');
expect($fifteen->priceAfterCents(1000) === 850, 'price after: exact 850 unchanged');
expect($fifteen->amountOffCents(999) === 150, 'amount off: 149.85 rounds up to 150');
expect($fifteen->amountOffCents(995) === 149, 'amount off: 149.25 rounds down to 149');
expect(Discount::ofPercent(33)->amountOffCents(1001) === 330, 'amount off: 330.33 rounds down to 330');
expect(Discount::ofPercent(33)->priceAfterCents(1001) === 671, 'price after: 670.67 rounds up to 671');
