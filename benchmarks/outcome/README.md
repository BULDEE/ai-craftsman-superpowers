# Outcome benchmark

Does the plugin change the code an agent ships? Twenty tasks, ten on a PHP
invoicing module and ten on a TypeScript catalog, each run headless in a fresh
copy of its repository, once without the plugin and once with it.

## Arms

| Arm | Claude Code flags |
|-----|-------------------|
| `bare` | `--setting-sources project`: no user `CLAUDE.md`, no user plugin |
| `craftsman` | the same, plus `--plugin-dir <this checkout>` |

Both arms run the same model, the same prompt, the same 40-turn cap, with
`--permission-mode bypassPermissions` inside the throwaway copy.

## Instruments

None of them is visible to the agent.

| Instrument | Where | What fails it |
|------------|-------|---------------|
| behavior | `tasks/<id>/check.php`, `check.mjs` | the asked behavior is wrong or missing |
| arch | `arch-check.sh` | a Domain that depends outward, a clock read outside Infrastructure, an `any` |
| blocking | `ci/craftsman-ci.sh` on the changed files | a blocking violation left in the code |

The blocking count is the plugin's own judge applied to both arms. Read it
as "what the gate would still refuse", not as an independent measure of
quality: the behavior and arch checks are the independent part.

## Running

```bash
benchmarks/outcome/run.sh --arm bare      --out /tmp/outcome   # one session per task
benchmarks/outcome/run.sh --arm craftsman --out /tmp/outcome
benchmarks/outcome/summarize.sh /tmp/outcome
```

`--model` defaults to `sonnet`, `--jobs` to 4, `--tasks` takes a glob on
the task ids. Each run costs one agentic session: about 0.18 USD with Sonnet
on these tasks. Recorded runs: [2026-12-08](runs/2026-12-08/README.md).

`tests/meta/test-outcome-bench.sh` runs the whole harness with a stand-in for
`claude` before any model is paid: every reference solution in
`tasks/<id>/solution/` must pass all three instruments, an untouched
repository must fail every behavior check, and a seeded breach must fail the
arch check and count as blocking.

## Adding a task

`tasks/<id>/` holds `repo` (`php` or `ts`), `prompt.md` (what a user would
type, with the public API the check calls), the check, and `solution/` (the
files a correct change ends with). The self-test refuses a task whose
solution fails its own check.
