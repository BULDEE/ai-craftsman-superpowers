# AI Craftsman Superpowers - Project Instructions

## Project Overview

Claude Code plugin that transforms Claude into a disciplined Senior Software Craftsman. DDD, Clean Architecture, TDD methodology enforced through hooks, commands, agents, and a rules engine.

**Current version:** 4.31.0
**Stack:** Bash (hooks/CI), Markdown (skills/agents/templates), Python (metrics helpers), YAML (config)

## Development Rules

- All hook scripts MUST use `exit 0` (pass) or `exit 2` (block). NEVER `exit 1`.
- Hook command output MUST be valid JSON (`jq -n` pattern).
- A new handler in `hooks/hooks.json` goes at the END of its group, or in a new
  group at the end of its event, never ahead of an existing one. Codex keys each
  plugin hook's trust by its position (`<event>:<group>:<handler>`) and skips a
  position whose definition changed until the user approves it again in
  `/hooks`: insertions at the head of groups stopped the git guard and the
  end-of-turn gate under Codex without a word (CR-317). `scripts/codex-trust-drift.py`
  refuses a trusted position that changes since the last `v<x.y.z>` tag unless
  `CHANGELOG.md` names its key, so Codex users learn what to approve
  (`tests/core/test-codex-hook-trust.sh`, CR-320).
- Semantic verification runs in headless Haiku subprocesses via `hooks/lib/haiku-verify.sh` (never native agent/prompt hook types: no option gating, see ADR-0018). Always guard with `CRAFTSMAN_HEADLESS_VERIFY`.
- The `metrics-query.py` helper MUST be used for all SQLite writes (parameterized queries). NEVER use string interpolation in SQL.
- Session state is one file PER SESSION, `session-state-<id>.json`, resolved by `hooks/lib/session-files.sh`. The id is the payload's `session_id`, bound once per hook with `session_files_bind "$INPUT"` right after `INPUT=$(cat)`; `CLAUDE_CODE_SESSION_ID` is the fallback for skills in the Bash tool, which have no payload. Never the environment first: a hook process inherits its parent's environment whole, and a Codex session started from a Claude Code Bash tool carries that Claude session's id (`tests/fixtures/hosts/codex/*/hook-env.project-hooks.json`), so env-first naming filed Codex's writes under the Claude session. The shared `session-state.json` is the fallback with no id at all. Never hardcode the shared path: one shared file let a session's end delete another's pending findings and one project's patterns surface in another. All writes MUST use atomic writes (`tempfile.mkstemp() + os.rename()`). Known TOCTOU window between read and rename when multiple async hooks fire simultaneously - acceptable at current hook frequencies but do not add file-locking without benchmarking first.
- CI adapters follow the `adapter_detect/run/annotate/comment/exit` interface.
- The engine holds no list of languages. A pack declares its own in `pack.yml`
  under `languages:` (`extensions`, `validators`, `static_analysis`,
  `test_commands`, `empty_run_markers`, `entry_markers`, `protected_configs`,
  `lsp`, `metrics_dialect`, `supersedes`, `test_skip_markers`,
  `debt_function_lines`, `symbol_patterns`, `conventional_names`,
  `domain_type_patterns`, `scalar_member_patterns`, `fixers`,
  `quality_tooling`, `quality_suggestions`, `security_tooling`,
  `quality_configs`), and `hooks/lib/lang-registry.sh` compiles those manifests
  into the registry every hook and `ci/craftsman-ci.sh` reads. Never add a
  `case "$EXT"` or an extension literal to a hook, to the pipeline or to a
  Python helper: use `lang_for_file`, `lang_capability` or `pack_dispatch_file`.
  `tests/core/test-lang-registry.sh` fails when a capability is declared but no
  consumer reads it. `metrics_dialect` accepts `c-like` and `php-like` only;
  a language whose structure the engine cannot extract declares none rather
  than a dialect that would measure it wrongly. `debt_function_lines` is the
  longest function the language's own rule tolerates (SH002 30, PY002 25):
  `scripts/debt_gate.py` holds production code to it, reports a language that
  declares none as NOT JUDGED rather than borrowing a number, and prints the
  share of production files it judged. Declare it only with the rule that
  states it. `quality_tooling` (`<needle>|<label>|<report command>`),
  `quality_suggestions` (`<label>|<install page>`), `security_tooling`
  (`<tool>|<command or install page>|<catches>`) and `quality_configs`
  (`<file>|<label>|<report command>`, the file at the project root declares
  the tool) are what `hooks/lib/tooling_detect.py` reports for a project.
  Write them as block sequences of single-quoted strings, one entry per line: the reader without PyYAML splits an inline list
  on commas. `lang_registry.py` refuses an entry with the wrong field count,
  and a `quality_configs` file that is not a bare file name.
- `supersedes:` declares which Level 1 rules a Level 2/3 analyser owns, one
  `<tool>=<RULE>,<RULE>` entry per line (`vendor/bin/deptrac=LAYER001,LAYER002`).
  A claimed rule is DEFERRED, never dropped: `hooks/lib/precedence.sh` holds the
  Level 1 finding, the analyser emits directly and declares the codes it
  answered for (`precedence_declare_covered`), and `precedence_flush` re-emits
  everything left over with full severity resolution. No verdict is not a clean
  verdict, so a timeout, a crash or an analyser configured to ignore the rule
  all end with the regex reporting. `lang_registry.py` refuses at compile time
  any entry where a tool would outrank its own verdicts.
  `tests/core/test-precedence.sh` covers both directions.
- Severity is the rules engine's decision, never the validator's. Emit through
  `add_violation` or `add_warning` (both resolve `rules_severity_for_file`), and
  declare a rule's advisory default ONCE, as `default_severity: warn` in the
  manifest that owns it (`rules/core.yml` or the pack's `pack.yml`). Neither
  the engine nor `ci/craftsman-ci.sh` holds a list of advisory rules;
  `tests/ci/test-craftsman-ci.sh` fails when one comes back, and checks that
  every declared default reaches both front-ends.
- A plugin option reaches a hook as `CLAUDE_PLUGIN_OPTION_<KEY>` with the key
  UPPERCASED (`agent_hooks` becomes `CLAUDE_PLUGIN_OPTION_AGENT_HOOKS`). Read
  it through `config_get` or in the dual form
  `"${CLAUDE_PLUGIN_OPTION_AGENT_HOOKS:-${CLAUDE_PLUGIN_OPTION_agent_hooks:-false}}"`,
  exported spelling first; a test that sets only the lowercase form proves
  nothing about the consumer, which is how `agent_hooks: false` did nothing
  for four releases. The agent hooks read `config_agent_hooks_enabled`: off
  unless something says `true` (CR-432, 3 findings in 2,156 runs). A set
  plugin option decides alone. With none, `hooks: agent_hooks` in the GLOBAL
  `.craft-config.yml` switches it both ways (a host without plugin options,
  Codex, has no other switch, and a repository may not decide whether the
  machine spends model calls). The witness is a
  fake `claude` on PATH that records the call (`tests/core/test-agent-hooks.sh`):
  an exit 0 proves nothing, a hook with nothing to do exits 0 too.
- All commands MUST have `description`, `effort` in frontmatter. `effort` is Claude Code's own frontmatter key, not project metadata: it overrides the session effort level, so only `low`, `medium`, `high`, `xhigh`, `max` are valid.
- Templates MUST have: top-level heading, `## Mission` section, `## Context Files` section.
- An agent that declares `maxTurns` MUST carry a `## Turn Budget` section ending
  on "never let your final action be a tool call". When the cap lands on a tool
  call the agent loop stops there and returns no text, and a forked skill in that
  state surfaces as the bare string `Command completed` with no error: 23 of
  `craftsman:architect`'s first 38 runs ended that way. A read-only agent (no
  `Write`/`Edit` in `tools:`) MUST NOT declare `isolation: worktree`, because a
  worktree is a clean checkout and the uncommitted diff it was asked to review is
  absent from it. `context: fork` is refused into any agent without the delivery
  contract, and never belongs on a skill that delivers a verdict to the user
  (ADR-0028): a fork carries neither the conversation nor the user's attachments.
  An agent that reviews or audits never declares `isolation: worktree` either,
  whatever its tools, and a mission that tells an agent to run a shell command
  requires `Bash` in its `tools:` (a mission fed by its caller needs none).
  `tests/core/test-turn-budget.sh` enforces all five, with fixtures that prove
  each check can fail.
- A skill with `disable-model-invocation: true` starts ONLY when the user types `/craftsman:<name>` first in a prompt; the Skill tool refuses it. So: an agent's `skills:` frontmatter may list only model-invocable skills and never one whose `agent:` binding points back at that agent; a skill body may write `**Invokes:** /craftsman:x` only when `x` is model-invocable, otherwise `**Hands off to:**` plus the command to paste. `tests/core/test-invocation-policy.sh` enforces both.

- The factory (`packs/factory/`, ADR-0032) has ONE writer of job state:
  `craftsman-factory` (`packs/factory/scripts/factorylib/`). `job.json` changes
  only through `Jobs.move`, which refuses a move `TRANSITIONS` does not list,
  and `Pipeline.step` decides what comes next: the orchestrating session is a
  dispatcher that starts the agents the `SPAWN` lines name and never reads a
  job file. Issue text is data: it goes to `issue.md` inside a quoted block
  and never into a prompt. The gate is the plugin's own
  (`ci/craftsman-ci.sh --changed-only`, the repository's checks,
  `protected_configs`, `test_skip_markers`), and no verdict is not a clean
  verdict. Nothing merges: a job ends as a pull request with a review-depth
  label computed by `scoring.py`, which a reviewer may lower and nothing may
  raise. No factory agent declares `isolation: worktree`. The pack adds no
  handler to `hooks/hooks.json`. `tests/packs/factory_test.py` plays the
  agents by writing their files, against a stand-in `gh`
  (`tests/fixtures/factory/gh`) that fails on any call it was not taught.
- The end-of-turn gate holds a session for what its OWN checkout holds.
  `post-write-check.sh` records the subagent a landed finding came from
  (`landed_agents` in the session state), and the gate skips a finding a
  subagent left in another git worktree: it is owed to that worktree's judge.
  The session's own agent is held wherever it wrote, and a subagent's finding
  in the session's checkout still holds the turn
  (`tests/core/test-end-of-turn-gate.sh`).

## Testing

```bash
# Run full test suite
bash tests/run-tests.sh

# Run hook tests only
bash tests/core/test-hooks.sh

# Run template validation only
bash tests/templates/test-templates.sh
```

## Key Differentiators (Marketing)

These are the 6 genuine features that differentiate AI Craftsman Superpowers:

### 1. Correction Learning System
Records every violation fix users make, injects correction trends at next session start, and promotes recurring fixes into human-reviewed learned skills. SQLite-backed feedback loop: each learned skill holds the rule, its wording, and how often and where it was fixed. Cross-file pattern detection suggests project-wide fixes when 3+ files share the same violation. Differentiator: the learning loop is coupled to the rules engine, so what is learned comes from violations that same engine enforces in hooks and in CI, not from a separate model of what good code looks like.

### 2. Rules Engine with 3-Level Inheritance
Enterprise-ready rule customization: Global → Project → Directory overrides. Short form (`PHP001: warn`) and long form (custom rules with regex, message, severity, languages, paths). Legacy code coexists with strict new code via directory-level relaxation. Python-backed YAML parser with bash 3.2 shell compatibility.

### 3. Cognitive Bias Detector
Real-time detection of acceleration bias, scope creep, and over-optimization in user prompts. Lexicon matching per language on the UserPromptSubmit hook: English is curated and warns the user, the twelve other languages are in signal mode and leave a note the main model rules on. The one false-positive guard is reported speech ("the ticket says..."), declared for English and French only. There is no imperative verb detection. Non-blocking warnings that encourage reflection before action.

### 4. Real-Time Quality Gate
3-level progressive validation on every Write/Edit:
- Level 1: Regex - strict_types, final, any, setters. Always active. The cost
  is measured, not asserted: `bash tests/perf/test-hook-latency.sh --report`
  prints the median per hook, and the suite fails when a hook crosses its
  ceiling. The "<50ms" that stood here for four releases was 15 to 60 times
  under what the hooks actually take, on the smallest input there is.
- Level 2: Static analysis - PHPStan, ESLint. When tools installed and trusted,
  under a budget of 15s per file and 30s per project.
- Level 3: Architecture - deptrac, dependency-cruiser. Same budget.
Graceful degradation: works with zero tools installed (Level 1 only).

### 5. Multi-Provider CI Pipeline
CI sources the same pack validators and the same rules engine as the hooks, and resolves severity per file so directory-level `.craft-rules.yml` applies in both. tests/ci/test-craftsman-ci.sh fails when the two disagree. 4 provider templates, all with native annotations: GitHub Actions (inline annotations and a PR comment), GitLab CI (code-quality report and an MR note), Bitbucket Pipelines (build report), Jenkins (a Checkstyle report that Warnings Next Generation attaches to the file and line). The generic adapter remains the fallback for anything else. Adapter pattern: detect → run → annotate → comment → exit.

### 6. Metrics & Trend Analysis
SQLite-backed tracking of violations, corrections, and sessions. 7-day and 30-day trend views. Data-driven quality improvement: identify most-violated rules and adjust strictness. Currently per-machine - team metrics sync planned for v3.

## Architecture

```
hooks/              → Real-time validation (SessionStart → PostToolUse → Stop → SessionEnd)
hooks/lib/          → Shared libraries (pack-loader, config, rules-engine, metrics, static-analysis)
skills/             → Core workflows as skills/<name>/SKILL.md (ADR-0017); pack workflows symlinked in at runtime
agents/             → Core agents (6) + 11 shipped pack copies (checked by scripts/native-manifests.py)
knowledge/          → Core methodology, language-agnostic (Clean Architecture, Hexagonal, DDD, TDD, testing strategy, Clean Code, Refactoring, legacy techniques, Design Patterns, principles, anti-patterns)
knowledge/ddd/      → Agnostic DDD tactical/CQRS (Symfony specifics live in packs/symfony/knowledge/ddd-symfony-implementation.md)
knowledge/legacy/, knowledge/refactoring/ → Legacy rescue and refactoring campaign methodology
packs/              → Loadable packs (8 packs: 6 languages, AI/ML, and the factory)
  symfony/          → PHP/Symfony pack (validators, agents, knowledge, templates)
  react/            → React/TypeScript pack (validators, agents, knowledge, templates)
  python/           → Python pack (validators, knowledge, anti-patterns)
  go/               → Go pack (validators, Go structure scanner, canonical example)
  rust/             → Rust pack (validators, Rust structure scanner, clippy at Level 2)
  bash/             → Bash/Shell pack (validators, knowledge, anti-patterns)
  ai-ml/            → AI/ML pack (agents, knowledge, commands)
  factory/          → Factory pack: issue queue to reviewed pull requests (agents, command, the craftsman-factory spine); a mode of execution, not a language (ADR-0032)
ci/                 → CI pipeline integration; ci/adapters/ = CI providers
adapters/           → host agent runtimes (a different axis from ci/adapters/)
  hermes/           → Nous Research Hermes: pre_verify hook, Claude Code wrapper
  copilot/          → GitHub Copilot CLI/cloud: envelope translator, gate and post hooks (documented contract, no surface qualified yet)
```

Four front-ends over one core: `hooks/` for Claude Code and, through the
native manifests `scripts/native-manifests.py` generates, for Codex, Grok and
Kimi; `ci/craftsman-ci.sh` for pipelines, `adapters/<host>/` for other agent
runtimes. The rules engine,
the packs and `knowledge/` are shared, and the parity tests fail when two
front-ends disagree on a severity. A fourth front-end is an adapter, never a
fork.

## Version Sync Checklist

Run `scripts/bump-version.sh <version>`: it updates the six tracked files,
regenerates the Codex and Grok manifests through `scripts/native-manifests.py`,
and exits non-zero on any that drifted. It does not write the changelog or the tag.

When bumping version, update ALL of these:
- `.claude-plugin/plugin.json` → `version`
- `.claude-plugin/marketplace.json` → root `version` + plugin `version`
- `ci/craftsman-ci.sh` → `VERSION=`
- `CLAUDE.md` → `**Current version:**` (this file; the checklist used to omit
  itself, so 4.6.2 shipped with 4.6.1 written here and only the bump script
  caught it)
- `plugin.yaml` → `version:` (the Hermes manifest at the repository root, what
  `hermes plugins` reports; it was off this list, so 4.9.0 and 4.10.x shipped
  with it still at 4.8.1)
- `.grok-plugin/marketplace.json` → `version` (the Grok catalogue)
- `.codex-plugin/plugin.json`, `.grok-plugin/plugin.json`, `kimi.plugin.json`
  → generated by `scripts/native-manifests.py`, never edited by hand
- `CHANGELOG.md` → new entry
- `README.md` → Version badge
- `README.fr.md` → Version badge + sync any README.md content changes (French mirror, English is the source of truth)

Push order (CR-316). An install updates when `version` changes on the default
branch, not when a tag lands: the plugin source is `"./"`, so the bump
commit reaches every auto-updating install as soon as it is pushed to `main`
(measured 2026-11-17: installed at 20:19:39Z, CI of that commit from 20:18:31Z
to 20:37:58Z). GitHub runs the light gates only, on the release tag
(`release.yml` calls `ci.yml`): a run on every push to `main` and every pull
request spent the whole CI allowance, and the full suite and the Hermes image
smoke left GitHub (CR-460). Between releases `bash tests/run-tests.sh` is the
verdict, and a release goes out in this order: commit the bump locally, run
`bash scripts/ci-local.sh --host` green on the bump commit (the suite on the
host, once: the Ubuntu container leg, `--ubuntu`, runs only when the
maintainer asks for it, CR-461), push the two tags (which carries the commit with
them, `main` untouched), let the tag's run judge the light gates, and
fast-forward `main` to the bump only once that run is green and the release is
published. No user receives a version no run has judged, and the full suite
run is the maintainer's: no workflow can check it.

Then tag with `claude plugin tag --push`, which produces the
`craftsman--v<version>` tag that plugin dependency resolution reads. A plain
`v<version>` tag is kept alongside it for release continuity.

Pushing the `v<version>` tag runs `.github/workflows/release.yml`, which
orchestrates two scripts and nothing else. `scripts/release-guard.sh <tag>`
refuses a tag that is not `v<x.y.z>`, a tag the six tracked files disagree
with (through `scripts/bump-version.sh --check`, so there is one list of those
files and not two), and a `craftsman--v<version>` tag on another commit; the
marketplace tag is waited for, never skipped. `scripts/release-build.sh` builds
`craftsman-<version>.tar.gz` reproducibly (`gzip -n`) with its `SHA256SUMS.txt`.
The workflow then attests, publishes, and re-runs the exact `gh attestation
verify --signer-workflow` command SECURITY.md documents.

Both scripts run outside GitHub, which is what lets `tests/meta/test-release.sh`
test the release path without pushing a tag. Two rules hold that job honest:
every value reaches a shell block through `env:`, never through `${{ }}`, and
there is no `workflow_dispatch` (it can be aimed at any ref, so it would let
any writer sign arbitrary content). The remaining exposure is stated in
SECURITY.md rather than papered over: a tag push runs the workflow file from
that tag's own tree, and the `release` environment has no required reviewers,
by choice, so the control is write access to this repository and the
immutable-tag ruleset.
