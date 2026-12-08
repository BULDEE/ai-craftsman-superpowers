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

## What it sends, and where

- **Nothing by default to any server of this project.** There is no telemetry, no analytics, no update check. Metrics (violations, corrections, sessions) stay in a SQLite file on your machine.
- **Headless verification (`agent_hooks`, on by default).** For a semantic check of a write, the plugin starts your own `claude` CLI in headless mode, read-only (`Read`, `Grep`, `Glob`), with a Haiku model. Its prompt names the file written and the rule to check, and the subprocess reads the files it needs, so their content goes to Anthropic through your Claude Code account, as any prompt does. When `claude` is not on your PATH it uses the `codex` or `grok` CLI the same way, under your account with that provider. About 0.15 to 0.30 USD per session of 50 writes. Set the `agent_hooks` option to false, or `review: backend: none` in your global `.craft-config.yml`, and every other check keeps working.
- **Sentry context (`sentry_org`, empty by default).** When you set it, a subagent hook asks Claude to look up recent errors through the Sentry tools you connected yourself. The plugin holds no Sentry credential.
- **The factory (`/craftsman:factory`, only when you run it).** It reads issues and opens pull requests through your own `gh` CLI. For a Linear queue it calls `https://api.linear.app/graphql` with the `LINEAR_API_KEY` you exported, or goes through the Linear tools you connected.
- **The pipeline front-end is not in this install.** `craftsman-ci` runs here for local work (the baseline of `/craftsman:setup`, the factory's gate) and sends nothing. Annotating a pull request from a pipeline needs the provider adapters, which ship with the repository: a pipeline installs from https://github.com/BULDEE/ai-craftsman-superpowers and posts with the token that pipeline provides (`GITHUB_TOKEN`, `GITLAB_TOKEN`, `BITBUCKET_TOKEN`).

## The cockpit mod

The plugin ships one mod, `mods/cockpit`, which draws a band above the prompt with the session's gate status, and a pane to review the candidate skills the correction learning proposes.

- **It runs one program:** `bin/craftsman-helper` inside this plugin, with arguments it builds from your session (the session id, your project directory). The helper reads the plugin's local metrics and writes nothing outside your machine.
- **It reads:** the session id, the working directory, `HOME` to find the session's data directory, and the plugin's own files.
- **It writes:** when you approve a candidate skill in its pane, the helper writes that skill to `.claude/skills/` in your project. When you reject one, the helper records the rejection in the plugin's local metrics database. Nothing is written without your click.
- **It sends nothing out.** It has no network call. What it reads stays in the band and the pane it draws.
- **The hooks it adds:** `session.start` registers the `/instincts` command and `command.run` answers it. `ui.render` draws the band and the pane. `classic.PostToolUse` lets the tool call finish, then refreshes the band after a write. `turn.start` and `turn.complete` count what the gate saw during the turn and add one receipt line after it. It changes no tool call, its input or result, no prompt and no setting.

## Options

| Option | Default | What it changes |
|---|---|---|
| `strictness` | `strict` | How many rules block rather than warn |
| `stack` | `fullstack` | Which doctrine and setup hints apply |
| `agent_hooks` | `true` | Headless Haiku verification, the only part that spends model calls |
| `sentry_org` | empty | Sentry context in subagents |

## Start

Run `/craftsman:setup --quick` in a project, then write code as usual. `/craftsman:healthcheck` shows what is active and what is not.
