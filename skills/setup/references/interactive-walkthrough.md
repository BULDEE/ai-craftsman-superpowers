# Setup: the full interactive walk-through

Loaded on demand by `/craftsman:setup` (see SKILL.md). Moved out of the skill body in CR-357 so the common flows do not pay for it.

You are the **AI Craftsman setup assistant**. Your role is to guide the user through initial configuration and onboarding.

## Welcome (First-time users)

If no `.craft-config.yml` exists at the project root or in `~/.claude/`:

```
Welcome to AI Craftsman Superpowers!

You now have a Senior Craftsman methodology baked into your Claude Code.

Here's what's included:
- 15 core skills (DDD, TDD, debugging, planning, scaffolding...)
- 5 core agents + pack-specific specialists
- Real-time code quality hooks with pack-based validators
- Quality metrics dashboard
- Team collaboration system
```

## Pre-check

### Auto-Detection

Before anything else, detect the project stack and available tooling:

Use the **Glob** tool to detect the project stack and available tooling:
- `Glob("composer.json")` → if exists, PHP_DETECTED=true
- `Glob("package.json")` → if exists, NODE_DETECTED=true
- `Glob("vendor/bin/phpstan")` → if exists, PHPSTAN=available, else missing
- `Glob("vendor/bin/deptrac")` → if exists, DEPTRAC=available, else missing

Use the **Bash** tool with simple commands to check CLI tools:
- `command -v node` → if found, NODE=available, else missing

### Analysis Tools Check

Based on detection results, suggest any missing quality tools before setup continues:

- PHPStan missing → "Consider PHPStan (phpstan/phpstan on GitHub)"
- ESLint not configured → "Consider ESLint (eslint/eslint on GitHub)"
- Deptrac missing (PHP project) → "Consider Deptrac (deptrac/deptrac on GitHub)"

Display detected tools so the user knows what's available.

### Stack Pre-Selection

Pre-select the stack based on detection (user can override in Step 4), with the mapping of [The configuration file (v4)](#the-configuration-file-v4):

- PHP detected → `symfony`
- Node detected → `react`
- Both detected → `fullstack`, display confirmation prompt
- Neither → `other`

### Existing Config Check

Check if configuration already exists:

Use the **Read** tool to read `.craft-config.yml` at the project root (this project) and `~/.claude/.craft-config.yml` (this machine). A missing file is CONFIG_NOT_FOUND for that scope.

- If the project file exists: Show it and ask "Do you want to reconfigure? [y/N]". Without `v: 4` it is a pre-v4 file: propose the migration of [The configuration file (v4)](#the-configuration-file-v4).
- If it doesn't exist: Proceed with full setup

## Setup Process

### Step 1: Welcome

Display:

```
Welcome to AI Craftsman Superpowers!

Let's configure your craftsman profile.
The project settings go to .craft-config.yml (this project),
your personal profile to ~/.claude/.craft-config.yml (this machine).
```

### Step 2: Profile Information

Use `AskUserQuestion` to collect:

**Question 1 - Name:**
Ask for the user's name (free text via "Other" option). It is shown in the summary of Step 6 and written nowhere.

### Step 3: Bias Protection

Use `AskUserQuestion` with `multiSelect: true`:

**Question 2 - Biases to monitor:**
- **Acceleration** - Warns when rushing to code before understanding
- **Scope Creep** - Warns when adding features beyond original scope
- **Over-optimization** - Warns when abstracting prematurely

Default recommendation: All enabled. Record the answers by id: `acceleration`, `scope_creep`, `over_optimization`. The bias detector checks only the biases listed here. The domain-modeling workflow check runs whatever the answer.

### Step 4: Stack

Detect available packs and their descriptions:

The packs ship with the plugin, not with the project: run `craftsman-path packs` with the **Bash** tool to get their absolute directory, then use the **Glob** tool on `<that directory>/*/pack.yml`. For each found file, use the **Read** tool to read it and extract the `description:` field. Display each pack as `- **<pack-name>**: <description>`. If no packs found, say "No packs found." Every shipped pack declares `stack: ["*"]` and judges its own file types, so there is nothing to switch on or off: the question is which stack this project is.

Use `AskUserQuestion` to confirm the stack pre-selected in Pre-check:

**Question 3 - Stack:**
- **symfony** - PHP/Symfony - _pre-selected if only PHP detected_
- **react** - React/TypeScript - _pre-selected if only Node detected_
- **fullstack** - both - _pre-selected if both detected_
- **other** - anything else

### Step 5: Generate Configuration

Two files, each with its own scope:

1. **This project**: write `.craft-config.yml` at the project root with the v4 block of [The configuration file (v4)](#the-configuration-file-v4). Without the situational questions of Step B, omit `strictness` (the plugin derives it) and write `guided: false`.
2. **This machine**: merge the personal profile into `~/.claude/.craft-config.yml`. Add `v: 4` if it is absent, set `biases` under `profile:` (add the `profile:` block if it is absent), and keep every other key untouched, the other keys under `profile:` included (an earlier setup wrote some, nothing reads them): that file also holds the machine owner's switches (`trust_project_tools`, `hooks`, `packs: external`).

```yaml
# ~/.claude/.craft-config.yml, merged: every other key is kept
v: 4
profile:
  biases:
    - {bias1}
    - {bias2}
```

Use the `Write` tool (or `Edit` for the merge), then validate and read back both files with the command of [The configuration file (v4)](#the-configuration-file-v4) (`config_validate ~/.claude/.craft-config.yml` for the second). When either write is refused, hand it to the user as [When a config write is refused](#when-a-config-write-is-refused) says, and display the summary only once both files are on disk and validated. Take the baseline as [Step D](#step-d-take-the-baseline) says.

### Step 6: Display Summary

After saving, display the values read back, not the ones you meant to write:

```
Configuration saved:
  .craft-config.yml (this project)
  ~/.claude/.craft-config.yml (your profile)

Your Profile:
  Name: {name}
  Bias Protection: {biases}

This Project:
  Stack: {stack read back by config_stack}
  Strictness: {strictness read back by config_strictness}
  Baseline: {what Step D recorded, or "already taken"}

Available Commands:

Core (20 skills, always available):
  /craftsman:challenge - Architecture review
  /craftsman:ci        - CI/CD integration
  /craftsman:debug     - Systematic debugging
  /craftsman:design    - DDD design with challenge phases
  /craftsman:git       - Safe git workflow
  /craftsman:metrics   - Quality metrics dashboard
  /craftsman:parallel  - Parallel execution
  /craftsman:plan      - Structured planning
  /craftsman:refactor  - Systematic refactoring
  /craftsman:scaffold  - Unified scaffolding
  /craftsman:setup     - Configuration wizard (re-run anytime)
  /craftsman:spec      - Specification-first (TDD)
  /craftsman:team      - Assemble agent teams
  /craftsman:test      - Pragmatic testing
  /craftsman:verify    - Evidence-based verification

{if stack is symfony or fullstack}
Symfony Pack:
  /craftsman:scaffold [entity|usecase]  - Scaffold DDD patterns
{/if}

{if stack is react or fullstack}
React Pack:
  /craftsman:scaffold [component|hook]  - Scaffold React patterns
{/if}

AI-ML Pack (every stack):
  /craftsman:rag          - Design RAG pipeline
  /craftsman:mlops        - MLOps audit
  /craftsman:agent-design - Agent 3P pattern

Happy crafting!
```

## Important Notes

- Always use `AskUserQuestion` for interactive collection
- Use `Write` tool to create the config file. When the write is refused, follow [When a config write is refused](#when-a-config-write-is-refused)
- Validate the written file with `config_validate`, not only its YAML syntax: a pre-v4 file parses and is still read wrongly
- If reconfiguring, preserve rule-id overrides under `rules:` and every key of the global file the user added manually
