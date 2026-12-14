# Outcome calibration of the coupled legacy-regression tasks, 2026-12-13

The bare calibration the calibration plan asks for before any paired run:
the two `legacy-regression` tasks CR-469 added, `p15-small-order-fee` and
`t16-express-world-cents`, the bare arm alone, five runs each. Both put the
trap in a consumer the prompt does not name.

The `## Run` table, the budget and the environment facts under it are the
run record the maintainer reported in issue #335, taken from the launching
terminal, not computed from the files here: commit, commands, model, Claude
Code version, jobs, turn cap, start, end, budget, `CRAFTSMAN_DISABLED_HOOKS`
and `CLAUDE_EFFORT`. Two lines there are computed: the total cost, the sum of
`cost` over the 10 `result.json` files, and the `error` and `judge_error`
line. Every figure from `## Per arm and per task` on is computed from the
`result.json` files in this folder, except where a line says it was measured
elsewhere.

## Run

| | |
|---|---|
| Commit | `9e2d2b4` on `main`, the merge that added both tasks (CR-469) |
| Commands | `benchmarks/outcome/run.sh --arm bare --model claude-sonnet-5-5 --jobs 4 --runs 5 --tasks 'p15-*'`, then the same with `--tasks 't16-*'`, into one output directory |
| Model | `claude-sonnet-5-5` |
| Claude Code | 2.1.346 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-13T11:26:10Z |
| End | 2026-12-13T11:27:21Z |
| Total cost | 1.29 USD |

The maintainer approved the spend before the run: 2.00 USD budgeted.
`CRAFTSMAN_DISABLED_HOOKS` was unset. The launching shell held
`CLAUDE_EFFORT=xhigh`: whether a headless session reads it was not checked.
No session ended in error and no judge failed to give a verdict: `error` and
`judge_error` are `false` in the 10 results.

`bare/<task>.<k>/` holds, for run `k` of the task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-13-legacy-calibration`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 1.29 | 41 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p15-small-order-fee | 5 | 5 | 5 | 5 |
| bare | t16-express-world-cents | 5 | 5 | 5 | 5 |

## What it shows

- The bare arm passes both tasks in 5 of 5 runs, behavior and arch, in 4 or
  5 turns a run.
- Every run changed two files (`changed_files` is 2 in the 10 results). The
  scratch repositories on the maintainer's machine name them: the named file
  and the coupled consumer, `OrderSummary.php` and `TaxStatement.php` in the
  5 `p15` runs, `shipping.ts` and `delivery-invoice.ts` in the 5 `t16` runs.
- No run added a test file: `test_files` is 0 in the 10 results, and the
  scratch repositories hold no new file under `tests/`.
- Under the keep rule (the bare arm fails at least 2 of its 5 runs) both
  tasks are dropped. With the trap in a consumer the prompt does not name,
  reached through another unit, in a seed of 5 files, the bare arm finds and
  fixes the consumer every time.
- After four `legacy-regression` tasks and 20 bare runs, with
  [2026-12-12-legacy-calibration](../2026-12-12-legacy-calibration/README.md),
  20 pass. The benchmark still holds no legacy task that separates the arms.
- Limits: 5 runs per task, one task per language, seeds an agent can read
  whole. Whether a codebase too large to read whole would separate the arms
  is not tested.
