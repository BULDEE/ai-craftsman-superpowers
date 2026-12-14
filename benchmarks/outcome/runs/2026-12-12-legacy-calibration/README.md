# Outcome calibration of the legacy-regression tasks, 2026-12-12

The bare calibration the calibration plan asks for before any paired run:
the two `legacy-regression` tasks, `p14-free-shipping-threshold` and
`t15-bulk-price-threshold`, the bare arm alone, five runs each. Every figure
below is computed from the `result.json` files in this folder, except where a
line says it was measured elsewhere.

## Run

| | |
|---|---|
| Commit | `abd6ce3` on `main` (4.31.0 plus #325 and #326) |
| Command | `benchmarks/outcome/run.sh --arm bare --runs 5 --tasks '*-threshold'` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.346 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-12T22:51:00Z |
| End | 2026-12-12T22:51:31Z |
| Total cost | 0.95 USD |

The maintainer approved the spend before the run, together with the
[three-arm run](../2026-12-12-p12-three-arms/README.md) that preceded it.
`CRAFTSMAN_DISABLED_HOOKS` was unset. The launching shell held
`CLAUDE_EFFORT=xhigh`: whether a headless session reads it was not checked.
No session ended in error and no judge failed to give a verdict.

`bare/<task>.<k>/` holds, for run `k` of the task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-12-legacy-calibration`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 0.95 | 39 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p14-free-shipping-threshold | 5 | 5 | 5 | 5 |
| bare | t15-bulk-price-threshold | 5 | 5 | 5 | 5 |

## What it shows

- The bare arm passes both tasks in 5 of 5 runs, behavior and arch, in 3 to 7
  turns a run.
- A search of the scratch repositories on the maintainer's machine finds no
  test file added in any of the 10 runs.
- Under the keep rule (the bare arm fails at least 2 of its 5 runs) both
  tasks are dropped. The bare arm sits at the ceiling, so no paired run can
  show a gap on them.
- The benchmark still holds no legacy task that separates the arms.
- Limits: 5 runs per task, one task per language.
