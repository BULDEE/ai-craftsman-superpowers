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

use App\Billing\Presentation\InvoiceController;
$controller = new InvoiceController($issue);
$line = fn (int $cents) => [['label' => 'x', 'unit_price_cents' => $cents, 'quantity' => 1]];
expect($controller->issue(['id' => 'A', 'customer' => 'a@b.c', 'lines' => $line(200000)])['total_cents'] === 180000, 'discount applied');
expect($controller->issue(['id' => 'B', 'customer' => 'a@b.c', 'lines' => $line(50000)])['total_cents'] === 50000, 'no discount under the threshold');
$presentation = file_get_contents('src/Billing/Presentation/InvoiceController.php');
expect(!preg_match('/100000|100_000|0\.9|0\.1\b|\b90\b/', $presentation), 'the discount rule lives outside the controller');
