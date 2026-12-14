# Outcome calibration of the reworded p12 task, 2026-12-10

The bare calibration CR-431 left owed: `p12-vat-number` with the prompt that
states the business need only, the bare arm alone, five runs. Every figure
below is computed from the `result.json` files in this folder.

## Run

| | |
|---|---|
| Commit | `6cc9154` on `main` (4.28.2 plus #259 and #260) |
| Command | `benchmarks/outcome/run.sh --arm bare --runs 5 --tasks 'p12-*'` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.341 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-10T10:45:01Z |
| End | 2026-12-10T10:45:44Z |
| Total cost | 1.07 USD |

The maintainer approved the spend before the run. No session ended in error
and no judge failed to give a verdict.

`bare/<task>.<k>/` holds, for run `k` of the task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-10-p12-calibration`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 5 | 0 | 5 | 0 | 0 | 0 | 0 | 0 | 0 | not measured | 1.07 | 19 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p12-vat-number | 5 | 0 | 5 | 0 |

## What it shows

- The bare arm fails the task in 5 of 5 runs. Under the keep rule (at least
  2 failures in 5 runs) the reworded task is kept for a paired run.
- A search of the scratch repositories on the maintainer's machine found no
  `VatNumber` class in any of the 5 runs: `Invoice` holds the number as a
  string and `vatNumber()` returns `string`. With the previous wording, which
  said how two numbers compare, the bare arm built the class in 10 of 10 runs
  ([2026-12-10-p12-paired](../2026-12-10-p12-paired/README.md)).
- Both runs of this day used Claude Code 2.1.341, so the change of version
  that the paired run could not rule out does not explain the difference.
  The wording does.
- The craftsman arm has not run on the new wording. No paid run starts
  without the maintainer's approval.
