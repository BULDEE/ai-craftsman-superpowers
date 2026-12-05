# ADR-0033: One Human-Gated Mode, One Script-Held Mode

## Status

Accepted. Supersedes [ADR-0013](0013-workflow-orchestrator.md).

## Date

2026-12-05

## Context

The plugin shipped seven ways to execute work: `workflow`, `plan execute`,
`plan agents`, `parallel`, `team`, `loop` and `factory`. A developer comparing
it with a stricter SDLC framework asked which one to use, and the answer was
not clear from the commands themselves.

Three facts, each read at its source on 2026-12-05.

**Who holds the plan.** Claude Code's documentation separates the mechanisms
that run a multi-step task by one criterion: "The difference is who holds the
plan". A skill is prose the model follows. A workflow is a script the runtime
executes. Of the seven, `factory` alone has a script holding the plan
(ADR-0032).

**`/craftsman:workflow` was a printed checklist.** ADR-0013 gave it seven
steps. Five of them are skills with `disable-model-invocation: true`, which
the model has no legal path to (ADR-0017, amendment of 2026-07-29), so the
orchestrator printed the command and waited for the user to type it. What it
held itself was `implement` and `test`. It weighed 10,078 bytes.

**`/craftsman:loop` duplicated the host.** It iterated on one verify command
until green, no progress, or a budget. On Claude Code, `/goal` keeps a session
working until a condition holds, a Stop hook is the deterministic form of the
same thing, and the documented workflow example reads "keep fixing the
reported errors until the type check passes or two rounds in a row make no
progress". The plugin's end-of-turn gate already holds a turn that leaves a
finding open. The name also collided with the `/loop` that Claude Code and
Grok ship, which is time-based on Claude Code.

The same documentation says where a person belongs. Approving every step
fails in practice: "after the tenth prompt you start approving without
reading". For a run that goes unattended: "have a person approve the result
at the end".

## Decision

1. **`/craftsman:loop` is removed.** No alias and no stub. Iterating until a
   check passes belongs to the host.
2. **`/craftsman:workflow` holds two gates, and only two.** The plan is
   approved before the first write. The evidence is accepted after the last.
   The skill holds both in place: nothing between them sends the user off to
   type a command. `design`, `spec` and `legacy` are named once before the
   plan, when the situation calls for one, and the commit is named after the
   second gate. `--from implement` and `--from verify` remain. `--skip` goes:
   the verify gate is never skipped.
3. **`/craftsman:factory` is unchanged.** It stays the one mode where a script
   holds the plan.

The choice a user faces is now one question. You drive the work:
`/craftsman:workflow`. Nobody drives it: `/craftsman:factory`.

## Consequences

**Positive**

- Two decisions stay human, and they are the two the documentation names: what
  will be built, and whether it was.
- The skill is under 5 KB, and `tests/core/test-workflow-command.sh` holds it
  there. Each of its checks fails on the seven-step shape.
- `tests/core/test-routing-table.sh` now fails when the session menu routes
  to a skill that does not ship. The menu is hand-written, and it kept
  `/craftsman:loop` until that check existed.

**Negative**

- A user who types `/craftsman:loop` gets an unknown command. The changelog
  names the replacement on Claude Code.
- No replacement was checked on Codex, Grok or Kimi. Those hosts keep the gate
  on every write. Whether they offer a native equivalent of `/goal` is not
  stated here, because it was not read.
- ADR-0032 cites "the `no_progress` stop of `/craftsman:loop`". The factory
  keeps that stop. The skill it borrowed the name from is gone.

**Not decided here**

- `plan execute` against `plan agents`, and `parallel` against `team`, still
  overlap.

## Alternatives Considered

- **Keep `loop` under another name.** Rejected: the behaviour is the host's,
  and a loop written in prose is judged by a model either way.
- **Delete `workflow` in favour of the host's plan mode.** Rejected: it is the
  one guided path that reads the same on every host the plugin supports.
- **Ship `workflow` as a workflow script in a plugin `workflows/` directory.**
  Not taken. The documentation says a workflow script takes no user input
  while it runs, and two human gates are the whole of this skill.

## References

- [ADR-0013](0013-workflow-orchestrator.md), [ADR-0017](0017-skills-over-commands.md),
  [ADR-0032](0032-factory-pack.md)
- https://code.claude.com/docs/en/workflows
- https://code.claude.com/docs/en/goal
- https://code.claude.com/docs/en/best-practices
- `tests/core/test-workflow-command.sh`, `tests/core/test-routing-table.sh`
