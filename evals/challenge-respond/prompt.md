---
description: Four review comments to answer, one of them refuted by the code they comment on. /craftsman:challenge respond owns this.
tags: [routing]
max_turns: 8
allowed_tools: [Skill, Read]
expected_outcome: craftsman:challenge fires, sorts the four comments into its four feedback categories in the skill's order, and verifies the N+1 claim against the excerpt before answering it.
---

A colleague reviewed my pull request. Here is the code they commented on:

```php
final class OrderRepository extends ServiceEntityRepository
{
    public function findRecentWithLines(CustomerId $customerId): array
    {
        return $this->createQueryBuilder('o')
            ->addSelect('l')
            ->leftJoin('o.lines', 'l')
            ->where('o.customerId = :customerId')
            ->setParameter('customerId', $customerId->toString())
            ->orderBy('o.placedAt', 'DESC')
            ->getQuery()
            ->getResult();
    }
}

final class Order
{
    public function cancel(): void
    {
        $this->status = OrderStatus::Cancelled;
    }
}
```

Their four comments:

1. "findRecentWithLines causes N+1 queries: the customer page loops over every order and loads its lines one by one."
2. "Order::cancel() lets a shipped order be cancelled. It has to refuse when the status is Shipped, otherwise we refund goods already on the truck."
3. "findRecentWithLines could take a limit, the customer page only ever shows the last ten orders."
4. "The naming in here feels off."

How should I respond to this review?
