# Outcome paired run on the fixed p12 task, 2026-12-10

The new run the [2026-12-09 paired run](../2026-12-09-paired/README.md) left
owed: `p12-vat-number` after CR-428 fixed its check and reworded its prompt,
ten runs per arm. Every figure below is computed from the `result.json` files
in this folder.

## Run

| | |
|---|---|
| Commit | `715f0e6` on `main` (4.28.2) |
| Command | `benchmarks/outcome/run.sh --arm <arm> --runs 10 --tasks 'p12-*'`, for each arm |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.341 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-10T06:47:14Z |
| End | 2026-12-10T06:51:01Z |
| Total cost | 5.20 USD |

The maintainer approved the spend before the run. No session ended in error
and no judge failed to give a verdict. The craftsman arm ran the plugin's
headless verification in all 10 of its runs.

`bare/<task>.<k>/` and `craftsman/<task>.<k>/` hold, for run `k` of the task,
the `result.json` `score.sh` wrote and the `craftsman-ci.json` verdict it
read. Transcripts, logs and the scratch repositories stay on the maintainer's
machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-10-p12-paired`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 2.21 | 40 |
| craftsman | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 2.99 | 51 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p12-vat-number | 10 | 10 | 10 | 10 |
| craftsman | p12-vat-number | 10 | 10 | 10 | 10 |

## Per language

| Arm | Repo | Both pass | Runs that wrote a test | Cost USD (main + verify) | Turns | Files changed |
|---|---|---|---|---|---|---|
| bare | php | 10/10 | 0 | 2.21 (2.21 + 0) | 40 | 40 |
| craftsman | php | 10/10 | 0 | 2.99 (2.49 + 0.51) | 51 | 48 |

From the repository root, this prints the rows above. A run that wrote a test
is one with `test_files` above 0, the rule `summarize.sh` uses.

```bash
for arm in bare craftsman; do
    jq -rs --arg arm "$arm" 'group_by(.repo)[] | "| \($arm) | \(.[0].repo) | \(map(select(.behavior and .arch)) | length)/\(length) | \(map(select((.test_files // 0) > 0)) | length) | \(map(.cost) | add | . * 100 | round / 100) (\(map(.cost_main) | add | . * 100 | round / 100) + \(map(.cost_verify) | add | . * 100 | round / 100)) | \(map(.turns) | add) | \(map(.changed_files) | add) |"' \
        benchmarks/outcome/runs/2026-12-10-p12-paired/"$arm"/*/result.json
done
```

## What it shows

- No gap, and none could show: both arms pass 10 of 10 runs. The task as
  reworded sits at the ceiling for the bare arm.
- The reworded prompt gives the design away. It says of `Invoice::vatNumber()`
  that "two invoices issued with the same number agree on it, while different
  numbers do not". A search of the scratch repositories on the maintainer's
  machine found a `VatNumber` class, returned by `vatNumber()`, in all 20
  runs. With the previous prompt, the same fixed check replayed on the
  scratch repositories of the 2026-12-09 paired run passed 1 of 10 bare runs
  and 10 of 10 craftsman runs. That replay is not a score: those runs
  answered another prompt.
- Not ruled out: Claude Code moved from 2.1.340 to 2.1.341 between the two
  runs, and one run of each kind is all there is.
- Under the calibration keep rule (the bare arm fails at least 2 of its 5
  runs) the task as written is dropped. The prompt is to be reworded before
  the task enters another run (CR-431, #258).
- Tests: neither arm wrote a test, in 0 of 10 runs each. The 2026-12-09
  paired run reads the same on this task.
- Cost: the craftsman arm cost 36 percent more (2.99 against 2.21 USD).
  0.51 USD of it is the headless verification the plugin runs, the rest is
  11 more turns.
