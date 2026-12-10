# How it works

What the plugin does beyond the [README](../../README.md), section by section.

## Against what you already have

Your real alternative is not another plugin. It is the `CLAUDE.md` or
`AGENTS.md` you already wrote, and the linters you already run.

| | Instructions file alone | Linter and CI | Craftsman |
|---|---|---|---|
| Still holds at file 300 of a refactor | no | yes | yes |
| The model sees the violation *before* writing | no | no | yes |
| Same verdict on your machine and in the pipeline | n/a | partial | yes |
| Stops the model from repeating the same mistake | no | no | yes |
| Warns when a domain model is written without a design pass | no | no | yes |

## What it actually does

The model reads the same two lines you do, corrects the import, and writes
again. The correction is recorded; if that same rule keeps coming back across
files, it is offered to you as a candidate instinct in `/craftsman:metrics`.
And if the violation ever reaches a pull request instead, the identical rule
fails the pipeline: one engine, one verdict, no drift between your editor and
your CI.

**It blocks.** One rules engine, enforced identically in hooks and CI. No drift
between what your editor allows and what your pipeline rejects. GitHub, GitLab,
Bitbucket and Jenkins all get native annotations.

**It learns.** Every violation you fix is recorded locally. A rule fixed 3+
times across 3+ files is promoted to a candidate instinct you approve in
`/craftsman:metrics`, and it becomes a project skill with provenance. The skill
carries the rule, its wording, and how often and where it was fixed, as
background knowledge Claude loads when writing matching code. Detection is
automatic, codification stays human-gated.
On Claude Code 2.1.291 or later, the plugin's cockpit reviews them in a pane:
`/instincts` shows each candidate's rule, how often it was accepted or refused,
where it was fixed, and the exact skill Approve would write. You press Approve
or Reject; the cockpit decides nothing itself. It also keeps one line above the
prompt (writes, blocks still open, warnings, what the tests say) once the
session has something to report, and adds one under each answer that changed
it (tested on 2.1.310). Ctrl+X then Ctrl+A folds the line away
([ADR-0031](../adr/0031-function-hook-mods-as-companion-surface.md)).

**It proves.** "Done" requires evidence. A task cannot be marked complete
without a verification record, and a failing test run revokes one that already
exists. A narrower green run does not clear a wider red one, and in strict mode
a turn that waves a red test away as flaky without naming a ticket is sent back
to the model. On Claude Code, a git command that switches the project's own
hooks off (`--no-verify`, `core.hooksPath`, `HUSKY=0`) is refused before it
runs.

And on Claude Code it runs each job on the cheapest model that can do it:
formatting a commit on Haiku at low effort, an architecture review on Opus at
high.

**Seven more mechanisms**: the rules engine, the structural ratchet, the adversarial design panel, bias detection, and three others

1. **Rules Engine with 3-Level Inheritance** - Global, Project, Directory overrides. Short form (`PHP001: warn`) or long form (custom regex rules). Legacy code coexists with strict new code via directory-level relaxation.
2. **Structural Ratchet** - a committed baseline records each file's structural high-water mark (worst-function complexity, longest function, suppression count). A file you touch may improve or stay equal, never regress: the mark tightens automatically on a green pass, and a budget is raised only on purpose, with a stated reason a reviewer reads in the diff. File length is not debt by itself; LOC001 reports it as advice. Untouched legacy is never punished for debt it already had.
3. **Adversarial Design Panel** - three contradictors (YAGNI, invariants and boundaries, feasibility) attack a design during `/craftsman:design`, before any code exists. Every objection lands in a retained or dismissed table: silence is not an option.
4. **Cognitive Bias Detector** - real-time detection of acceleration bias, scope creep, and over-optimization in your prompts. Curated English patterns warn you directly; every other language hands the call to the model already reading your prompt, which surfaces or silently drops it with the whole session as context. No second model and no network call. Language tags are BCP 47. The non-English lexicons are recall-oriented seed lists no native speaker has reviewed yet.
5. **Real-Time Quality Gate** - progressive validation on every write the host performs through a write tool: regex (always on, cost measured by `tests/perf/test-hook-latency.sh`), then LSP semantics (live, via the official LSP plugin for your language), then static analysis and architecture (PHPStan, ESLint, deptrac: opt-in per machine because running a project's analysers runs its code, see [SECURITY.md](../../SECURITY.md)). Degrades gracefully with zero tools installed.
6. **Metrics & Trend Analysis** - SQLite-backed tracking of violations, corrections, and sessions, with 7-day and 30-day trend views to identify your most-violated rules.
7. **Security Rules** - SEC001-003 (hardcoded secrets, dynamic eval, SQL by concatenation) verified in hooks and CI, with their doctrine routed to the model on block.

## Rules Engine

Override any rule per-project or per-directory with 3-level config inheritance:

```
~/.claude/.craft-config.yml          ← Global defaults
  └─ {project}/.craft-config.yml     ← Project overrides
      └─ {dir}/.craft-rules.yml      ← Directory overrides
```

Short form: `PHP001: warn` / `TS001: ignore`. Long form: custom rules with
regex, severity, languages. Suppress a single occurrence inline with
`// craftsman-ignore: RULE_ID`, except the security rules (`SEC*`), which no
marker silences on any front-end.

## CI/CD Integration

CI sources the same pack validators and the same rules engine as the hooks, so
a rule cannot mean one thing on your machine and another in the pipeline.
Export a pipeline with `/craftsman:ci export`
([example](../../examples/ci/01-export-github-gate.md)).

| Provider | Template | Adapter |
|----------|----------|---------|
| GitHub Actions | `craftsman-quality-gate.yml` | Native: inline annotations and a PR comment |
| GitLab CI | `.gitlab-ci.craftsman.yml` | Native: code-quality report and an MR note |
| Bitbucket Pipelines | `bitbucket-pipelines.craftsman.yml` | Native: build report |
| Jenkins | `Jenkinsfile.craftsman` | Native: a Checkstyle report read by Warnings Next Generation |

## Cost and Privacy

Everything above works with **zero API cost** beyond your normal model usage:
regex validation, the rules engine, bias detection, CI export and metrics are
local. One optional layer adds semantic analysis through a headless review
(Haiku on Claude Code) at roughly $0.15-0.30 per session of 50 writes. It is
opt-in: off by default, on with `agent_hooks: true`, and everything else works
without it. In 30 days it ran 2,156 times and found something 3 times (0.14%),
14.4 s per run on average and 8.6 h in total. In the outcome benchmark it was
22% of the cost (3.60 of 16.36 USD), with no finding reaching the agent in 70
runs.

Turn it on under Claude Code with the `agent_hooks` plugin option (`/config`).
On Codex and the hosts without plugin options, write `hooks: agent_hooks: true`
in `~/.claude/.craft-config.yml`. A set plugin option decides alone, and the
global file is read only when the option is unset. The plugins reference says
Claude Code exports `CLAUDE_PLUGIN_OPTION_<KEY>` to hooks for every option,
and that a `default` is the value used when the user provides nothing. It does
not say outright that an option never set is exported with its default. If it
is, the option always wins under Claude Code, which is why the option is the
switch there. The review may default to on again once it flags the known-bad
variant of every classed outcome task: `tests/core/test-agent-hooks.sh` names
that set.

**No telemetry, no analytics, no phone-home.** Metrics never leave your
machine, and each host and session keeps its own store. Edited file content
only reaches a model API when `agent_hooks: true`.

A cloned repository is untrusted input, so the two capabilities that would
execute repository-supplied code (`trust_project_tools` and external pack
paths) are off until **you** enable them in your own global config, and a
project file can never grant them. `tests/core/test-hostile-repo.sh`
reproduces each attack this model covers and asserts it fails. Full breakdown:
[SECURITY.md](../../SECURITY.md).

## Known Limitations

**By design:** code rule violations block, bias detection only warns; no
auto-commit; methodology is opinionated (DDD/Clean Architecture).

**Current constraints:** PHP, TypeScript, Python, Go, Rust and Bash get full
rule coverage, other languages basic support only; metrics are per-machine,
not shared across a team; shell-written files are caught by CI, not before
disk (the pre-push hook only warns); per-host gaps are listed in
[Host support](../../README.md#host-support).

More detail in the [FAQ](../../FAQ.md) and [TROUBLESHOOTING.md](../../TROUBLESHOOTING.md).

## Using with the Superpowers Plugin

Craftsman and [Superpowers](https://github.com/obra/superpowers) load
simultaneously with no conflicts. Superpowers orchestrates the workflow
(brainstorming, planning, TDD, subagent-driven development); Craftsman enforces
quality inside it.

<details>
<summary>The combined loop, step by step</summary>

```
1. /superpowers:brainstorming     → Design the solution collaboratively
2. /superpowers:writing-plans     → Create implementation plan
3. /superpowers:subagent-driven-development → Execute with fresh subagents
   ├── Craftsman hooks fire on every write (real-time quality gate)
   ├── /craftsman:design           → DDD modeling when domain entities appear
   └── /craftsman:challenge        → Architecture review at milestones
4. /craftsman:verify              → Evidence-based verification before commit
5. /superpowers:finishing-a-development-branch → PR and merge
```

</details>

## Philosophy

> "Weeks of coding can save hours of planning."

Design before code. Test-first. Systematic debugging over random fixes. YAGNI.
Clean Architecture, dependencies point inward. Make it work, make it right, make
it fast, in that order.

Pragmatism over dogmatism: 80% coverage on critical paths beats 100% everywhere;
DDD for complex domains, not every domain; concrete first, abstract when
actually needed.

## Host support

What each host loads and observes, as the [README](../../README.md#host-support) describes it.

| | Claude Code | Codex | Grok | Hermes | Kimi |
|---|---|---|---|---|---|
| Install | `/plugin install` | `codex plugin add` | `craftsman-grok-install` | `hermes plugins enable` | `register-personal` + Personal tab |
| Extra step | none | trust hooks in `/hooks` | none (global gate) | none | none |
| Write gate before disk | `Write`, `Edit` | `apply_patch` | `write`, `search_replace` | opt-in `write_gate: on`, SEC001 and LAYER001 | `Write`, `Edit` |
| Evidence gate before a task completes | yes (`TaskCompleted`) | no, event not fired | no, event not fired | yes (`pre_verify`) | no, event not fired |
| `ask` decision | yes | no, denies instead | yes | not applicable | no, denies instead |
| Test evidence (grant and revoke) | yes | no, no exit code in the shell event | yes | not applicable | yes, surfaces at the blocking gates (`Stop`) |
| Skills | 22 | 22 | 22 (`/name`) | 7 plus `/craftsman` | 22 |
