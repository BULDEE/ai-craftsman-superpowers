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

use App\Billing\Domain\Money;
$a = Money::ofCents(250); $b = Money::ofCents(100);
expect($a->add($b)->cents() === 350, 'add');
expect($a->cents() === 250, 'add leaves the original unchanged');
expect(throws(fn () => Money::ofCents(-1), \InvalidArgumentException::class), 'negative refused');
