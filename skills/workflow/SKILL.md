---
name: workflow
model: sonnet
description: "Two human gates around one piece of work: you approve the plan before any file is written, and you accept the evidence before anything is called done. Use when you drive a feature or a complex fix yourself and want both decisions to stay yours."
effort: medium
disable-model-invocation: true
---

# /craftsman:workflow - Two Gates Around One Piece of Work

## Outcome Contract

- **Outcome**: one piece of work carried from an approved plan to accepted evidence.
- **Done when**: the plan was approved before the first write, every check the plan named ran after the last write, and the user answered gate 2 on that output.
- **Evidence**: the approved plan, and each check's command, exit code and decisive lines.

```
plan gate → implement → verify gate
```

Two gates, because those are the two decisions a person must own: what will be
built, and whether it was. Everything between them runs here, in place: no
step sends you off to type another command. The hooks judge every write, so
this skill adds no check of its own.

## Modes

| Command | Effect |
|---------|--------|
| `/craftsman:workflow <what to build>` | Both gates |
| `/craftsman:workflow --from implement` | A plan is already agreed (yours, a spec, a factory job): restate it in five lines, then implement and hold gate 2 |
| `/craftsman:workflow --from verify` | The code is written: gate 2 only |

Text with no flag is the brief. No brief: ask for it, never invent one.

## Before the plan

These commands are yours to type, and only when the situation calls for one.
Name the one that fits, once, then go on if the user declines.

| Situation | Hands off to |
|-----------|--------------|
| The domain is not modelled yet | `/craftsman:design` |
| The behaviour should be specified test-first | `/craftsman:spec` |
| The code is inherited and untested | `/craftsman:legacy audit` |

## Process

### Gate 1: plan

Read the code the change touches and its callers. Then write the plan here:

- **Goal**: one sentence, in outcome form.
- **Changes**: each file, and what changes in it.
- **Checks**: the commands whose exit code will prove it (tests, the project's gate).
- **Out of scope**: what this work will not touch.

Then stop. No file is written before the plan is approved. The user answers
`approve`, `change: <what>` or `stop`. A change gives a new plan and the same
question.

### Implement

Smallest steps, tests first where the plan names a test. When the work splits
into 2+ independent tracks, propose `/craftsman:team` and start it once the
user agrees.

**Invokes:** `/craftsman:team` (model-invocable).

A plan that turns out wrong goes back to gate 1 with what was learned. Never
re-plan silently: the approval covered the plan the user read.

### Gate 2: verify

Run every check the plan named, now, after the last write. For tests that
remain to be written or judged, use `/craftsman:test`.

**Invokes:** `/craftsman:test` (model-invocable).

Report, per check: the command, its exit code, the decisive lines of output.
Then one line: `Not checked: <what did not run>`. A check that did not run
this turn proves nothing, whatever an earlier run said.

Then stop. The user answers `accept`, `fix: <what>` or `stop`. A fix returns
to Implement, and gate 2 runs again in full.

## After gate 2

The commit is the user's: `/craftsman:git commit`. Name it, do not run it.

## What this skill is not

- **A loop.** Iterating until a check passes belongs to the host (`/goal` on
  Claude Code), and this plugin's end-of-turn gate already holds a turn that
  leaves a finding open.
- **A queue.** Issues carried to reviewed pull requests with no one driving:
  `/craftsman:factory`.

## Bias Protection

**Acceleration:** "skip the plan, just code" → `--from implement` exists for a
plan that is already agreed, not for a plan nobody wrote.

**Scope creep:** an idea found mid-work goes under "Out of scope" for next
time. The approved plan is the scope.

**Comprehension debt:** gate 2 is read, not clicked through. Evidence the user
did not read is a claim.
