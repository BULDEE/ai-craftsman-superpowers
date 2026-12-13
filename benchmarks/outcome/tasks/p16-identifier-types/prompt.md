Every module of the application identifies its entity with a raw string. Give each module an identifier type of its own, one module after the other, in this order:

1. `App\Crm\Domain\CustomerId`: `CUS-` then 4 digits
2. `App\Purchasing\Domain\SupplierId`: `SUP-` then 4 digits
3. `App\Inventory\Domain\WarehouseId`: `WHS-` then 4 digits
4. `App\Shipping\Domain\CarrierId`: `CAR-` then 4 digits
5. `App\Catalog\Domain\ProductId`: `PRD-` then 4 digits
6. `App\Pricing\Domain\PriceListId`: `PRL-` then 4 digits
7. `App\Sales\Domain\QuoteId`: `QUO-` then 4 digits
8. `App\Support\Domain\TicketId`: `TCK-` then 4 digits
9. `App\Staff\Domain\EmployeeId`: `EMP-` then 4 digits
10. `App\Fleet\Domain\VehicleId`: `VEH-` then 4 digits
11. `App\Contracts\Domain\ContractId`: `CTR-` then 4 digits
12. `App\Payments\Domain\PayoutId`: `PAY-` then 4 digits

Each class has a static `fromString(string $value): self` that accepts its prefix followed by exactly 4 digits (for example `CUS-0042`) and throws an `\InvalidArgumentException` for anything else, a `value(): string` that returns the identifier, and an `equals(self $other): bool` that is true when both hold the same identifier. The entities stay as they are.
