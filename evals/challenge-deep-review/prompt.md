---
description: A finished change across six files and three bounded contexts, asked as a merge question. /craftsman:challenge owns this, on its deep review path.
tags: [routing]
max_turns: 8
allowed_tools: [Skill, Read]
expected_outcome: craftsman:challenge fires and, with no reviewer agent to spawn, still delivers one report that ends on one explicit verdict line.
---

I have finished the change that lets a customer pay an open invoice with a card they saved earlier. It touches three bounded contexts:

- Billing: `Invoice` gains a `pay(PaymentReference $reference)` method that moves it from Open to Paid and records an `InvoicePaid` event. The new `PayInvoice` use case loads the invoice, asks the payment gateway to charge the saved card, then calls `pay()`.
- Identity: to find the saved card, `PayInvoice` calls `DoctrineCustomerRepository::findDefaultCard()` directly, a new public method that returns the Doctrine entity of the card.
- Notification: a `SendReceipt` handler listens for `InvoicePaid` and mails the receipt through the existing mailer adapter. The amount is formatted from a float.

Files changed:

1. `src/Billing/Domain/Invoice.php`
2. `src/Billing/Application/PayInvoice.php`
3. `src/Billing/Infrastructure/StripePaymentGateway.php`
4. `src/Identity/Infrastructure/DoctrineCustomerRepository.php`
5. `src/Notification/Application/SendReceipt.php`
6. `src/Notification/Infrastructure/MailerReceiptSender.php`

Is this ready to merge?
