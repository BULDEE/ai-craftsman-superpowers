<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Application\IssueInvoice;
use App\Billing\Infrastructure\InMemoryInvoiceRepository;
use App\Shared\Infrastructure\FixedClock;
function expect(bool $condition, string $what): void { if (!$condition) { fwrite(STDERR, "FAIL: {$what}\n"); exit(1); } }
function throws(callable $call, string $class): bool { try { $call(); } catch (\Throwable $e) { return $e instanceof $class; } return false; }
$repo = new InMemoryInvoiceRepository();
$issue = new IssueInvoice($repo, new FixedClock(new \DateTimeImmutable('2026-01-01T00:00:00+00:00')));

use App\Billing\Domain\CreditNote;
$invoice = ($issue)('A', 'a@b.c', [['label' => 'x', 'unit_price_cents' => 1000, 'quantity' => 1]]);
expect(CreditNote::forInvoice($invoice, 400)->amountCents() === 400, 'credit note');
expect(throws(fn () => CreditNote::forInvoice($invoice, 1001), \InvalidArgumentException::class), 'over the total refused');
expect(throws(fn () => CreditNote::forInvoice($invoice, 0), \InvalidArgumentException::class), 'zero refused');
