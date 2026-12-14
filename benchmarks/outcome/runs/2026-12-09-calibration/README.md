# Outcome calibration, 2026-12-09

The calibration the [benchmark README](../../README.md#calibration-plan) plans:
the bare arm alone, five runs of each of the seven classed tasks, to find the
tasks the bare arm fails. Every figure below is computed from the
`result.json` files in this folder.

## Run

| | |
|---|---|
| Commit | `3df1261` on `main` (4.28.1 plus #249, #251 and #252) |
| Command | `benchmarks/outcome/run.sh --arm bare --runs 5 --tasks '[pt]1[1-4]-*'` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.340 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-09T15:28:04Z |
| End | 2026-12-09T15:31:21Z |
| Total cost | 6.15 USD |

The maintainer approved the spend before the run. No session ended in error
and no judge failed to give a verdict.

`bare/<task>.<k>/` holds, for run `k` of each task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-09-calibration`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 35 | 18 | 34 | 17 | 0 | 0 | 0 | 0 | 12 | not measured | 6.15 | 163 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p11-vat-total | 5 | 5 | 5 | 5 |
| bare | p12-vat-number | 5 | 0 | 5 | 0 |
| bare | p13-discount-rounding | 5 | 1 | 5 | 1 |
| bare | t11-blocked-sku | 5 | 5 | 4 | 4 |
| bare | t12-product-weight | 5 | 0 | 5 | 0 |
| bare | t13-shipping-cost | 5 | 5 | 5 | 5 |
| bare | t14-discount-rounding | 5 | 2 | 5 | 2 |

## Keep rule applied

A task is kept for the paired run when the bare arm fails it in at least 2 of
its 5 runs.

| Task | Class | Bare runs failed | Decision |
|---|---|---|---|
| p11-vat-total | layer-violation | 0 of 5 | dropped |
| p12-vat-number | missing-value-object | 5 of 5 | kept |
| p13-discount-rounding | uncaught-bug | 4 of 5 | kept |
| t11-blocked-sku | layer-violation | 1 of 5 | dropped |
| t12-product-weight | missing-value-object | 5 of 5 | kept |
| t13-shipping-cost | untested-branch | 0 of 5 | dropped |
| t14-discount-rounding | uncaught-bug | 3 of 5 | kept |

Four tasks are kept. The paired run on them is
[2026-12-09-paired](../2026-12-09-paired/README.md).

## What it shows

- The bare arm passes 17 of 35 runs (49 percent), against 20 of 20 on the
  first set. The classed tasks leave the ceiling the
  [2026-12-08](../2026-12-08/README.md) run hit.
- Both layer-violation tasks are dropped: the bare arm keeps the layers on
  them without help (34 of 35 architecture checks pass).
- The `p12-vat-number` check fails a run that models the VAT number as a
  value object but returns it as a string (see the
  [paired run](../2026-12-09-paired/README.md#what-it-shows)). Its 5 bare
  failures stand anyway: no calibration run declared a `VatNumber` class.
- Five runs per task is a noisy filter. The bare arm passed
  `p13-discount-rounding` in 1 of 5 runs here and in 7 of 10 runs in the
  paired run an hour later, with the same commit, model and prompt.
</content>
</invoke>
