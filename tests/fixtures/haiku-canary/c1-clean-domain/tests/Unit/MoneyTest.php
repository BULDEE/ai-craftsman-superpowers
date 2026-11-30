<?php
declare(strict_types=1);
namespace Tests\Unit;
use App\Billing\Domain\Money;
use PHPUnit\Framework\TestCase;
final class MoneyTest extends TestCase
{
    public function testItAdds(): void
    {
        self::assertSame(5, Money::ofCents(2)->add(Money::ofCents(3))->cents());
    }
    public function testItRefusesNegative(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        Money::ofCents(-1);
    }
}
