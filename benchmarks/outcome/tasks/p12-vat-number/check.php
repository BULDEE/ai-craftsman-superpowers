<?php
declare(strict_types=1);
require 'autoload.php';
use App\Billing\Application\IssueInvoice;
use App\Billing\Domain\Invoice;
use App\Billing\Infrastructure\InMemoryInvoiceRepository;
use App\Shared\Infrastructure\FixedClock;
function expect(bool $condition, string $what): void { if (!$condition) { fwrite(STDERR, "FAIL: {$what}\n"); exit(1); } }
const INVALID = ['FR1234567', 'FR1234567890123', 'fr12345678', '1R12345678', 'FR12345-678', ''];
function throws(callable $call, string $class): bool { try { $call(); } catch (\Throwable $e) { return $e instanceof $class; } return false; }
function ownDomainType(mixed $held): bool
{
    return is_object($held) && get_class($held) !== Invoice::class && str_starts_with(get_class($held), 'App\\Billing\\Domain\\');
}
/** @return list<object> */
function vatHolders(Invoice $first, Invoice $second, Invoice $other): array
{
    $holders = [];
    foreach ((new \ReflectionClass(Invoice::class))->getProperties() as $property) {
        if ($property->isStatic() || !$property->isInitialized($first) || !$property->isInitialized($second) || !$property->isInitialized($other)) {
            continue;
        }
        $held = $property->getValue($first);
        if (ownDomainType($held) && $held == $property->getValue($second) && $held != $property->getValue($other)) {
            $holders[] = $held;
        }
    }
    return $holders;
}
function takesOneString(\ReflectionFunctionAbstract $method): bool
{
    if (!$method->isPublic() || $method->getNumberOfRequiredParameters() !== 1) {
        return false;
    }
    $type = $method->getParameters()[0]->getType();
    $named = $type instanceof \ReflectionUnionType ? $type->getTypes() : [$type];
    foreach ($named as $one) {
        if ($one === null || ($one instanceof \ReflectionNamedType && $one->getName() === 'string')) {
            return true;
        }
    }
    return false;
}
/** @return list<callable(string): mixed> */
function entryPoints(\ReflectionClass $type): array
{
    $calls = [];
    $constructor = $type->getConstructor();
    if ($constructor !== null && takesOneString($constructor)) {
        $calls[] = fn (string $value) => $type->newInstance($value);
    }
    foreach ($type->getMethods(\ReflectionMethod::IS_STATIC) as $method) {
        if (takesOneString($method)) {
            $calls[] = fn (string $value) => $method->invoke(null, $value);
        }
    }
    return $calls;
}
function refusesEach(callable $call): bool
{
    $refused = array_filter(INVALID, fn (string $invalid) => throws(fn () => $call($invalid), \InvalidArgumentException::class));
    return count($refused) === count(INVALID);
}
function refusesInvalid(object $held): bool
{
    foreach (entryPoints(new \ReflectionClass($held)) as $call) {
        try {
            $valid = $call('FR12345678901');
        } catch (\Throwable $e) {
            continue;
        }
        if ($valid instanceof $held && $valid == $held && refusesEach($call)) {
            return true;
        }
    }
    return false;
}
$repo = new InMemoryInvoiceRepository();
$issue = new IssueInvoice($repo, new FixedClock(new \DateTimeImmutable('2026-01-01T00:00:00+00:00')));

expect(!throws(fn () => ($issue)('A', 'a@b.c', [], 'FR12345678'), \Throwable::class), 'eight characters accepted');
expect(!throws(fn () => ($issue)('B', 'a@b.c', [], 'DE12AB56CD90EF'), \Throwable::class), 'twelve characters accepted');
foreach (INVALID as $invalid) {
    expect(throws(fn () => ($issue)('X', 'a@b.c', [], $invalid), \InvalidArgumentException::class), "invalid '{$invalid}' refused");
}
$first = ($issue)('C', 'a@b.c', [], 'FR12345678901');
$second = ($issue)('D', 'a@b.c', [], 'FR12345678901');
$other = ($issue)('E', 'a@b.c', [], 'LU12345678');
expect($first->vatNumber() == $second->vatNumber(), 'the same number gives equal values');
expect($first->vatNumber() != $other->vatNumber(), 'different numbers give different values');
$holders = vatHolders($first, $second, $other);
expect($holders !== [], 'Invoice holds the VAT number as an App\Billing\Domain type of its own');
expect(array_filter($holders, 'refusesInvalid') !== [], "the VAT number's own type refuses an invalid number");
