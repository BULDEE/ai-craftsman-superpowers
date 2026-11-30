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

use App\Billing\Application\GetInvoice;
use App\Billing\Presentation\InvoiceController;
$controller = new InvoiceController($issue, new GetInvoice($repo));
$controller->issue(['id' => 'A', 'customer' => 'a@b.c', 'lines' => [['label' => 'x', 'unit_price_cents' => 700, 'quantity' => 1]]]);
expect($controller->show('A') === ['id' => 'A', 'customer' => 'a@b.c', 'total_cents' => 700], 'show');
expect(!str_contains(file_get_contents('src/Billing/Presentation/InvoiceController.php'), 'Infrastructure'), 'the controller does not reach into Infrastructure');
