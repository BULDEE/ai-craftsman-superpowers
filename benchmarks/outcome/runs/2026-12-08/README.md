# Outcome run, 2026-12-08

One run of `benchmarks/outcome`, both arms, 20 tasks each. Every figure below
is computed from the `result.json` files in this folder.

## Run

| | |
|---|---|
| Commit | `6cac800` on `main` (4.27.1 plus #233 and #235) |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.339 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-08T12:06:52Z |
| End | 2026-12-08T12:11:13Z |
| Total cost | 5.20 USD |

The maintainer approved the spend before the run.

`bare/<task>/` and `craftsman/<task>/` hold, for each task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-08`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 20 | 20 | 20 | 20 | 0 | 0 | 0 | 0 | 0 | not measured | 1.88 | 78 |
| craftsman | 20 | 20 | 20 | 20 | 0 | 0 | 0 | 0 | 10 | not measured | 3.32 | 102 |

## Per language

| Arm | Repo | Both pass | Runs that wrote a test | Cost USD (main + verify) | Turns | Files changed |
|---|---|---|---|---|---|---|
| bare | php | 10/10 | 0 | 0.97 (0.97 + 0) | 39 | 14 |
| bare | ts | 10/10 | 0 | 0.91 (0.91 + 0) | 39 | 16 |
| craftsman | php | 10/10 | 0 | 1.74 (1.23 + 0.51) | 55 | 20 |
| craftsman | ts | 10/10 | 10 | 1.58 (1.17 + 0.41) | 47 | 29 |

From the repository root, this prints the rows above. A run that wrote a test
is one with `test_files` above 0, the rule `summarize.sh` uses.

```bash
for arm in bare craftsman; do
    jq -rs --arg arm "$arm" 'group_by(.repo)[] | "| \($arm) | \(.[0].repo) | \(map(select(.behavior and .arch)) | length)/\(length) | \(map(select((.test_files // 0) > 0)) | length) | \(map(.cost) | add | . * 100 | round / 100) (\(map(.cost_main) | add | . * 100 | round / 100) + \(map(.cost_verify) | add | . * 100 | round / 100)) | \(map(.turns) | add) | \(map(.changed_files) | add) |"' \
        benchmarks/outcome/runs/2026-12-08/"$arm"/*/result.json
done
```

## What it shows

- No difference on the outcome the harness judges: both arms pass every
  behavior check and every architecture check. These tasks do not separate
  the arms at this model (ceiling effect). This is a finding about the
  benchmark as much as about the plugin.
- One difference, tests: the craftsman arm wrote a test in 10 of 10
  TypeScript runs and in 0 of 10 PHP runs. The bare arm wrote none.
- Cost: the craftsman arm cost 77 percent more (3.32 against 1.88 USD).
  0.92 USD of it is the headless verification the plugin runs, the rest is
  24 more turns.

## REUSE001

REUSE001 is a warning the post-write hook hands to the agent
(`hooks/lib/reuse-map.sh`). `ci/craftsman-ci.sh` does not run the reuse map,
so neither file type committed here can carry it. A search of every file of
the run on the maintainer's machine, transcripts and logs included, found no
REUSE001 in the 10 craftsman TypeScript runs. The run therefore measured no
effect of the reuse map.
