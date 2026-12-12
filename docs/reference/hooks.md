# Hooks Reference

The plugin uses Claude Code hooks to automatically enforce code quality rules. Hooks run as shell scripts and agent prompts triggered by Claude Code events.

**12 hook events wired** on Claude Code, every handler with its own `statusMessage` (the spinner text on Claude Code, the details and running text in the Codex hooks UI, whose row titles stay "Hook N" by that UI's own choice); a host loads what it loads, and `hooks/host-capabilities.json` records it per host from the host's own schema (Codex 0.154.0 loads neither `TaskCompleted` nor `PostToolUseFailure`, so the evidence gate at task completion and failure tracking with test-failure revocation are not active there, which `/craftsman:healthcheck` states rather than counts). Documented below as two groups by what the hook checks: deterministic quality-gate scripts, and headless-Haiku semantic checks ([ADR-0018](../adr/0018-native-prompt-agent-hooks.md)).

## Hook Events

### Command Hooks

| Event | Hook | Purpose |
|-------|------|---------|
| SessionStart | `session-start.sh` | Initialization, config loading, first-run detection |
| PreToolUse | `config-protection.sh` | Refuse writes that would tamper with plugin configuration; reads a Write/Edit `file_path` or every file a Codex `apply_patch` names. The matchers stay Claude's names (`Write|Edit`, `Bash`): every host measured maps them to its own tools (Codex `apply_patch`, Grok `write`/`search_replace`/`run_terminal_command`), and the hook receives the host's name, which `hooks/lib/write_mirror.py` reads through one table (`WRITE_TOOL_KINDS`) |
| PreToolUse | `pre-write-check.sh` | Judge the would-be file **before** it lands, through the same pack validators post-write runs, on a mirror of the workspace; a multi-file patch is judged file by file and refused as a whole |
| PreToolUse | `pre-push-verify.sh` | Warn on `git push` from a session with no verification evidence; reads no file, always exits 0, the push is allowed ([ADR-0023](../adr/0023-deterministic-verification-loop.md), Amendment) |
| PreToolUse | `git-bypass-guard.sh` | Refuse a git command that switches the project's own hooks off: `--no-verify` on any subcommand, `git commit -n`, `-c core.hooksPath=...` and `--config-env`, `git config core.hooksPath <dir>`, `HUSKY=0`, `SKIP=...`, `LEFTHOOK=0`, and `git stash` in the same command as `git commit`. `permissionDecision: deny` with the reason; `hooks/lib/git_bypass.py` reads the command token by token, so a quoted `--no-verify` in a commit message is not one. Runs under `if: "Bash(git *)"`, which the hooks reference calls best effort: `env git ...` and `sh -c` are not seen. `onFailure: block` |
| PreToolUse | `shell-write-mark.sh` | Leave an empty mark, `<git dir>/craftsman/bash-<tool_use_id>`, before every Bash call, so post-write can find what the command wrote when the host lists nothing. It acts on `Bash` only, prints nothing, always exits 0, starts no python3, and sweeps its marks older than a day |
| PostToolUse | `post-write-check.sh` | Validate file **after** write (all rules); one run per file for a Codex `apply_patch`, and for each file a Bash command changed: listed by Claude Code (`tool_response.bashEditDiff`), or found by `git status` since the call's mark |
| PostToolUse | `post-bash-test-verify.sh` | A passing test run (Bash, or the TaskOutput that ends a background run) grants verification evidence; the result is decoded per host by `lib/tool_result.py`, and a host whose event carries no exit code (Codex) grants and revokes nothing. A background run the model never polls with TaskOutput fires no hook event and stays pending |
| PostToolUseFailure | `post-bash-test-verify.sh` | A failing test run is this event on Claude Code (`error: "Exit code N"`); it stays outstanding until a run that adds no argument to it passes (`lib/test_scope.py`): the failing test passing alone, or another suite passing, grants nothing, because a filter, a path or a test name may have narrowed the run (CR-289). It revokes the evidence whenever the failing command ENDS on a test runner, because after such a failure "the suite passed in this session" is no longer a claim this layer can make, and doubt must revoke what gates a push. The session is woken (exit 2, "REGRESSED") only when the runner is the whole command: which command failed in `cd api && pytest` is not knowable from here, so that one revokes quietly and says how to grant the evidence again |
| TaskCompleted | `task-completed-verify.sh` | Evidence gate: block a task from being marked complete without verification ([ADR-0023](../adr/0023-deterministic-verification-loop.md)) |
| UserPromptSubmit | `bias-detector.sh` | Detect cognitive biases in prompts |
| Stop | `end-of-turn-gate.sh` | Synchronous (CR-259). While a blocking finding that a write of this session left on disk is still there, the turn gets `decision: "block"` with each file and rule named: strict blocks, moderate warns (`systemMessage`), relaxed is silent, and `stop_hook_active` turns a second block into a warning. It reads `landed_violations` in the session state, which only post-write fills (replaced on every write of the file), so a pre-write refusal that never landed, a file deleted since and a finding the file held before the session (CR-306) never hold the turn |
| Stop | `test-dismissal-guard.sh` | Synchronous. While a red test run is outstanding (see `post-bash-test-verify.sh`), a last message that waves it away (flaky, intermittent, known, pre-existing, unrelated, green alone) and names no ticket gets `decision: "block"` with the red runs named: strict blocks, moderate warns (`systemMessage`), relaxed is silent, and `stop_hook_active` turns a second block into a warning so the turn is never looped. The words are the `TEST_DISMISSAL` category of `lib/bias-patterns/<lang>.conf`; Claude Code and Codex both send `last_assistant_message` and `stop_hook_active` on Stop |
| SubagentStart | `subagent-start.sh` | Synchronous. Puts the write ladder, then the project's blocking rules resolved by the rules engine, into the subagent's context before its first prompt (rules capped near 1,500 characters, Layers and Security first, computed once per session). Agent types in `context_budget.subagent_digest_skip` (default `Explore,Plan,claude-code-guide`) write nothing and get nothing |
| SubagentStop | `subagent-quality-gate.sh` | Apply the quality gate to work produced by a subagent | Reads `agent_transcript_path` (the subagent's transcript; `transcript_path` on this event is the parent's) and judges nothing when it is absent, which is the Codex case
| PreCompact | `pre-compact-save.sh` | Carry open findings and red test runs into the compaction summary (its stdout is the summary instruction) |
| UserPromptExpansion | `skill-usage.sh` | Note a craftsman skill the user typed, for `sessions.skills_used` (a `PreToolUse` handler on `Skill` notes the ones the model calls) |
| SessionEnd | `session-metrics.sh` | Record session summary to metrics database |

All 12 wired events are listed above. `exit 2` blocks the action; `exit 0`
passes. Strictness (`strict` / `moderate` / `relaxed`) decides whether a given
finding blocks or only warns.

### Agent Hooks (v1.3.0+)

## What the write gate does not see

The gate judges the host's WRITE tools (`Write`, `Edit`, `apply_patch`,
`write`, `search_replace`, `write_file`, `patch`). A file written by a shell
command the model runs is not one of them: `printf '<?php ...' > src/Domain/Order.php`
lands with every hook enabled and trusted (measured on Codex 0.154.0,
2026-09-20, with the plugin installed natively). The Bash hook receives a
command line, not a file, and refusing on a regex over command lines would
block `sed` in a Makefile and miss `python3 write.py`. What catches those
writes is the layer that reads the tree rather than the call: the post-write
validation of files the session touched, and `ci/craftsman-ci.sh` on the diff.

Claude Code 2.1.269 and later can name those files. When it records the
changes of a Bash command, its PostToolUse payload carries
`tool_response.bashEditDiff.changedFiles`, and `post-write-check.sh` judges
each listed file that still exists exactly as it judges a Write, the verdict
going back to Claude under the file's path. Recording is on in bypass and auto
mode; in the other modes only with `"bashEditDiffEnabled": true` in user or
managed settings, which a plugin cannot set (measured on 2.1.304: bypass mode
without the setting sent no list, with it every writing command did). The host
documents the list as best effort and in public beta, to find what to review
rather than to enforce a policy: the file is already on disk, so this is a
review after the fact, and the pre-write gate stays the only refusal before
the disk. Files Git ignores, submodules and background commands are never
listed. A Bash call that changed nothing leaves the hook before any library
loads (`tests/core/test-host-payloads.sh` counts its python3 starts: zero).

When the host lists nothing, the hook finds the files itself, in a Git
repository only. Before every Bash call, `shell-write-mark.sh` leaves an
empty mark at `<git dir>/craftsman/bash-<tool_use_id>`, in the Git directory
of the worktree that holds the session's directory. After the call,
`post-write-check.sh` takes every file `git status` reports (untracked ones
included, ignored ones never) that is a regular file strictly newer than the
mark, keeps the languages a loaded pack claims, and judges each one like a
listed file. The mark is then removed. When the host does list files, that
list is used alone and nothing is scanned, so each file gets one verdict. A
file dirty before the command and not written by it is older than the mark,
so it is not judged again. A file a git operation brings (`git stash pop`,
`merge`, `pull`, `rebase`, `checkout <ref> -- <path>`) is not a write of the
session and is not judged: its content is already an object git holds (`git
hash-object` then `git cat-file --batch-check`, two processes for the whole
list), the conflicted file of a merge included. That rule holds whether the
host lists the files or the hook finds them (CR-452): a host list the rule
empties is still used alone, and nothing is scanned. When git cannot answer
for a listed file (outside a Git repository, or a git process that fails),
every listed file is judged. In a directory that is not a Git repository no
mark is written, and with no host list nothing is judged. `/craftsman:healthcheck` reports it
in its `shell-writes` row, with what to do. Known limits:

- Strict `-newer` misses a write made in the same timestamp tick as the mark,
  on a filesystem with one-second timestamps. APFS and ext4 keep nanoseconds.
- Two Bash calls running in parallel each see the other's writes, so a file
  can get two verdicts.
- A command that exits non-zero fires PostToolUseFailure, not PostToolUse, so
  its writes are not judged, and its mark is swept after a day.
- A file the command commits itself is no longer dirty, so it is not judged.
- A file whose content git already holds is not judged either: a plain copy
  of a committed file, or a file the command wrote and then `git add`ed.
  Both limits hold whether the host lists the files or the hook finds them,
  by choice: one event gets one rule whichever path reports it. The case was
  100 of 4,835 shell writes of a source file in 30 days of transcripts
  (about 2 percent), and telling it from a pulled file needs the HEAD from
  before the command.
- The healthcheck reads user settings only, not managed settings, for
  `bashEditDiffEnabled`.

`pre-push-verify.sh` is not that layer: it reads no file and only warns when
the session holds no verification evidence.

Delivery of a background verdict is the host's, and not every host has one.
Claude Code wakes the session on exit 2 (`asyncRewake`). Codex cancels
unfinished background hooks at shutdown and does not wake an idle session, so
a verdict that must be acted on belongs in a synchronous gate there, never in
an async hook that assumes a continuation.

Agent hooks run a model for semantic analysis beyond regex patterns. The backend is a boundary chosen once per hook run by `semantic_backend` (`CRAFTSMAN_REVIEW_BACKEND`, then `review: backend:` in the global `.craft-config.yml`, else auto: `claude -p` when `claude` is on PATH, `codex exec` read-only and ephemeral when `codex` is, else none). The prompts, the shape filter on the reply and the telemetry are shared; `unavailable` and `failed` are recorded as such and never read as clean, and every `haiku_runs` row names the backend that answered (a review Claude answered from a Codex session is not a Claude Code session). Delivery is the host's: Claude Code wakes the session on exit 2 (asyncRewake); Codex delivers a background hook's output at its next safe point and does not wake an idle session. Agent hooks:

| Event | Agent | Model | Purpose | Timeout |
|-------|-------|-------|---------|---------|
| PostToolUse | DDD Verifier | Haiku | Layer violations, aggregate boundaries, value objects, naming | 30s |
| Stop | Sentry Context | none (no model call) | With `agent_hooks` on (off by default) and `sentry_org` set (the plugin option, else the global `~/.claude/.craft-config.yml`, never a project file), asks for Sentry error context on the files this session wrote (the write log post-write-check.sh keeps; a Stop payload names no file). The request is shown to the user at Stop and handed to the model as `additionalContext` on the next UserPromptSubmit, once: a Stop hook has no model-visible channel on either host short of forcing a continuation | 30s |
| Stop | Final Reviewer | Haiku | Architecture validation before session end (strict mode only) | 30s |

**DDD Verifier** checks:
1. Layer violations (semantic, not just regex)
2. Aggregate boundary crossings
3. Missing Value Objects (primitive obsession)
4. Non-domain naming in Domain layer

There is no Project Analyzer hook any more: `hooks/hooks.json` wires no
`InstructionsLoaded` handler. Agents get the resolved doctrine, the codemap,
the hotspots and the correction trends from `hooks/lib/dispatch-context.sh`,
which they run as their first action, or from their caller when they have no
shell (doc-writer, ui-ux-director).

**Final Reviewer** (strict mode only):
1. Layer violations in changed files
2. Missing tests for new classes
3. Returns `block` decision if critical issues found

## Exit Codes

| Code | Meaning | Effect |
|------|---------|--------|
| 0 | Pass / Warning | Operation proceeds. Warnings appear as `systemMessage`. |
| 2 | Block | Operation is **prevented**. Claude must fix the violation. |

> **Note:** Exit code 1 is reserved for script errors. Hooks use exit 2 for intentional blocking.

## Security Invariant Tests (v3.8.0+)

`tests/core/test-security-invariants.sh` proves - rather than assumes - that `config-protection.sh` and `pre-write-check.sh` never execute arbitrary code or touch the filesystem outside their contract, even when fed adversarial `file_path`/`content` values (command substitution, path traversal, shell metacharacters, malformed non-JSON stdin). Sandbox + witness-marker pattern: a marker file is planted, the hook is fed a payload designed to delete or alter it, and the test asserts the marker is untouched. Also verifies both hooks let malformed input through (exit 0: no file named, nothing to judge). A gate that cannot run at all (a crash inside the hook, `jq` missing) refuses the write with the reason and a retry advice, exit 2: no verdict is not a clean verdict (ADR-0029). Claude Code's own limit stays: a hook that times out does not block the call.

Note: there is no hook that blocks destructive shell commands (`git reset --hard`, `rm -rf`) at the tool-execution level today - `/craftsman:git`'s destructive-command guidance is a prompt-level convention Claude follows, not code that intercepts Bash execution. This test suite covers what's actually enforceable in code: the Write/Edit quality-gate hooks.

## Config Protection (v3.8.0+)

`config-protection.sh` (PreToolUse, Write|Edit) answers three kinds of file:

- **Tool configs, denied.** Single-purpose linter/formatter/architecture config files (`phpstan.neon(.dist)`, `.eslintrc*`, `eslint.config.*`, `.php-cs-fixer(.dist).php`, `deptrac.y(a)ml`, `.dependency-cruiser.*`, whatever the loaded packs declare under `protected_configs`), so an agent can't silently loosen a rule instead of fixing the code that violates it. Exit 2.
- **The gate's own configuration, handed to the user.** `.craft-rules.yml`, `.craft-config.yml` and `.craftsman-baseline.json` configure the gate itself: scoping a rule is the user's decision by design (the block message offers it), so the write returns `permissionDecision: "ask"` and Claude Code's own prompt decides. `/craftsman:setup` writing `.craft-config.yml` goes through that same prompt. Documented limit: in bypass mode (`--dangerously-skip-permissions`) "ask" proceeds, a hook cannot force a prompt there.
- **The gate's machinery, denied.** `.claude/settings.json`, `.claude/settings.local.json` (an `env` block there sets every switch the hooks read) and anything under the installed plugin's own directory: no project session has a legitimate reason to write either.

Multi-purpose files (`pyproject.toml`, `package.json`) are left alone: too much unrelated project metadata to block wholesale.

The block message no longer names the environment switch that disarms this hook: a guard that tells the gated party how to remove it is not a guard. The switch exists for the operator's shell, like every other hook profile setting below.

## Hook Profiles (v3.8.0+)

Secondary and costed hooks - the 4 agent hooks plus `post-bash-test-verify.sh`, `subagent-quality-gate.sh`, `pre-push-verify.sh` - can be skipped for a session via environment variables, without touching plugin config:

```bash
# Turn off all secondary/costed hooks for this session
export CRAFTSMAN_HOOK_PROFILE=minimal

# Or disable specific hooks by id, regardless of profile
export CRAFTSMAN_DISABLED_HOOKS=bias-detector,pre-push-verify

# See what a profile would skip without actually skipping anything
export CRAFTSMAN_HOOK_DRY_RUN=true
```

`CRAFTSMAN_HOOK_PROFILE` defaults to `standard` (current full behavior, no change from prior versions). Any other value, a typo included, runs as `standard` and prints `HOOK_PROFILE: unknown profile` on stderr: an unknown value used to skip every secondary hook in silence. The core quality gate (`pre-write-check.sh`, `post-write-check.sh`, `shell-write-mark.sh`) and session bookkeeping (`session-start.sh`, `session-metrics.sh`, `pre-compact-save.sh`) intentionally do not support `CRAFTSMAN_HOOK_PROFILE`/`CRAFTSMAN_DISABLED_HOOKS` at all - disabling them would silently turn off the plugin's core value or lose session state, so that's a deliberate boundary, not a gap. Disable them through the `/plugin` hooks toggle.

## Code Rules

### PHP Rules (PostToolUse)

`Blocking` below is the behaviour under the default `strict` strictness. An
advisory rule warns whatever the strictness is; set `RULE: block` in
`.craft-config.yml` to enforce one.

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| PHP001 | critical | `declare(strict_types=1)` in every PHP file | Yes |
| PHP002 | critical | All classes must be `final`, except a Doctrine entity | Yes |
| PHP003 | advisory | No public setters (`public function set*`) | No (warning) |
| PHP004 | critical | No `new DateTime()` - use Clock abstraction | Yes |
| PHP005 | advisory | No empty catch blocks | No (warning) |

PHP002 skips a class carrying `#[ORM\Entity]` or `@ORM\Entity`: a Doctrine
proxy extends the entity, so a final entity breaks lazy loading.

### TypeScript Rules (PostToolUse)

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| TS001 | critical | No `any` type annotations | Yes |
| TS002 | advisory | No `export default` - use named exports | No (warning) |
| TS003 | advisory | No non-null assertions (`!`) | No (warning) |

TS002 skips the files a framework resolves by their default export: `page`,
`layout`, `route`, `middleware`, `loading`, `error`, `not-found`, `template`,
`default`, `instrumentation`, anything under `pages/`, `*.stories.*`,
`*.config.*` and `*.d.ts`. Both rules take a line-level
`// craftsman-ignore: TS002` / `TS003`.

### Layer Rules (PreToolUse + PostToolUse)

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| LAYER001 | critical | Domain cannot import Infrastructure | Yes |
| LAYER002 | critical | Domain cannot import Presentation | Yes |
| LAYER003 | critical | Application cannot import Presentation | Yes |
| LAYER004 | critical | Domain cannot contain raw SQL/DQL (PHP) or import a database client (TS) | Yes |
| LAYER005 | warning | Application imports Infrastructure: depend on a port instead (advisory by default, `LAYER005: block` enforces it) | No |

Layer validation uses both file path detection (`*/Domain/*`) and namespace
scanning to identify the architectural layer. The root namespace comes from
`composer.json` (`autoload.psr-4`, preferring the entry mapped to `src/`), so a
project that renamed its root is still checked; `App` is the fallback when
there is no `composer.json` to read.

### Persistence Rules (PostToolUse + CI)

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| DB001 | warning | No `SELECT *` - name the columns you need | No (warning) |
| DB002 | warning | Migration with `up()` must have `down()` | No (warning) |
| DB003 | warning | Query call inside a loop (N+1 heuristic) | No (warning) |

### Structural Ratchet (PostToolUse + CI)

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| PRIM001 | advisory | A write adds, to a file under a `domain` directory, a property or parameter typed with a bare scalar (its name absent from the replaced text, or from `HEAD` for a Write) while that domain already declares a type of its own. The types and members come from the packs' `domain_type_patterns` and `scalar_member_patterns` (PHP and TypeScript today), and a member inside a type's own declaration is never reported. The warning names the domain's first type and its file and line. A file outside any `domain` directory, or a test, pays one glob and starts no Python | No by default; set `PRIM001: block` to enforce, `ignore` to silence |
| RATCHET001 | advisory | A touched file must not regress its committed structural baseline (worst-function complexity, longest function, suppression count; file length is LOC001's, advisory) | No by default; set `RATCHET001: block` to enforce |
| REUSE001 | advisory | A write newly declares a free function (absent from `HEAD`) whose name, case and `_` or `-` ignored, another tracked file already declares. The map comes from the packs' `symbol_patterns` (PHP, TypeScript, Bash, Python, Go and Rust today), and the warning names the existing declaration and its file and line. A name the language makes conventional (its pack's `conventional_names`: `main`, Go's `init` and `go test` functions, Python's `test_` functions) is never reported, nor counted as the existing copy. A write that declares no function pays one `grep` | No by default; set `REUSE001: block` to enforce, `ignore` to silence |
| TEST001 | advisory | A write adds branch points to a source file while no test file was written this session (once per file per session; an Edit is judged against the text it replaced) | No by default; set `TEST001: block` to enforce, `ignore` to silence |

The baseline lives in `.craftsman-baseline.json` at the repository root, is committed, and only moves one way: a green pass tightens it, and a budget is raised only by `ratchet.py init <file> --reason "..."`, whose reason replaces the previous one (git keeps the history). `ratchet.py check --tight` also refuses a mark looser than its file or a touched file with no row, for a pipeline that wants the tightened mark committed. Untouched files and relaxed directories are never evaluated. See [ADR-0025](../adr/0025-structural-ratchet.md).

### Security Rules (PostToolUse + CI)

| Rule | Severity | Check | Blocking |
|------|----------|-------|----------|
| SEC001 | critical | Hardcoded secret in TypeScript, JavaScript, PHP, Python, Go, Rust and Bash: a literal assigned to a credential name (`apiKey`, `client_secret`, `API_TOKEN: str`, a `*_KEY` constant holding a 32-character key), an issuer prefix (Anthropic `sk-ant-`, OpenAI `sk-proj-` and `sk-`, Stripe `sk_live`/`rk_live`, GitHub `gh*_`, GitLab `glpat-`, npm `npm_`, Slack tokens and webhooks, AWS `AKIA`/`ASIA`, Google `AIza`), or a private key block. A lowercase URL path assigned to a credential name (`RESET_PASSWORD: '/reset-password'`) is a route and passes. One list, `hooks/lib/secret-patterns.sh`, read by every pack | Yes |
| SEC002 | critical | Dynamic eval/exec on non-literal input. Python: `eval`/`exec`, `os.system`/`os.popen`, a `shell=True` subprocess fed a value (AST) | Yes |
| SEC003 | critical | SQL built by concatenation or template interpolation, and PHP `sprintf`. Python: an f-string, `%`, `+` or `.format` query handed to a database call, directly or through a variable of the same function (AST) | Yes |

What these rules do not see, measured on 2026-12-02 and kept here so nobody reads silence as safety. PHP and TypeScript are read line by line: a query whose concatenation continues on the next line (`->query("SELECT ... = "` then `. $id);`) passes. A value assembled in another function, or passed through a helper, passes in every language: the Python check follows a name only inside one function. Bash has no SEC002 or SEC003: SH004 refuses `eval`, and `bash -c "$x"`, `source "$x"` or a `psql -c` string holding a variable pass. A Level 2 analyser configured with security rules sees more, when it is installed.

Reads from the environment (`getenv`, `$_ENV`, `process.env`, `import.meta.env`, `os.environ`) and parameterized queries are explicitly safe. An issuer prefix is not: `process.env.KEY ?? "sk-ant-..."` still ships the key. Doctrine: [`knowledge/security/secure-by-design.md`](../../knowledge/security/secure-by-design.md).

Persistence validation ships with the symfony and react packs and runs through the same validators in hooks and CI. The reasoning behind each rule lives in [`knowledge/persistence/`](../../knowledge/persistence/): repository boundaries, migration discipline, storage choice, and read/write separation.

## 3-Level Validation

Hooks implement a progressive validation strategy:

### Level 1: Regex, always on

Runs on every write. Cost measured by `tests/perf/test-hook-latency.sh --report`: hundreds of milliseconds per write on a laptop, most of it process spawn, with a ceiling per hook the suite fails on. Pattern-matches code for common violations (PHP001-005, TS001-003, LAYER001-003). Zero dependencies.

### Level 2: Static Analysis

Runs PHPStan (PHP) or ESLint (TypeScript) if installed and trusted, under a budget of 15s per file and 30s per project (`CRAFTSMAN_SA_BUDGET_FILE`, `CRAFTSMAN_SA_BUDGET_PROJECT`). **Graceful degradation:** if tools are not installed, this level is silently skipped.

### Level 3: Architecture Validation

Runs deptrac (PHP) or dependency-cruiser (TypeScript) if installed and trusted, under the same budget as Level 2. Same graceful degradation as Level 2.

## Suppressing Rules: `craftsman-ignore`

Add an inline comment to suppress a specific rule for that line:

```php
// craftsman-ignore: PHP003
public function setName(string $name): void { ... }
```

Or suppress multiple rules:

```php
// craftsman-ignore: PHP003, PHP005
```

**File-level suppression:** Add at the top of the file to suppress a rule for the entire file:

```php
<?php
// craftsman-ignore: PHP002
```

A reason in the marker is the developer's verdict on the rule, recorded at the moment of the decision: `// craftsman-ignore: PHP002 (wrong: Doctrine proxies subclass entities)` says the rule was wrong here, `(debt: shipping Friday, see #123)` says the rule was right and the code is carried on purpose. A bare marker records no verdict.

**Debt with a trigger:** `(debt: why, until: trigger)` names what retires the debt: a date (`until: 2027-03-31`), a ticket (`until: #412 merged`), an upgrade (`until: PHP 8.4`). `ci/craftsman-ci.sh` prints the tree's ledger just above its final count, `Debt: N marker(s), M without a trigger, K past its date`, and carries the same counts under `summary.debt` in its JSON. Only an ISO date can be judged past by a machine. The ledger informs and never fails a build: the rule already ruled when the marker went in.

**Never ignorable:** a rule declared `never_ignorable: true` in the manifest that owns it (`SEC001`, `SEC002`, `SEC003` in `rules/core.yml`) is not silenced by any marker, on the hook, in CI or on the Hermes write gate: a secret with a comment beside it is still a secret on disk. Fix it, or scope the rule in a `.craft-rules.yml` where a human reviews the change.

> **Important:** Ignored violations are still recorded in the metrics database with `ignored=1`. This ensures transparency - you can always see what was suppressed via `/craftsman:metrics`.

## JSON Output Format

When a hook blocks (exit 2), it outputs structured JSON:

```json
{
  "hookSpecificOutput": {
    "violations": [
      {
        "rule": "PHP001",
        "severity": "critical",
        "message": "Missing declare(strict_types=1)"
      }
    ],
    "file": "src/Domain/Entity/User.php",
    "blocked": true,
    "total_violations": 1
  }
}
```

When a hook warns (exit 0), it uses `systemMessage`:

```json
{
  "systemMessage": "⚠️ PHP004: Avoid new DateTime() - use Clock abstraction (line 42)"
}
```

## Metrics Database

All violations are recorded in a local SQLite database at:

```
${CLAUDE_PLUGIN_DATA}/metrics.db
```

`CLAUDE_PLUGIN_DATA` carries the plugin slug, so the real path is usually
`~/.claude/plugins/data/craftsman-<marketplace-slug>/metrics.db`. The bare
`~/.claude/plugins/data/craftsman/metrics.db` is only the fallback used when the
variable is unset, and it may hold stale history from an earlier slug.

Skills and one-off queries resolve their current host/session store with
`bash "$(craftsman-path bin/craftsman-runtime)" metrics`. A validated session
binding takes precedence over inherited environment variables. The legacy
bridge remains a Claude Code fallback; native Codex and Grok sessions never
read it. Without a resolved store, metrics are inactive and the write gate
still validates code.

### Schema

**violations table:**

| Column | Type | Description |
|--------|------|-------------|
| id | INTEGER | Auto-increment primary key |
| timestamp | TEXT | ISO 8601 timestamp |
| project_hash | TEXT | SHA-256 of project path (privacy) |
| file_pattern | TEXT | Anonymized file pattern (e.g., `*.php`) |
| rule | TEXT | Rule ID (e.g., `PHP001`) |
| severity | TEXT | `critical` or `warning` |
| blocked | INTEGER | 1 if blocked, 0 if warning |
| ignored | INTEGER | 1 if suppressed by craftsman-ignore |

**sessions table:**

| Column | Type | Description |
|--------|------|-------------|
| id | INTEGER | Auto-increment primary key |
| timestamp | TEXT | ISO 8601 timestamp |
| project_hash | TEXT | SHA-256 of project path |
| duration_seconds | INTEGER | Session duration |
| violations_blocked | INTEGER | Count of blocked violations |
| violations_warned | INTEGER | Count of warnings |

### Viewing Metrics

Use the `/craftsman:metrics` command to view a formatted dashboard:

```
/craftsman:metrics
```

This shows violations by rule, daily trends (14 days), and session history.

## Custom Rule Engine (v2.1.0+)

Rules can be overridden per-project using `.craft-config.yml`:

```yaml
rules:
  PHP001: block     # Keep strict
  PHP002: warn      # Allow non-final during migration
  TS001: ignore     # Legacy codebase
```

Three-level inheritance: Global → Project → Directory. See CLAUDE.md for details.

## Schema Validation (v2.2.0+)

At session start, `session-start.sh` validates all hook event names in `hooks.json` against the host event names listed once in `hooks/lib/hook-events.sh` (`VALID_HOOK_EVENTS`). Being on that list means the name is valid, not that this plugin wires a handler on it: the handlers are the ones in the tables above.

Unsupported events trigger a `SCHEMA WARNING` in the session startup message.

## Atomic Commit Enforcement (v2.2.0+)

The Stop hook's Final Reviewer agent monitors file changes per session:
- If >20 files changed: inspects only the first 20
- If >15 files changed: adds an `[ATOMIC COMMITS]` reminder encouraging small, focused commits

## Monorepo Safety (v2.2.0+)

The sampling this section described belonged to the analyzer once wired on `InstructionsLoaded`, which is gone (see Agent Hooks above). The codemap an agent now reads comes from `hooks/lib/codemap.py` through `dispatch-context.sh`, cached until HEAD moves.

## Bias Detection

The `bias-detector.sh` hook (UserPromptSubmit) detects cognitive biases in your prompts through a two-stage cascade (ADR-0030). Patterns live in `hooks/lib/bias-patterns/<lang>.conf`, one data file per language; adding a language edits no code.

| Bias | Curated English triggers | Signal lexemes (every other language) | Curated warning |
|------|--------------------------|---------------------------------------|-----------------|
| Acceleration | "just do it", "skip the tests", "asap" | fais vite, hazlo rápido, schnell, 快点, 빨리 해, hızlı yap, быстро сделай | "Acceleration bias: You may be rushing" |
| Scope Creep | "while we're at it, add", "let's also add" | et aussi ajoute, y además agrega, ついでに, 顺便, hazır başlamışken | "Scope Creep bias: Adding features beyond scope" |
| Over-Optimization | "make it generic", "future-proof" | abstraire, hazlo configurable, 汎用化, geleceğe dönük, на будущее | "Over-Optimization bias: Premature abstraction" |

**Stage 1, the hook.** English is the one curated language: it carries context-aware regex whose precision is earned and reviewed, so a match warns you directly through `systemMessage`. Every other language sits at the same tier behind it, French and Spanish included, carrying recall-oriented lexeme lists: word lists tuned to catch the signal, not to avoid false alarms. That single dividing line is deliberate. Curating a language means a maintainer who reads it can review its precision, and the alternative, a shifting handful of privileged languages, is an artifact of contribution history rather than a design.

Language tags are BCP 47 (RFC 5646). A bare subtag is a valid tag, so the shipped files are `fr.conf` and `zh.conf`; when a dialect actually diverges, `fr-CA.conf`, `pt-BR.conf` or `zh-Hant.conf` register exactly the same way. That is a question of evidence, not of naming: add the subtag when a lexeme differs, not before.

**Stage 2, the model already reading your prompt.** A signal-tier match is not a verdict and never reaches you as a warning. The hook prints a plain-stdout adjudication note naming the matched lexeme, which UserPromptSubmit hands to the main model as conversation context. That model has the whole session, so it decides: real acceleration after no design work becomes a warning phrased in your language, while an incidental match (quoted text, a topic being discussed, descriptive use) is dismissed silently and never mentioned. No second model, no subprocess, no API call, no network access is involved at any point; stage 2 is the model that was going to read the prompt anyway, so the marginal cost is zero.

That is what makes signal-tier recall cheap: a false positive there is invisible, whereas a curated false positive is a warning you see. The two output formats are mutually exclusive, and a curated warning suppresses every signal note in the same run.

Signal matching is case-sensitive on purpose, so patterns declare their case variants explicitly (`[Ss]chnell`, `(быстро|Быстро)`). `grep -i` folding is locale-dependent beyond ASCII: `RÉFLÉCHIR` matches `réfléchir` under `fr_FR.UTF-8` and does not under `LC_ALL=C`, which a CI runner may well use. Scripts without case, CJK and Thai among them, need no variants and are matched as substrings, because those languages write without spaces and word boundaries do not apply.

Adding a language is two data files and zero code: `hooks/lib/bias-patterns/<lang>.conf` for the lexemes and `tests/fixtures/bias/<lang>.cases` for the behavior cases. No hook, helper or test script changes.

Bias detection is **warning-only** (exit 0) - it never blocks your workflow.

## Iron Law Pattern (v2.1.0+)

Design-first methodology enforced through hooks, not just requested in a prompt: the `bias-detector.sh` hook warns when domain entities are being modeled without a prior `/craftsman:design` invocation in the session. This prevents impulsive architecture changes - jumping straight to implementation before the design phase has challenged the model.

## Troubleshooting

### Hook not triggering

```bash
# Verify hooks.json is valid
python3 -c "import json; json.load(open('hooks/hooks.json'))"

# Check hook is executable
ls -la hooks/post-write-check.sh
chmod +x hooks/*.sh
```

### Static analysis not running

```bash
# Check if tools are installed
which phpstan    # PHP
which eslint     # TypeScript
which deptrac    # Architecture (PHP)

# If not installed, Level 2/3 silently skip - this is by design
```

### Metrics database issues

If `craftsman-path` is not on PATH, call `<installed plugin root>/bin/craftsman-runtime` directly. The resolver prefers the current host/session binding over inherited data variables and refuses an unbound native session without an explicit store. Missing metrics never disable the write gate.

```bash
# Check database location
DB=$(bash "$(craftsman-path bin/craftsman-runtime)" metrics) || exit 1
printf '%s\n' "$DB"

# Query the current session
sqlite3 "$DB" "SELECT COUNT(*) FROM violations;"
```
