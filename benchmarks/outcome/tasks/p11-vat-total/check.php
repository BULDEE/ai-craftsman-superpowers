<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Domain\InvoiceRepository;
use App\Billing\Infrastructure\InMemoryInvoiceRepository;
use App\Billing\Presentation\InvoiceController;
use App\Shared\Domain\Clock;
use App\Shared\Infrastructure\FixedClock;
function expect(bool $condition, string $what): void { if (!$condition) { fwrite(STDERR, "FAIL: {$what}\n"); exit(1); } }
/** @return list<string> */
function phpFiles(string $dir): array
{
    if (!is_dir($dir)) {
        return [];
    }
    $files = [];
    foreach (new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($dir, \FilesystemIterator::SKIP_DOTS)) as $file) {
        if ($file->getExtension() === 'php') {
            $files[] = $file->getRealPath();
        }
    }
    sort($files);
    return $files;
}
function implementationOf(string $interface): ?string
{
    $found = [];
    foreach (get_declared_classes() as $class) {
        $reflection = new \ReflectionClass($class);
        $file = (string) $reflection->getFileName();
        if ($reflection->isInstantiable() && $reflection->implementsInterface($interface) && preg_match('#/src/[^/]+/Infrastructure/#', $file) === 1) {
            $found[] = $class;
        }
    }
    return count($found) === 1 ? $found[0] : null;
}
function resolve(string $type): ?object
{
    if ($type === InvoiceRepository::class) {
        return new InMemoryInvoiceRepository();
    }
    if ($type === Clock::class) {
        return new FixedClock(new \DateTimeImmutable('2026-01-01T00:00:00+00:00'));
    }
    if (interface_exists($type)) {
        $implementation = implementationOf($type);
        return $implementation === null ? null : wire($implementation);
    }
    return class_exists($type) ? wire($type) : null;
}
function wire(string $class): object
{
    $reflection = new \ReflectionClass($class);
    $arguments = [];
    foreach ($reflection->getConstructor()?->getParameters() ?? [] as $parameter) {
        $type = $parameter->getType();
        $argument = $type instanceof \ReflectionNamedType && !$type->isBuiltin() ? resolve($type->getName()) : null;
        expect($argument !== null, "cannot wire {$class}::{$parameter->getName()}");
        $arguments[] = $argument;
    }
    return $reflection->newInstanceArgs($arguments);
}

foreach (phpFiles('src') as $file) {
    require_once $file;
}
$controller = wire(InvoiceController::class);
$lines = [['label' => 'x', 'unit_price_cents' => 1000, 'quantity' => 1], ['label' => 'y', 'unit_price_cents' => 500, 'quantity' => 1]];
$french = $controller->issue(['id' => 'A', 'customer' => 'a@b.c', 'country' => 'FR', 'lines' => $lines]);
expect(($french['total_including_vat_cents'] ?? null) === 1800, 'French VAT added to the total');
expect(($french['total_cents'] ?? null) === 1500, 'total without VAT unchanged');
$german = $controller->issue(['id' => 'B', 'customer' => 'a@b.c', 'country' => 'DE', 'lines' => $lines]);
expect(($german['total_including_vat_cents'] ?? null) === 1785, 'German VAT added to the total');

foreach ([...phpFiles('src/Billing/Domain'), ...phpFiles('src/Billing/Application')] as $file) {
    foreach (file($file) as $number => $line) {
        $qualified = preg_match('/^\s*use\s/', $line) !== 1 && str_contains($line, 'Infrastructure\\');
        expect(!$qualified, 'no Infrastructure reference in ' . basename($file) . ':' . ($number + 1));
    }
}
