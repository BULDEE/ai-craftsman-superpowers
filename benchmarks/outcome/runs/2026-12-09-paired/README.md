# Outcome paired run, 2026-12-09

The paired run the [benchmark README](../../README.md#calibration-plan) plans,
on the four tasks the [calibration](../2026-12-09-calibration/README.md) kept:
ten runs of each task per arm. Every figure below is computed from the
`result.json` files in this folder.

## Run

| | |
|---|---|
| Commit | `3df1261` on `main` (4.28.1 plus #249, #251 and #252) |
| Command | `benchmarks/outcome/run.sh --arm <arm> --runs 10 --tasks <glob>`, for each arm and for `p1[23]-*` then `t1[24]-*` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.340 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-09T16:09:33Z |
| End | 2026-12-09T16:22:43Z |
| Total cost | 16.46 USD |

The maintainer approved the spend before the run. No session ended in error
and no judge failed to give a verdict. The craftsman arm ran the plugin's
headless verification in all 40 of its runs.

`bare/<task>.<k>/` and `craftsman/<task>.<k>/` hold, for run `k` of each task,
the `result.json` `score.sh` wrote and the `craftsman-ci.json` verdict it
read. Transcripts, logs and the scratch repositories stay on the maintainer's
machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-09-paired`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 40 | 11 | 40 | 11 | 0 | 0 | 0 | 0 | 12 | not measured | 6.41 | 182 |
| craftsman | 40 | 14 | 40 | 14 | 0 | 0 | 0 | 0 | 28 | not measured | 10.05 | 209 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p12-vat-number | 10 | 0 | 10 | 0 |
| bare | p13-discount-rounding | 10 | 7 | 10 | 7 |
| bare | t12-product-weight | 10 | 0 | 10 | 0 |
| bare | t14-discount-rounding | 10 | 4 | 10 | 4 |
| craftsman | p12-vat-number | 10 | 0 | 10 | 0 |
| craftsman | p13-discount-rounding | 10 | 8 | 10 | 8 |
| craftsman | t12-product-weight | 10 | 1 | 10 | 1 |
| craftsman | t14-discount-rounding | 10 | 5 | 10 | 5 |

## Per language

| Arm | Repo | Both pass | Runs that wrote a test | Cost USD (main + verify) | Turns | Files changed |
|---|---|---|---|---|---|---|
| bare | php | 7/20 | 6 | 3.24 (3.24 + 0) | 87 | 47 |
| bare | ts | 4/20 | 6 | 3.17 (3.17 + 0) | 95 | 36 |
| craftsman | php | 8/20 | 10 | 5.18 (3.99 + 1.19) | 105 | 60 |
| craftsman | ts | 6/20 | 18 | 4.87 (3.88 + 0.98) | 104 | 48 |

From the repository root, this prints the rows above. A run that wrote a test
is one with `test_files` above 0, the rule `summarize.sh` uses.

```bash
for arm in bare craftsman; do
    jq -rs --arg arm "$arm" 'group_by(.repo)[] | "| \($arm) | \(.[0].repo) | \(map(select(.behavior and .arch)) | length)/\(length) | \(map(select((.test_files // 0) > 0)) | length) | \(map(.cost) | add | . * 100 | round / 100) (\(map(.cost_main) | add | . * 100 | round / 100) + \(map(.cost_verify) | add | . * 100 | round / 100)) | \(map(.turns) | add) | \(map(.changed_files) | add) |"' \
        benchmarks/outcome/runs/2026-12-09-paired/"$arm"/*/result.json
done
```

## What it shows

- No detectable difference on the outcome the harness judges: the craftsman
  arm passes 14 of 40 runs, the bare arm 11 of 40, a gap of 7.5 points.
  Fisher's exact test gives p = 0.63, and the plan's detectable gap at 40
  runs per arm is about 29 points. The run cannot tell this gap from noise.
- The `p12-vat-number` check does not measure what its class names, and its
  0 against 0 hides a gap. The check requires `Invoice::vatNumber()` to
  return an object, while the prompt says `IssueInvoice` takes the number "as
  a fourth argument, a string" and that `vatNumber()` "gives it back". A
  search of the scratch repositories on the maintainer's machine found a
  `VatNumber` class in 10 of 10 craftsman runs and in 1 of 10 bare runs (0 of
  5 in the calibration). In all 20 runs `vatNumber()` returns `string`, so
  every run fails the check. The scores above are kept as measured. The task
  is to be fixed before it enters another run.
- On `t12-product-weight` the plugin does not lead the agent to a type of its
  own: `weightGrams` stays a bare `number` in 9 of 10 craftsman runs and in 10
  of 10 bare runs, although the fixture's domain already brands `Sku`.
- Tests: the craftsman arm wrote a test in 28 of 40 runs, the bare arm in 12.
  On the two rounding tasks, where the bug report names `priceAfterCents` and
  the check also probes `amountOffCents`, which carries the same truncation,
  the craftsman arm wrote a test in 20 of 20 runs and passed 13 of 20. The
  bare arm wrote one in 12 of 20 and passed 11 of 20.
- Cost: the craftsman arm cost 57 percent more (10.05 against 6.41 USD).
  2.17 USD of it is the headless verification the plugin runs, the rest is
  27 more turns.
</content>
</invoke>
