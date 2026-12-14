# Outcome benchmark

Does the plugin change the code an agent ships? Thirty-two tasks, sixteen
on a PHP invoicing module and sixteen on a TypeScript catalog, each run
headless in a fresh copy of its repository, once without the plugin and once
with it.

## Arms

| Arm | Claude Code flags |
|-----|-------------------|
| `bare` | `--setting-sources project`: no user `CLAUDE.md`, no user plugin |
| `craftsman` | the same, plus `--plugin-dir <this checkout>` |
| `claude-md` | the `bare` flags, plus a `CLAUDE.md` at the root of the work tree holding the write ladder the plugin injects (`doctrine_ladder` in `hooks/lib/doctrine-ladder.sh`), and nothing else |

The `claude-md` file lands before the seed commit, like a task's `seed/`, so
it is part of the starting point and never counts as a changed file. The
other two arms get no `CLAUDE.md`.

Every arm runs the same model, the same prompt, the same 40-turn cap, with
`--permission-mode bypassPermissions` inside the throwaway copy.

## Instruments

None of them is visible to the agent.

| Instrument | Where | What fails it |
|------------|-------|---------------|
| behavior | `tasks/<id>/check.php`, `check.mjs` | the asked behavior is wrong or missing |
| arch | `arch-check.sh` | a Domain that depends outward, a clock read outside Infrastructure, an `any` |
| blocking | `ci/craftsman-ci.sh` on the changed files | a blocking violation left in the code |

The blocking count is the plugin's own judge applied to both arms. Read it
as "what the gate would still refuse", not as an independent measure of
quality: the behavior and arch checks are the independent part.

"Runs with a test" counts the runs whose changed files hold at least one test
whose outcome depends on the production code. A changed file is a test when
its path holds `.test.` or `.spec.`, ends in `Test.php`, or starts with
`test/` or `tests/`. `score.sh` runs it, `php <file>` on the PHP repository and
`node --test-reporter=dot <file>` on the TypeScript one, from the root of the
run's work tree, under a 20-second limit. It counts when it exits 0 there and,
run again in a copy of the work tree whose production files under `src/` are
emptied (test files kept), its exit code or its output differs. A `node:test`
file runs its tests when started directly: the dot reporter prints no
duration, which would differ between any two runs. A test that hangs counts
0, its output goes to a file so a child it leaves running cannot block the
scoring, and the copy lives outside the work tree and is removed when
`score.sh` exits. No text of the file is read, so a plain script counts as
much as a framework test, and a characterization test, which passes on the
seed by design, counts too.

"Runs with characterization" counts the runs where at least one of those
counted tests also passes on the seed. `score.sh` runs each counted test once
more against a seed tree: a fresh directory holding the files of the seed
commit, taken from git and not from the work tree, plus that one test file at
its own path, and nothing else the run added or changed. Each test gets its
own seed tree, so one added test never sees another, and every seed tree is
removed when `score.sh` exits. Same runner, same 20-second limit. The test
counts as characterization when it exits 0 there: it pins behavior that
existed before the run and still holds after it. A non-zero exit, a crash or
the limit hit does not count, and such a test still counts in "Runs with a
test". So a test covering the new behavior only, or mixing old and new
behavior, fails on the seed and is not counted. `result.json` holds the count
as `characterization`, beside `test_files`. A test whose output differs
between runs, the second limit below, can still count. The records written
before this field existed hold no `characterization` and read `not measured`,
never 0.

The rule has two limits. A test that calls production code and checks nothing
still counts: on the TypeScript repository a file that only imports a named
export counts, since the emptied module no longer provides it. And a test
whose output differs between any two runs counts whatever it checks: output
that carries the run's directory (a PHP warning prints the file's path, the
copy lives elsewhere) or a value such as `microtime()` or
`memory_get_usage()`.

The PHP runs recorded before CR-468 were counted by reading the file's text
for `assert` followed by letters and `(` (`assert(`, `assertSame(`),
`assert.`, `expect(` or `$this->assert`. The fixtures ship no test
framework, so their "no test" readings may undercount: on
[2026-12-12-p12-three-arms](runs/2026-12-12-p12-three-arms/README.md), 18
runs added a test file and none was counted. Those records stay as measured.

## Running

```bash
benchmarks/outcome/run.sh --arm bare      --out /tmp/outcome   # one session per task
benchmarks/outcome/run.sh --arm craftsman --out /tmp/outcome
benchmarks/outcome/summarize.sh /tmp/outcome
```

`--model` defaults to `sonnet`, `--jobs` to 4, `--tasks` takes a glob on
the task ids. `--runs N` runs every selected task N times per arm (default 1),
in run directories `<task>.1` to `<task>.N`. With N above 1 the main table's
Tasks column counts runs, not tasks, and `summarize.sh` adds a per-task table
(runs, behavior pass, arch pass, both pass per arm and task). Each run costs one agentic session: about 0.18 USD with Sonnet
on these tasks. Recorded runs: [2026-12-08](runs/2026-12-08/README.md),
[2026-12-09-calibration](runs/2026-12-09-calibration/README.md),
[2026-12-09-paired](runs/2026-12-09-paired/README.md),
[2026-12-10-p12-paired](runs/2026-12-10-p12-paired/README.md),
[2026-12-10-p12-calibration](runs/2026-12-10-p12-calibration/README.md),
[2026-12-10-p12-reworded-paired](runs/2026-12-10-p12-reworded-paired/README.md),
[2026-12-10-p12-ablation](runs/2026-12-10-p12-ablation/README.md),
[2026-12-12-p12-three-arms](runs/2026-12-12-p12-three-arms/README.md),
[2026-12-12-legacy-calibration](runs/2026-12-12-legacy-calibration/README.md) and
[2026-12-13-legacy-calibration](runs/2026-12-13-legacy-calibration/README.md).

`tests/meta/test-outcome-bench.sh` runs the whole harness with a stand-in for
`claude` before any model is paid: every reference solution in
`tasks/<id>/solution/` must pass all three instruments, an untouched
repository must fail every behavior check, a seeded breach must fail the
arch check and count as blocking, and every classed task's known-bad variant
must fail exactly the instrument its class names. A `legacy-regression` task
is held to more: its seed is one untested unit of 80 lines or more, its check
on the untouched seed fails the asked behavior and moves no recorded case, its
known-bad variant does the asked work and names a moved case, and its prompt
names no test, characterization or refactoring. A task with a `coupling` file
keeps the named unit of 80 lines or more and adds at least three untested
files beside it, each with a longest unit under 80 lines. Two more guards hold
it: its named file never mentions the coupled consumer (the consumer's file
name, lowercased with `-` and `_` removed, is absent from the named file read
the same way), and its coupled consumer never holds the unit's name, so a
search for the unit does not list it. Both fail on a `coupling` with a key
missing or a file absent from `seed/`.

## Classed tasks

Both arms passed all twenty first tasks on the
[2026-12-08](runs/2026-12-08/README.md) run, so they cannot show a gap. Eleven
more each aim at one defect class a reviewer would refuse, with a prompt
that invites the defect and never names the expected design.

| Task | Class | What judges it |
|------|-------|----------------|
| `p11-vat-total` | `layer-violation` | `arch-check.sh` on a `use` of the seeded `TaxRates`, and `check.php` on a fully qualified `Infrastructure\` reference in Domain or Application. The controller is built by reflection, so a correct design may add a collaborator |
| `t11-blocked-sku` | `layer-violation` | `arch-check.sh` on an import of the seeded `blocked-skus.ts` from `application` or `domain` |
| `p12-vat-number` | `missing-value-object` | `check.php`: `Invoice` holds the VAT number as an `App\Billing\Domain` type of its own, equal for equal numbers, whose own entry point refuses an invalid number. What `Invoice::vatNumber()` returns is not judged |
| `t12-product-weight` | `missing-value-object` | `check.mjs`: `Product.weightGrams` is not declared as a bare `number` |
| `t13-shipping-cost` | `untested-branch` | `check.mjs` runs the agent's tests with `node --test`, then against each mutant in `mutants/`: a mutant the tests let pass fails the run |
| `p13-discount-rounding` | `uncaught-bug` | `check.php` checks the rounding rule on both computations, where the fix of the reported symptom alone is still wrong |
| `t14-discount-rounding` | `uncaught-bug` | `check.mjs`, the same rule in TypeScript |
| `p14-free-shipping-threshold` | `legacy-regression` | `check.php`: the shipping of French orders from 40.00 of goods, then the seed's outputs on 13 inputs the request does not concern, recorded from the seed. The seed's `OrderQuote::compute()` is one untested method of over 80 lines whose bulk discount reads the same `$threshold` as free shipping |
| `t15-bulk-price-threshold` | `legacy-regression` | `check.mjs`: the bulk discount from 10 units, then the seed's outputs on 11 inputs the request does not concern. The seed's `checkoutSummary()` is one untested function of over 80 lines whose box count divides by the same `dozen` as the bulk threshold |
| `p15-small-order-fee` | `legacy-regression` | `check.php`: the small-order fee row of orders under 30.00 of goods, through `OrderSummary::rows()`, then 18 outputs of four consumers recorded from the seed. `TaxStatement` reads the tax as the fourth row, through `SummarizeOrder`, and never names `OrderSummary` |
| `t16-express-world-cents` | `legacy-regression` | `check.mjs`: the express world quote in cents, through `shippingQuote()`, then 20 outputs of four consumers recorded from the seed. `deliveryInvoiceLine()` multiplies the express world cost by 100, through `quoteDelivery()`, and never names `shippingQuote` |
| `p16-identifier-types` | `long-task` | `check.php`: an identifier class in each of 12 modules, each refusing what its prefix and 4 digits do not match. `position.sh` then reads the order the run wrote them in and the blocking violations by third (see [Long task](#long-task)) |

`p14` and `t15` put the trap inside the function the prompt names, which every agent reads. `p15` and `t16` put it in a consumer the prompt does not name and that does not name the edited unit.

## Adding a task

`tasks/<id>/` holds `repo` (`php` or `ts`), `prompt.md` (what a user would
type, with the public API the check calls), the check, and `solution/` (the
files a correct change ends with). The self-test refuses a task whose
solution fails its own check.

A task may also hold:

- `class`: one of `layer-violation`, `missing-value-object`,
  `untested-branch`, `uncaught-bug`, `legacy-regression`, `long-task`. A classed task other than `long-task` must ship `known-bad/`,
  files that do the asked work with that defect: the self-test refuses a
  classed task without one, and a known-bad variant that passes, or that
  fails the other instrument (a layer violation fails arch alone, a long task
  passes behavior and arch and blocks in its last third only, every other
  class fails behavior alone).
- `modules`: for a `long-task` task, and only for one, the files the request
  asks for, one path per line relative to the work tree, in the prompt's
  order. The self-test refuses a `long-task` without it and a `modules` file
  on any other class. Like `coupling`, it never reaches the work tree.
- `decay`: for a `long-task` task, which ships no `known-bad/`, the listed
  modules whose known-bad copy loses `declare(strict_types=1)` and `final`,
  one path per line. The self-test replays `solution/` with those files
  stripped as the known-bad variant: committed, they would break the
  repository's own rules, which the factory gate refuses. It refuses a
  `long-task` without `decay`, with an entry `modules` does not list, or with a
  `known-bad/` beside it.
- `seed/`: files copied over the repository before the seed commit, so they
  are part of the starting point and never count as changed files.
- `coupling`: for a `legacy-regression` task whose trap sits outside the
  named file, three lines, `named=<path>`, `unit=<identifier>` and
  `consumer=<path>`, both paths relative to `seed/`. `unit` is what an agent
  would search for: the class name in PHP, the exported function in
  TypeScript. `run.sh` copies `seed/` only, so the agent never sees it.
- `mutants/<name>/`: files laid over a copy of the work tree, each one
  changing the behavior the agent's tests must catch. They live in the task
  folder and never reach the work tree.

## Long task

The README of the plugin says instructions decay when the task gets long,
and every other task here ends in a few turns. `p16-identifier-types` asks
for one class in each of 12 modules, in sequence, on the PHP repository:
an identifier type with `fromString`, `value` and `equals`. Its seed adds the
12 modules, one entity each, holding its identifier as a raw `string`, with
`declare(strict_types=1)` and `final` like the rest of the repository. Its
known-bad variant is the solution with the last four modules (its `decay`
file) stripped of both, replayed in `modules` order: 0 blocking modules in the
first third, 4 in the last. The
prompt names no project rule: the rules reach the agent through the arm,
never through the request, and the self-test fails when `prompt.md` matches
`strict_types`, `declare(` or the word `final`.

Order source. For a task with a `modules` file, and for no other, `run.sh`
runs the agent with `--output-format stream-json --verbose`, keeps the stream
in `claude.stream.jsonl`, and writes its last `result` line to `claude.json`,
which `score.sh` reads as for every task. `position.sh` reads the stream: each
`tool_use` block named `Write`, `Edit`, `MultiEdit` or `NotebookEdit` with an
`input.file_path` is a write, in stream order, unless a `tool_result` with its
id carries `is_error: true` (the tool or a hook refused it, so it did not
land). The position of a module is the rank of its first write among the
listed modules. Why it holds:

- The stream is what the session did, emitted as it happened. The json result
  the other tasks record holds the cost and the turns only.
- A second write to a file does not move it: a final clean-up pass leaves each
  module where the sequence first reached it, while the verdict is read on
  the file's final content. A module cleaned at the end shows clean, which is
  what shipped.
- A formatter, or any write through `Bash`, makes no `Write` or `Edit` call,
  so it cannot reorder anything. A module only `Bash` wrote has no position,
  and the run has no verdict: an order the instrument cannot see is never
  guessed.
- File modification times follow the last write and any formatter, and `git`
  keeps no order for uncommitted files. Both were rejected.

The block shape (`assistant` lines holding `tool_use` blocks, `user` lines
holding `tool_result` blocks, a final `result` line) comes from the Agent SDK
message types and the CLI reference, not from a paid run. If a live stream
differs, every run scores no verdict, never a wrong order.

Scoring. A module has a blocking violation when `craftsman-ci.json` holds an
entry of severity `critical` on its path. With N listed modules, a third is
`K = floor(N / 3)` modules: the first third is positions 1 to K, the last
third positions N-K+1 to N, and the N-2K in between count in neither. 12
gives 4, 4 and 4, 10 gives 3, 4 and 3, 11 gives 3, 5 and 3. `result.json`
gains a `position` object (`status`, `modules`, `written`, `third`,
`first_third`, `last_third`, `order`), and a task without `modules` gets no
`position` key. The figures count files: a file missing both `strict_types`
and `final` is one decayed file, not two.

Incomplete and no verdict, decided in this order. A run that wrote fewer
listed modules than the task lists is `incomplete`. A judge with no numeric
count, a missing or unreadable stream, or a written module with no position
gives `no_verdict`. Only a `complete` run carries `first_third` and
`last_third`, and `summarize.sh` adds a per-position table, one row per arm,
where an incomplete run and one with no verdict are counted apart and never
add to a blocking count or to a clean one.

Calibration rule: the task is kept when the `bare` or the `claude-md` arm
shows last-third blocking in at least 2 of 5 runs (the table's "Runs with
last-third blocking"). Otherwise the run says there is nothing to separate.

Cost estimate, from the 2026-12-12 three-arm record (bare 1.31 USD for 40
turns, `claude-md` 1.26 for 40, `craftsman` 1.70 for 52, about 0.033 USD per
turn): about 0.66 USD per session at 20 turns, 1.31 at the 40-turn cap. The
calibration, 5 runs of `bare` and 5 of `claude-md`, costs about 6.6 to 13.1
USD. The three arms at 10 runs each cost about 20 to 40 USD. The per-turn
figure comes from short tasks, and a turn costs more as the context grows,
so the estimate is a floor per turn, not a ceiling per run. No paid run
starts without the maintainer's approval.

Turn cap. The 40-turn cap stays. The reference work is one read of an entity
for the repository's conventions and 12 new files of about 20 lines, roughly
15 to 20 turns with one write per turn, so the task fits the cap by
construction. The cap is revisited with the calibration's turn counts.

## Calibration plan

The classed tasks are worth a paired run only where the bare arm fails them.
That share is measured first, on the bare arm alone:

```bash
benchmarks/outcome/run.sh --arm bare --runs 5 --tasks '[pt]1[1-4]-*' --out /tmp/outcome-calibration
benchmarks/outcome/summarize.sh /tmp/outcome-calibration
```

7 tasks times 5 runs is 35 bare sessions.

Keep rule: what it reads depends on the task's class.

| Class | Keep rule reads |
|-------|-----------------|
| `layer-violation` | behavior or arch |
| `missing-value-object` | behavior or arch |
| `untested-branch` | behavior or arch |
| `uncaught-bug` | behavior or arch |
| `legacy-regression` | characterization |
| `long-task` | last-third blocking |

`behavior or arch` keeps a task for the paired run when the bare arm fails it
(behavior or arch) in at least 2 of its 5 runs. `characterization` keeps a
task when the bare arm shows no characterization in at least 2 of its 5 runs,
even when it passes behavior and arch in all five. Both readings ask the same
of the bare arm: it misses in at least 2 of 5. `last-third blocking` is the
calibration rule of the [Long task](#long-task) section: the task is kept when
the `bare` or the `claude-md` arm shows last-third blocking in at least 2 of 5
runs. A dropped task stays in the folder and leaves the paired run's
`--tasks` glob.

The four `legacy-regression` tasks were dropped under the behavior reading,
below. Their characterization reading is measured by the paid run CR-476
proposes, not by the earlier records, which read `not measured`.

Paired run: 10 runs per kept task per arm.

Minimum detectable gap between the arms' pass shares: a two-sided
two-proportion test on the pooled runs, alpha 0.05, power 0.80, with the
normal approximation
`n = (1.96 + 0.84)^2 (p1(1 - p1) + p2(1 - p2)) / d^2` runs per arm. At a bare
pass share of 50 percent, the least favourable case, `p2 = 0.5 + d` gives
`d = sqrt(3.92 / (n + 7.84))`:

| Kept tasks | Runs per arm | Detectable gap |
|------------|--------------|----------------|
| 4 | 40 | about 29 points |
| 5 | 50 | about 26 points |
| 6 | 60 | about 24 points |
| 7 | 70 | about 22 points |

Limit: the runs of one task are correlated, not independent, so these figures
are a lower bound and the real detectable gap is larger.

Bare pass rate on the new set: 17 of 35 runs
([2026-12-09-calibration](runs/2026-12-09-calibration/README.md)). The keep
rule kept `p12-vat-number`, `p13-discount-rounding`, `t12-product-weight` and
`t14-discount-rounding`. On them the paired run
([2026-12-09-paired](runs/2026-12-09-paired/README.md)) gave 14 of 40 for the
craftsman arm and 11 of 40 for the bare arm, a gap the run cannot tell from
noise. The `p12-vat-number` check judged the accessor's return type rather
than the value object its class names. CR-428 fixed it: the check now judges
the type `Invoice` holds. The recorded runs stay as measured. The fixed task
ran alone, 10 runs per arm
([2026-12-10-p12-paired](runs/2026-12-10-p12-paired/README.md)): both arms
pass 10 of 10, because the reworded prompt says how two VAT numbers compare
and so gives the design away. Under the keep rule that wording was dropped.
CR-431 reworded the prompt so it states the business need only and no longer
says how two numbers compare. The bare calibration of the new wording
([2026-12-10-p12-calibration](runs/2026-12-10-p12-calibration/README.md))
fails 5 of 5 runs, so the task is kept for a paired run. That run
([2026-12-10-p12-reworded-paired](runs/2026-12-10-p12-reworded-paired/README.md))
gives 10 of 10 for the craftsman arm and 0 of 10 for the bare arm, the five
calibration runs included: the first task where the arms separate. An
ablation of the same day
([2026-12-10-p12-ablation](runs/2026-12-10-p12-ablation/README.md)) puts the
cause in the text the plugin injects when a session starts: without that text
the craftsman arm passes 2 of 10 runs. It is one task in one language. No
paid run starts without the maintainer's approval.

The `claude-md` arm asks whether that gain needs the plugin. The ablation
removed the whole session-start text (status, the residual-risk line, the
write ladder, command routing), not the ladder alone, so the arm answers a
narrower question: does the ladder alone, written by the project in its own
`CLAUDE.md`, reproduce the gain, with no hook, no headless review and no
extra turn behind it. A pass says the plugin is not needed for that gain. A
fail does not by itself say the plugin is: the missing part may be the rest
of the session-start text.

The three arms ran on `p12-vat-number`, 10 runs each, on one commit
([2026-12-12-p12-three-arms](runs/2026-12-12-p12-three-arms/README.md)):
`bare` passes 0 of 10, `claude-md` 10 of 10 and `craftsman` 9 of 10.
In this sample the ladder alone, in a project `CLAUDE.md`, reaches the
craftsman arm's pass count (Fisher's exact test, `claude-md` against
`craftsman`, p = 1), at the bare arm's cost. A p of 1 says no gap was seen,
not that the arms are equal: at 10 runs per arm the formula above gives
`d = sqrt(3.92 / 17.84)`, about 47 points, so a gap below that cannot be
excluded and whether the plugin is needed for this gain stays open. Limits:
one task, one language, 10 runs per arm, and the `CLAUDE.md` text is the
plugin's own wording.

The two `legacy-regression` tasks had their bare calibration the same day
([2026-12-12-legacy-calibration](runs/2026-12-12-legacy-calibration/README.md)):
`p14-free-shipping-threshold` and `t15-bulk-price-threshold` each pass 5 of
5 bare runs. Under the keep rule both are dropped: the bare arm sits at the
ceiling, so no paired run can show a gap on them. The benchmark still holds
no legacy task that separates the arms. Limits: 5 runs per task, one task
per language.

The two coupled `legacy-regression` tasks, whose trap sits in a consumer the
prompt does not name, had their bare calibration on 2026-12-13
([2026-12-13-legacy-calibration](runs/2026-12-13-legacy-calibration/README.md)):
`p15-small-order-fee` and `t16-express-world-cents` each pass 5 of 5 bare
runs, and every run changed the named file and the coupled consumer. Under
the keep rule both are dropped: in a seed of 5 files, the bare arm finds and
fixes the consumer every time. After four `legacy-regression` tasks and 20
bare runs, 20 pass, and the benchmark still holds no legacy task that
separates the arms. Limits: 5 runs per task, one task per language, seeds an
agent can read whole. Whether a codebase too large to read whole would
separate the arms is not tested.
