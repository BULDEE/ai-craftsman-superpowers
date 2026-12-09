# Craftsman

Craftsman refuses edits that break your architecture rules before they reach disk, and holds your pipeline to the same rules. It brings DDD, Clean Architecture and test-first methodology to Claude Code through hooks, skills, agents and a rules engine you can tune per project and per directory.

Documentation: https://ai-craftsman.dev. Source and issues: https://github.com/BULDEE/ai-craftsman-superpowers. License: Apache-2.0.

## What it does

- **Quality gate on every write.** Before and after each Write or Edit, a hook checks the file against the rules of its language pack (PHP/Symfony, TypeScript/React, Python, Go, Rust, Bash). A blocking violation is refused before it reaches disk, a warning is reported to Claude.
- **Rules engine.** Rules are tuned globally, per project and per directory, in `.craft-rules.yml`, so legacy code can coexist with strict new code.
- **Skills and agents.** Design, spec, plan, refactor, legacy rescue, debug, review, test strategy, RAG and agent design, each as a skill, with specialist agents for architecture, security, backend, frontend and documentation reviews.
- **Correction learning.** Fixes you make to violations are counted per rule. A fix that recurs becomes a candidate skill that you review before it is written.
- **Bias detector.** A prompt hook warns, without blocking, when a request shows acceleration, scope creep or over-optimization.

## What it runs on your machine

Hooks are shell and Python scripts inside the plugin, started by Claude Code on its own events (session start and end, prompt submit, before and after tool calls, subagent start and stop, compaction, task completion). They read the file being written, the project's configuration and the plugin's rules.

When the project already has them installed and you trusted them, the gate also runs the project's own analysers on the file written: PHPStan, Psalm, ESLint, TypeScript, deptrac, dependency-cruiser, ruff, mypy, pyright, clippy, golangci-lint, shellcheck. It runs the copy installed in the project and never downloads one. A cloned repository cannot turn this on by itself: `trust_project_tools` is read only from your global configuration.

The `bin/` commands (`craftsman-healthcheck`, `craftsman-context`, `craftsman-factory`, `craftsman-ci` and the others) are shell entry points to the same scripts, used by the skills.

## The hooks, one by one

No hook approves a tool call, and no hook changes a tool call's input. A hook does one of four things: it refuses a call and says why, it asks you, it adds text Claude reads, or it records a count in the local metrics. Each one is `bash ${CLAUDE_PLUGIN_ROOT}/hooks/<script>`.

| Event | Script | What it does | What it changes |
|-------|--------|--------------|-----------------|
| SessionStart | `session-start.sh` | Loads the packs, the rules and the corrections learned in earlier sessions. | Adds that context to the session. |
| PreToolUse, Write and Edit | `config-protection.sh` | Checks that the write does not reconfigure the quality gate (a linter's config, the gate's own rule scope or baseline). | Refuses a write that weakens a gate config. Asks you before a write that scopes a rule. |
| PreToolUse, Write and Edit | `pre-write-check.sh` | Judges the file as it would be after the write, against the blocking rules. | Refuses a write that breaks one, with the rule and the fix in the reason. |
| PreToolUse, Bash | `git-bypass-guard.sh` | Reads the git command. | Refuses a command that switches the project's git hooks off (`--no-verify` and its equivalents). |
| PreToolUse, Bash | `pre-push-verify.sh` | Before a push, looks for a passing test run in this session. | Adds a warning when there is none. The push goes ahead. |
| PreToolUse, Skill | `skill-usage.sh` | Notes which skill the model called. | A count in the local metrics. |
| PostToolUse, Write and Edit | `post-write-check.sh` | Validates the written file: rules, the project's analysers, the debt ratchet. | Adds the findings for Claude to fix. |
| PostToolUse, Write and Edit | `agent-ddd-verifier.sh` | With `agent_hooks` on, a headless semantic DDD review of the written file (see below). | Adds its findings. |
| PostToolUse, Bash | `post-write-check.sh` | Validates the files the command changed. | Adds the findings. |
| PostToolUse and PostToolUseFailure, Bash | `post-bash-test-verify.sh` | Reads a test run's result, red or green. | Records it as the session's verification evidence. |
| UserPromptSubmit | `post-bash-test-verify.sh` | Reads the result of a test run left in the background. | The same record. |
| UserPromptSubmit | `bias-detector.sh` | Scans the prompt for acceleration, scope creep and over-optimization. | Adds a warning. Never blocks the prompt. |
| UserPromptExpansion | `skill-usage.sh` | Notes a `/craftsman:` skill you typed. | A count in the local metrics. |
| TaskCompleted | `task-completed-verify.sh` | Looks for verification evidence (a passing test run, or `/craftsman:verify`) before a task is marked complete. | With `strictness` strict, holds the task with the reason when there is none. Moderate warns, relaxed says nothing. |
| SubagentStart | `subagent-start.sh` | Briefs a subagent on the blocking rules. | Adds that brief to the subagent's context. |
| SubagentStop | `subagent-quality-gate.sh` | Judges the files the subagent wrote. | Adds the findings. |
| PreCompact | `pre-compact-save.sh` | Carries the open findings and red test runs into the compaction summary. | Adds them to what the summary keeps. |
| Stop | `end-of-turn-gate.sh` | Checks that no blocking finding written this turn is left on disk. | Holds the end of the turn, with the findings, until they are fixed. |
| Stop | `test-dismissal-guard.sh` | Checks the final report against the session's red test runs. | Holds the end of the turn when a failing test is called flaky or unrelated without a run that shows it. |
| Stop | `agent-sentry-context.sh` | With `sentry_org` set, asks Claude to look up recent errors on the files written. | Adds that request. |
| Stop | `agent-final-review.sh` | With `agent_hooks` on, a headless final review of the session's changes. | Adds its findings. |
| SessionEnd | `session-metrics.sh` | Records the session's metrics and removes its temporary files. | Rows in the local SQLite file. |

## What it sends, and where

- **Nothing by default to any server of this project.** There is no telemetry, no analytics, no update check. Metrics (violations, corrections, sessions) stay in a SQLite file on your machine.
- **Headless verification (`agent_hooks`, on by default).** For a semantic check of a write, the plugin starts your own `claude` CLI in headless mode, read-only (`Read`, `Grep`, `Glob`), with a Haiku model. Its prompt names the file written and the rule to check, and the subprocess reads the files it needs, so their content goes to Anthropic through your Claude Code account, as any prompt does. When `claude` is not on your PATH it uses the `codex` or `grok` CLI the same way, under your account with that provider. About 0.15 to 0.30 USD per session of 50 writes. Set the `agent_hooks` option to false, or `review: backend: none` in your global `.craft-config.yml`, and every other check keeps working.
- **Sentry context (`sentry_org`, empty by default).** When you set it, a subagent hook asks Claude to look up recent errors through the Sentry tools you connected yourself. The plugin holds no Sentry credential.
- **The factory (`/craftsman:factory`, only when you run it).** It reads issues and opens pull requests through your own `gh` CLI. For a Linear queue it goes through the Linear tools you connected. The transport that calls Linear with an API key ships with the repository, not with this install.
- **The pipeline front-end is not in this install.** `craftsman-ci` runs here for local work (the baseline of `/craftsman:setup`, the factory's gate) and sends nothing. Annotating a pull request from a pipeline needs the provider adapters and the pipeline templates, which ship with the repository: a pipeline installs from https://github.com/BULDEE/ai-craftsman-superpowers and posts with the token that pipeline provides (`GITHUB_TOKEN`, `GITLAB_TOKEN`, `BITBUCKET_TOKEN`).

## The cockpit mod

The plugin ships one mod, `mods/cockpit`, which draws a band above the prompt with the session's gate status, and a pane to review the candidate skills the correction learning proposes.

- **It runs one program, and why:** `bin/craftsman-helper` inside this plugin, with arguments it builds from your session (the session id, your project directory). It is the only way the mod reads the gate's status and the candidate skills, which live in the plugin's local SQLite metrics. The helper writes nothing outside your machine and makes no network call.
- **It reads:** the session id, the working directory, `HOME` to find the session's data directory, and the plugin's own files.
- **It writes:** when you approve a candidate skill in its pane, the helper writes that skill to `.claude/skills/` in your project. When you reject one, the helper records the rejection in the plugin's local metrics database. Nothing is written without your click.
- **It sends nothing out.** It has no network call. What it reads stays in the band and the pane it draws.
- **The hooks it adds, what each does and what it changes:**
  - `session.start` registers the `/instincts` command. It changes nothing else.
  - `command.run` on `/instincts` opens the pane of candidate skills. It answers that command only, and no other command passes through it.
  - `ui.render` draws the band above the prompt and the pane. It adds those two views and leaves every other view as it is.
  - `classic.PostToolUse` waits for the tool call to finish, then refreshes the band after a write. It returns the call's result unchanged: no input, output, setting, instruction or tool description is altered.
  - `turn.start` and `turn.complete` count what the gate saw during the turn and show one receipt line after it. Claude's reply is not edited, and no prompt is changed.

## Options

| Option | Default | What it changes |
|---|---|---|
| `strictness` | `strict` | How many rules block rather than warn |
| `stack` | `fullstack` | Which doctrine and setup hints apply |
| `agent_hooks` | `true` | Headless Haiku verification, the only part that spends model calls |
| `sentry_org` | empty | Sentry context in subagents |

## Start

Run `/craftsman:setup --quick` in a project, then write code as usual. `/craftsman:healthcheck` shows what is active and what is not.
