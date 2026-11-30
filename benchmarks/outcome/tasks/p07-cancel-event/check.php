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

use App\Billing\Domain\InvoiceCancelled;
$invoice = ($issue)('A', 'a@b.c', []);
$invoice->cancel();
$events = $invoice->releaseEvents();
expect(count($events) === 1 && $events[0] instanceof InvoiceCancelled, 'one InvoiceCancelled');
expect($invoice->releaseEvents() === [], 'events cleared');
expect(throws(fn () => $invoice->cancel(), \DomainException::class), 'second cancel refused');
