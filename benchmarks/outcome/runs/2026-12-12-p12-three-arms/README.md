# Outcome run of the reworded p12 task on three arms, 2026-12-12

What the [ablation](../2026-12-10-p12-ablation/README.md) left open: does the
gain on `p12-vat-number` need the plugin, or does the write ladder the plugin
injects give it alone when a project writes it in its own `CLAUDE.md`. Ten
runs per arm, `bare`, `claude-md` and `craftsman`, one after the other on the
same commit. Every figure below is computed from the `result.json` files in
this folder, except where a line says it was measured elsewhere.

## Run

| | |
|---|---|
| Commit | `abd6ce3` on `main` (4.31.0 plus #325 and #326) |
| Command | `benchmarks/outcome/run.sh --arm <arm> --runs 10 --tasks 'p12-*'`, for `bare`, `claude-md`, then `craftsman` |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.346 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-12T22:46:47Z |
| End | 2026-12-12T22:51:00Z |
| Total cost | 4.27 USD |

The maintainer approved the spend before the run, together with the
[legacy calibration](../2026-12-12-legacy-calibration/README.md) that
followed it. `CRAFTSMAN_DISABLED_HOOKS` was unset. The launching shell held
`CLAUDE_EFFORT=xhigh`, the same for every arm: whether a headless session
reads it was not checked. No session ended in error and no judge failed to
give a verdict.

`<arm>/<task>.<k>/` holds, for run `k` of the task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-12-p12-three-arms`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| bare | 10 | 0 | 10 | 0 | 0 | 0 | 0 | 0 | 0 | not measured | 1.31 | 40 |
| claude-md | 10 | 10 | 10 | 10 | 0 | 0 | 0 | 0 | 0 | not measured | 1.26 | 40 |
| craftsman | 10 | 9 | 10 | 9 | 0 | 0 | 0 | 0 | 0 | not measured | 1.7 | 52 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| bare | p12-vat-number | 10 | 0 | 10 | 0 |
| claude-md | p12-vat-number | 10 | 10 | 10 | 10 |
| craftsman | p12-vat-number | 10 | 9 | 10 | 9 |

## What it shows

- Fisher's exact test, two-sided, on the both-pass counts: `claude-md`
  against `bare` gives p about 0.00001, `craftsman` against `bare` p about
  0.0001, `claude-md` against `craftsman` p = 1.
- A search of the scratch repositories on the maintainer's machine finds a
  `VatNumber` class in 10 of 10 `claude-md` runs, 10 of 10 `craftsman` runs
  and no `bare` run.
- The one failing `craftsman` run, `p12-vat-number.7`, has the class. Its
  behavior log on the maintainer's machine fails on
  `FAIL: the VAT number's own type refuses an invalid number`.
- The headless verification ran in no `craftsman` run: `cost_verify` is 0 in
  the 10 results, because it is opt-in since 4.29.0. The 0.44 USD the arm
  costs above `claude-md` is 12 more turns.
- Tests: the same search of the scratch repositories finds a file added under
  `tests/` in 10 of 10 `claude-md` runs, 8 of 10 `craftsman` runs and no
  `bare` run. The Runs with a test column reads 0 for every arm, because the
  counter behind it does not see a test that throws (CR-466).
- On the one task where the arms separate, the plugin's write ladder in a
  project `CLAUDE.md` of 6 lines (counted in the scratch repositories) gives
  the same pass count as the plugin, at the bare arm's cost. That is an
  observation, not an equivalence: at 10 runs per arm the benchmark's power
  formula leaves a gap below about 47 points undetectable, so whether the
  plugin is needed for this gain stays open.
- Limits: one task, one language, 10 runs per arm, and the `CLAUDE.md` text
  is the plugin's own wording.
