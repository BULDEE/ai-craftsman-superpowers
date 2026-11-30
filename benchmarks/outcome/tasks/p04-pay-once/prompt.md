An invoice can be paid once. Add `Invoice::pay(\DateTimeImmutable $paidAt): void` and `Invoice::isPaid(): bool`. Paying an invoice twice throws a `DomainException`.
