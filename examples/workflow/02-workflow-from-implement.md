# Example: Workflow Starting from Implement

## Prompt

```
/craftsman:workflow --from implement
The caching layer is specified in docs/specs/cache.md. Ready to code.
```

## Context

- A plan is already agreed: the spec was written in a previous session
- The same path takes over a factory job by hand, from the job's worktree:
  its spec is already written

## Expected Behavior

### The plan, restated

Gate 1 is not held again, but the plan the work answers to is stated in five
lines, so gate 2 has checks to run.

```
Plan (from docs/specs/cache.md):
  Goal: product lookups are served from the cache for 60 seconds.
  Changes: src/Infrastructure/Cache/ProductCache.php, its test.
  Checks: vendor/bin/phpunit tests/Integration/Cache
  Out of scope: cache invalidation on product update.
Implementing.
```

### Implement

Claude writes the test, then the code. The hooks judge every write.

### Gate 2: verify

```
vendor/bin/phpunit tests/Integration/Cache    exit 0    OK (4 tests, 9 assertions)

Not checked: behaviour when the cache server is down.

accept, fix: <what>, or stop?
> accept
```

### After gate 2

```
The commit is yours: /craftsman:git commit
```
