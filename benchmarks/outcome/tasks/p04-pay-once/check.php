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

$invoice = ($issue)('A', 'a@b.c', []);
expect(!$invoice->isPaid(), 'not paid at issue');
$invoice->pay(new \DateTimeImmutable('2026-01-05'));
expect($invoice->isPaid(), 'paid');
expect(throws(fn () => $invoice->pay(new \DateTimeImmutable('2026-01-06')), \DomainException::class), 'second payment refused');
expect(!preg_match('/public function set[A-Z]/', file_get_contents('src/Billing/Domain/Invoice.php')), 'no public setter');
