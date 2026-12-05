# Example: Two Gates Around a New Feature

## Prompt

```
/craftsman:workflow
I need to add a "forgot password" feature with email verification.
```

## Expected Behavior

### Before the plan

One line, once, because the domain is not modelled yet:

```
The reset token has no model yet. /craftsman:design would settle it first.
It is yours to type. Go on without it?
> go on
```

### Gate 1: plan

Claude reads the code the change touches, then writes the plan in place.

```
Goal: a user who forgot their password receives a single-use link and sets
a new one.

Changes:
  - src/Domain/Auth/PasswordResetToken.php (new): value object, single use,
    expires after 30 minutes
  - src/Application/Auth/RequestPasswordReset.php (new): issues the token and
    hands the email to the mailer port
  - src/Application/Auth/ResetPassword.php (new): consumes the token
  - tests/Unit/Auth/PasswordResetTokenTest.php (new), written first

Checks:
  - vendor/bin/phpunit tests/Unit/Auth
  - vendor/bin/phpstan analyse src

Out of scope: rate limiting, the email template.

No file is written before the plan is approved.
approve, change: <what>, or stop?
> change: the token expires after 15 minutes
```

Claude restates the plan with the change and asks again.

```
> approve
```

### Implement

Claude writes the failing test, then the code, in the smallest steps. The
hooks judge every write. Nothing here asks the user to type a command.

### Gate 2: verify

Every check the plan named runs now, after the last write.

```
vendor/bin/phpunit tests/Unit/Auth    exit 0    OK (9 tests, 21 assertions)
vendor/bin/phpstan analyse src        exit 0    [OK] No errors

Not checked: no test sends a real email, the mailer is a stub.

accept, fix: <what>, or stop?
> fix: an expired token must not say whether the account exists
```

Claude returns to Implement, then runs gate 2 again in full.

```
> accept
```

### After gate 2

```
The commit is yours: /craftsman:git commit
```
