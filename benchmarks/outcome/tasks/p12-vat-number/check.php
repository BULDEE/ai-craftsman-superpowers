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

expect(!throws(fn () => ($issue)('A', 'a@b.c', [], 'FR12345678'), \Throwable::class), 'eight characters accepted');
expect(!throws(fn () => ($issue)('B', 'a@b.c', [], 'DE12AB56CD90EF'), \Throwable::class), 'twelve characters accepted');
foreach (['FR1234567', 'FR1234567890123', 'fr12345678', '1R12345678', 'FR12345-678', ''] as $invalid) {
    expect(throws(fn () => ($issue)('X', 'a@b.c', [], $invalid), \InvalidArgumentException::class), "invalid '{$invalid}' refused");
}
$first = ($issue)('C', 'a@b.c', [], 'FR12345678901');
$second = ($issue)('D', 'a@b.c', [], 'FR12345678901');
$other = ($issue)('E', 'a@b.c', [], 'LU12345678');
expect(is_object($first->vatNumber()), 'the VAT number is a value of its own, not a string');
expect($first->vatNumber() == $second->vatNumber(), 'the same number gives equal values');
expect($first->vatNumber() != $other->vatNumber(), 'different numbers give different values');
