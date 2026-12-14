# Outcome ablation on the reworded p12 task, 2026-12-10

What the [paired run of the same day](../2026-12-10-p12-reworded-paired/README.md)
could not say: which part of the plugin makes the craftsman arm build the
value object. Ten craftsman runs with the plugin as shipped except for one
thing: the session-start hook sends no text to the model. Every figure below
is computed from the `result.json` files in this folder, except where the
paired run is named.

## Run

| | |
|---|---|
| Commit | `6cc9154` on `main`, in a scratch checkout with one line changed |
| Change | `BUDGET=0` in place of `BUDGET=$(config_session_start_max_chars)` in `hooks/session-start.sh` |
| Command | `benchmarks/outcome/run.sh --arm craftsman --runs 10 --tasks 'p12-*'`, from that checkout |
| Model | `claude-sonnet-5-5`, through the script's default alias `sonnet` |
| Claude Code | 2.1.341 |
| Jobs | 4 parallel |
| Turn cap | 40 |
| Start | 2026-12-10T12:02:13Z |
| End | 2026-12-10T12:04:52Z |
| Total cost | 2.64 USD |

A budget of 0 is the hook's own off switch (CR-361): the model gets nothing,
the terminal still shows the status, and every other hook runs as shipped.
The maintainer approved the spend before the run.

The instrument was checked on both sides of the spend. Before: run by hand on
a session-start payload, the changed hook returns no `additionalContext` and
the shipped one returns 1,957 characters that name value objects. After: in
the ten transcripts the session-start hook ran and no session-start context
reached the model.

`craftsman/<task>.<k>/` holds, for run `k` of the task, the `result.json`
`score.sh` wrote and the `craftsman-ci.json` verdict it read. Transcripts,
logs and the scratch repositories stay on the maintainer's machine.

## Per arm and per task

What `bash benchmarks/outcome/summarize.sh benchmarks/outcome/runs/2026-12-10-p12-ablation`
prints, unedited. `tests/meta/test-outcome-bench.sh` fails when the two
disagree.

| Arm | Tasks | Behavior pass | Arch pass | Both pass | Blocking left | Runs with blocking | Warnings | No verdict | Runs with a test | Runs with characterization | Cost USD | Turns |
|-----|-------|---------------|-----------|-----------|---------------|--------------------|----------|------------|------------------|----------------------------|----------|-------|
| craftsman | 10 | 2 | 10 | 2 | 0 | 0 | 0 | 0 | 0 | not measured | 2.64 | 40 |

| Arm | Task | Runs | Behavior pass | Arch pass | Both pass |
|-----|------|------|---------------|-----------|-----------|
| craftsman | p12-vat-number | 10 | 2 | 10 | 2 |

## What it shows

- Without the session-start text the craftsman arm passes 2 of 10 runs. With
  it, on the same commit, day and Claude Code, it passes 10 of 10: Fisher's
  exact test gives p about 0.0007. Against the bare arm at 0 of 10, 2 of 10
  is not a significant difference (p about 0.47).
- So on this task the effect comes from the text the plugin injects when a
  session starts, not from the write gate. The run removed the whole text
  (status, write ladder, command routing): which sentence carries the effect
  is not isolated.
- The write gate said nothing in any of the ten runs. Every file was written
  through Bash, with no Write and no Edit call in the ten transcripts, and no
  Bash result carried the list of files it changed, so `post-write-check.sh`
  judged none of them (CR-442). TEST001 never fired, and no run wrote a test.
- The ten runs took 40 turns, 4 each, the pace of the bare arm. The paired
  run's craftsman arm took 63.
- One task, one language, ten runs.
- Cost: 0.26 USD a run, 0.03 USD of it the headless verification.
