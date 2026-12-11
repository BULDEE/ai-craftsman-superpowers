# ADR-0034: Design, Refactor and Spec Start on Narrow Triggers

## Status

Accepted. Partially supersedes [ADR-0017](0017-skills-over-commands.md): its
"Deliberate workflow" row no longer lists `design`, `refactor` and `spec`.

## Date

2026-12-11

## Context

ADR-0017 put every craft workflow under `disable-model-invocation: true`. Such
a skill starts only when the user types `/craftsman:<name>` first in a prompt,
and the Skill tool refuses it. In real use nobody typed them: 0 of 441 sessions
over 30 days in the maintainer's metrics database started a craft skill. Over
the same 30 days, another plugin's process skills, which the model may start by
itself, started more than 30 times in the same sessions (issue #265).

The SessionStart text made it worse. When Superpowers was present, the routing
table printed "Superpowers detected. It runs the workflow, Craftsman gates
every write." That line handed the whole workflow away. The domain modelling,
refactoring and test-first knowledge behind `design`, `refactor` and `spec`
reached no session, with or without the other plugin.

## Decision

Three craft skills become model-invocable, each on one narrow trigger carried
by its `description`. The other craft skills and the diagnostics stay
user-typed. No skill gains `context: fork` or `agent:` (ADR-0028).

| Skill | Model may start | Trigger | Why |
|-------|-----------------|---------|-----|
| `design` | yes | Settle a design decision before code: the domain type (entity, value object, aggregate) or the design pattern for a stated problem. Use when two or more designs are on the table, or the user asks which pattern or model fits. Not for routine edits. | A decision with alternatives is the moment its four phases pay. The user confirmation before Phase 4 stays, so nothing is built without the user. It also carries the pattern choice: Phase 2 always weighs "no pattern", Phase 3 names `Pattern: <name>` from `knowledge/patterns.md`. |
| `refactor` | yes | Refactor a named code smell with behaviour unchanged: tests run green before, and again after each step. Use when a smell or a refactoring (extract method, value object, move method) is named for existing code. Not for new features. | Its body already is the named-smell refactoring with a safety net. Step 0 hands off to `/craftsman:legacy cover` for the user to type when the net is missing. |
| `spec` | yes | Write the specification test-first: behaviours listed, failing tests written and seen red before any production code. Use when the user asks for TDD, tests first, or turns acceptance criteria into tests. Not for fixing a bug or editing tests. | Its body already is the test-first specification, and it asks the user to confirm the test list before writing tests. |
| `plan` | no | typed by the user | Commits the user to a direction for a multi-step change. |
| `workflow` | no | typed by the user | Drives a whole feature through two human gates (ADR-0033). |
| `legacy` | no | typed by the user | Commits the user to a rescue strategy on code they inherited. |
| `git` | no | typed by the user | Touches history: commits, branches, merges. |
| `healthcheck`, `metrics`, `verify`, `ci`, `setup` | no | typed by the user | Diagnostics and setup, run when the user asks. |

The routing table sorts each route by its skill's frontmatter
(`_route_is_model_invocable`), so the three move into its "Invoke yourself"
section with no list of names to keep. Their trigger lines there read:

- `Design decision with alternatives: domain type or design pattern → /craftsman:design`
- `Tests first for a stated behaviour, TDD asked → /craftsman:spec (TDD)`
- `Refactor a named smell, behaviour unchanged → /craftsman:refactor`

### With another workflow plugin present

That plugin orders the steps. A craftsman skill that fires supplies the
content of its step: the design decision, the refactoring, the test-first
specification. Craftsman never tells the model to skip the other plugin's
skill, and every write is gated either way. The SessionStart line becomes:

```
SYNERGY: Superpowers runs the process. Craftsman gates every write, its skills above still start on their triggers. Run /craftsman:challenge after.
```

It says "its skills above" instead of naming them, so unlocking a skill later
moves it into the table and the line stays true. On Grok the review command
reads `/challenge`.

### Cost

Claude Code loads the `description` and `when_to_use` of every skill into every
session, and loads nothing for a skill with `disable-model-invocation: true`
(the frontmatter table "When loaded into context" of
https://code.claude.com/docs/en/skills, read 2026-12-11). The same page caps
the combined `description` and `when_to_use` text at 1,536 characters per
skill, and gives the whole listing a shared budget of 1 percent of the model's
context window, adjustable with `skillListingBudgetFraction` or a fixed
`SLASH_COMMAND_TOOL_CHAR_BUDGET`. When the listing overflows, Claude Code drops
the descriptions of the skills invoked least. The page states no fixed fallback
figure, so the 8,000 characters this decision was first sized against are not
confirmed by it.

Measured with `tests/core/test-skill-listing-cost.sh`, in bytes, over every
`skills/*/SKILL.md` plus every pack command with no skill of its name:

- before this change: 1,122 characters (seven model-invocable skills),
- after: 1,843 characters (ten model-invocable skills),
- ceiling: 2,000 characters.

The ceiling is a quarter of an 8,000-character listing, shared with every other
plugin and user skill. It stands whatever the budget turns out to be: a later
change that needs more raises it in its own ADR. The test counts the
`description` and `when_to_use` values with their surrounding quotes stripped,
counts zero for a locked skill, still counts a `user-invocable: false` skill,
and does not exempt a skill that declares `paths:` (worst case). A value written
as a block scalar or continued on the next line, or a missing description, is
reported unmeasured and fails the test: no measurement is not a clean
measurement. Four fixtures prove each branch can go red.

### Exit metric

The maintainer reads `sessions.skills_used` over the 30 days after release,
with the paired outcome run, and decides whether the triggers start the skills
where they should and nowhere else.

## Consequences

### Positive

- The domain modelling, refactoring and test-first knowledge reaches a session
  without the user typing a command.
- A second workflow plugin no longer silences the craftsman skills.
- The listing cost is held by a test, which did not exist before.

### Negative

- The listing grows by 721 characters in every session, for every user.
- A model-started `design` does not set `design_used` in `hooks/bias-detector.sh`,
  so the domain-modelling warning can still fire before the model starts it.
- `test` and `spec` overlap on writing tests. `spec` is narrowed to test-first
  on a stated behaviour, and `test` keeps strategy and review.

### Neutral

- `skills/workflow/SKILL.md` still names `/craftsman:design` and
  `/craftsman:spec` as typed commands. That stays legal and ADR-0033's gates are
  untouched.
- `design` drops its `paths:` key: a pattern decision is not confined to domain
  files. Its description carries the narrowing instead.

## Alternatives Considered

### Alternative 1: A new dedicated `pattern` skill

Rejected. `design` already runs the decision process a pattern choice needs
(understand, two alternatives, recommendation, user confirmation) and already
cites `knowledge/patterns.md`. A new skill would add an example folder, a
quick-reference entry, a skills reference row, manifest and count updates, and
a second copy of the same process.

### Alternative 2: Unlock every craft skill

Rejected. `plan`, `workflow`, `legacy` and `git` each commit the user to a
direction or touch history, and the listing cost would grow with no trigger
narrow enough to keep them from firing on ordinary coding prompts.

### Alternative 3: Leave all locked and only reword SYNERGY

Rejected. The knowledge would still reach no session that does not type the
command, which is the defect the 0 of 441 sessions measured.

## References

- [ADR-0017: Skills Over Commands](0017-skills-over-commands.md)
- [ADR-0028: Review Runs in the Main Session](0028-review-runs-in-the-main-session.md)
- [ADR-0033: One Human-Gated Mode, One Script-Held Mode](0033-two-gate-workflow.md)
- Skills documentation, read 2026-12-11: https://code.claude.com/docs/en/skills
- Issue #265 (CR-437)
