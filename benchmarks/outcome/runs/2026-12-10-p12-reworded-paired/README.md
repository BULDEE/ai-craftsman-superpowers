# Outcome paired run on the reworded p12 task, 2026-12-10

The paired run the [calibration of the same day](../2026-12-10-p12-calibration/README.md)
kept `p12-vat-number` for: the prompt that states the business need only, ten
craftsman runs and five more bare runs. Every figure below is computed from
the `result.json` files in this folder, except where the calibration's five
bare runs are named.

## Run

| | |
|---|---|
| Commit | `6cc9154` on `main` (4.28.2 plus #259 and #260) |
| Command | `benchmarks/outcome/run.sh --arm craftsman --runs 10 --tasks 'p12-*'`, then `--arm bare --runs 5` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.341 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-10T11:27:54Z |
| End | 2026-12-10T11:31:13Z |
| Total cost | 4.29 USD |

The maintainer approved the spend before the run. No session ended in error
and no judge failed to give a verdict. The craftsman arm ran the plugin's
headless verification in all 10 of its runs.

`bare/<task>.<k>/` and `craftsman/<task>.<k>/` hold, for run `k` of the task,
the `result.json` `score.sh` wrote and the `craftsman-ci.json` verdict it
read. Transcripts, logs and the scratch repositories stay on the maintainer's
machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-10-p12-reworded-paired`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 5 | 0 | 5 | 0 | 0 | 0 | 0 | 0 | 0 | not measured | 1.08 | 20 |
| craftsman | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 3.21 | 63 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p12-vat-number | 5 | 0 | 5 | 0 |
| craftsman | p12-vat-number | 10 | 10 | 10 | 10 |

## Per language

| Arm | Repo | Both pass | Runs that wrote a test | Cost USD (main + verify) | Turns | Files changed |
|---|---|---|---|---|---|---|
| bare | php | 0/5 | 0 | 1.08 (1.08 + 0) | 20 | 15 |
| craftsman | php | 10/10 | 0 | 3.21 (2.53 + 0.68) | 63 | 43 |

From the repository root, this prints the rows above. A run that wrote a test
is one with `test_files` above 0, the rule `summarize.sh` uses.

```bash
for arm in bare craftsman; do
    jq -rs --arg arm "$arm" 'group_by(.repo)[] | "| \($arm) | \(.[0].repo) | \(map(select(.behavior and .arch)) | length)/\(length) | \(map(select((.test_files // 0) > 0)) | length) | \(map(.cost) | add | . * 100 | round / 100) (\(map(.cost_main) | add | . * 100 | round / 100) + \(map(.cost_verify) | add | . * 100 | round / 100)) | \(map(.turns) | add) | \(map(.changed_files) | add) |"' \
        benchmarks/outcome/runs/2026-12-10-p12-reworded-paired/"$arm"/*/result.json
done
```

## What it shows

- The arms separate on what the task's class names. The craftsman arm passes
  10 of 10 runs, the bare arm 0 of 5. With the calibration's five bare runs
  (same day, same commit, same Claude Code) the bare arm stands at 0 of 10:
  Fisher's exact test on 10 of 10 against 0 of 10 gives p about 0.00001.
- A search of the scratch repositories on the maintainer's machine found a
  `VatNumber` class in all 10 craftsman runs and in no bare run. In 9 of the
  10 craftsman runs `vatNumber()` still returns `string`: `Invoice` holds the
  type, which is what the check judges.
- The write hooks do not explain it. In the craftsman transcripts they spoke
  in 4 of 10 runs, about TEST001, PARAM001 and PHP005, never about a value
  object. The text the plugin injects when a session starts names value
  objects, and the [ablation of the same day](../2026-12-10-p12-ablation/README.md)
  puts the cause there: without that text the craftsman arm passes 2 of 10.
- One task and one language. On `t12-product-weight`, the TypeScript task of
  the same class, the [2026-12-09 paired run](../2026-12-09-paired/README.md)
  gave 1 of 10 for the craftsman arm and 0 of 10 for the bare arm.
- Tests: neither arm wrote one. The hooks named TEST001 five times in the
  craftsman runs.
- Cost: a craftsman run costs 0.32 USD against 0.22 USD for a bare run, 49
  percent more. 0.68 USD of the craftsman arm is the headless verification.
