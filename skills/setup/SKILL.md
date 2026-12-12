---
name: setup
model: sonnet
description: "Interactive setup and onboarding. Use on first run, when changing stack/packs, or when healthcheck reports config issues."
effort: medium
disable-model-invocation: true
---

# /craftsman:setup - Configuration Wizard


> The commands below call `craftsman-path`, which prints an absolute path
> inside this installation. The plugin's `bin/` is on PATH in the Claude Code
> Bash tool; on a host where it is not, call it by its full path
> (`<plugin root>/bin/craftsman-path`). Do not use `${CLAUDE_PLUGIN_ROOT}` in a
> skill body: Claude Code documents substituting it inline in skill text
> (plugins-reference, read 2026-09-27), yet on Claude Code 2.1.278 a skill that
> relied on it ran `source "/hooks/lib/config.sh"` (measured 2026-09-20), the
> Bash tool's environment does not carry it, and no other host is qualified
> for the substitution.

## Outcome Contract

- **Outcome**: a configuration derived from what the repository actually is, with only the undeterminable parts asked.
- **Done when**: the inferred conventions were shown before being written, .craft-config.yml is valid against the schema, and healthcheck reports no config error.
- **Evidence**: the conventions analysis output, the written config, and the healthcheck result.

## Modes

| Command | Description |
|---------|-------------|
| `/craftsman:setup` | Full interactive setup (default) |
| `/craftsman:setup --quick` | Zero-question auto-setup with smart defaults |
| `/craftsman:setup --refresh` | Regenerate observed artifacts (conventions skill, codemap) |
| `/craftsman:setup --global` | Workshop profile: asked once per machine, inherited by every project |

---

## Setup by Observation (ADR-0022)

Every mode (including `--quick`) ends with the observation step. The repository answers most setup questions itself; only ask the user what observation cannot determine (strictness preference, pack opt-ins).

1. Run the conventions analyzer and SHOW the user what was inferred before writing anything:
   ```bash
   bash "$(craftsman-path bin/craftsman-helper)" conventions analyze
   ```
2. On confirmation (automatic in `--quick` and `--refresh`), generate the project conventions skill:
   ```bash
   bash "$(craftsman-path bin/craftsman-helper)" conventions generate .claude/skills   # Codex reads .agents/skills instead
   ```
   This writes `.claude/skills/project-conventions/SKILL.md` (`.agents/skills/...` on Codex; `user-invocable: false`, loaded as background knowledge, shareable via git, freely editable).
3. Warm the codemap cache (review skills inject it as live context):
   ```bash
   bash "$(craftsman-path bin/craftsman-helper)" codemap >/dev/null
   ```

Regeneration is always explicit (`--refresh`), never silent: the generated file records its generation date and inputs.

---

## Workshop Profile (`--global`)

Asked once per machine, then never again. It records how this developer usually works, not what the current project is. The answers are written to `~/.claude/.craft-config.yml` and every project inherits them through the 3-level config (global, then project, then directory).

Two questions, no more:

1. **Which stack(s) do you usually work in?** Propose what is already installed on the machine, and map the answer to packs.
2. **Which quality tools do you like in each stack?** Propose the community standards from the tooling detector catalog:

   ```bash
   python3 "$(craftsman-path hooks/lib/tooling_detect.py)" --catalog
   ```

   It prints the suggestion catalog of every loaded pack, whatever directory it runs in: the tools each stack suggests with their install page, and the security rows (secret scanners, dependency audit). The workshop profile is not about this repository, so nothing here is read from it.

Record the answers under a `preferred_tools:` key, one inline list per stack, and `security:` for the security rows of any stack:

```yaml
preferred_tools:
  php: ["PHPStan", "PhpMetrics"]
  javascript: ["ESLint"]
  security: ["gitleaks"]
```

Write them into `~/.claude/.craft-config.yml` and keep every other key. When
that write is refused, follow [When a config write is refused](#when-a-config-write-is-refused):
the user edits the file, and the check below runs on what landed on disk.

Then check what was written:

```bash
bash "$(craftsman-path bin/craftsman-helper)" preferred-tools --check
```

Each line it prints is an entry nothing will act on: a stack no loaded pack declares, or a tool absent from the catalog. Relay every line to the user. The entry stays recorded, the check informs and refuses nothing.

**Nothing is ever installed (ADR-0019).** A preference is a proposal that project setup offers later, when a repository of that stack does not declare the tool yet. Say this out loud when you write the profile so nobody expects a `composer require` or an `npm install` to have run.

---

## Situational Init (default project flow)

The default flow when `/craftsman:setup` runs inside a project. Observe first, then ask at most four short questions. Never ask what the repository has already answered.

### Before Step A: a project file already exists

This step applies when `.craft-config.yml` exists at the project root (the workshop profile in `~/.claude/` is not a project config and does not trigger it). With no project file, go to Step A.

**Without `v: 4`**, the file is pre-v4: say so, and offer its migration, **Migrating a pre-v4 file** of [The configuration file (v4)](#the-configuration-file-v4) as written. The four questions of Step B are not asked on that path.

**With `v: 4`**:

1. **Read it back first.** Validate the file and read it back with the command of [The configuration file (v4)](#the-configuration-file-v4). Show the user the line it prints, and the file as it is on disk (the `Read` tool), so `guided` and any rule-id overrides under `rules:` are visible. Relay any line the validator prints. Setup does not end on "nothing changes" while the validator reports a problem.
2. **Ask what changes.** One `AskUserQuestion` call, in plain words: "Nothing, keep it as it is" / "How strict it is (prototype or production)" / "How many of you work on it (alone or several)" / "How much it explains when it blocks". Each answer but "nothing" maps to one question of Step B: question 2, question 3 and question 4. Question 1 is not offered: a repository with a project file is not new, and Step D settles the baseline.
3. **Ask only what changes.** Ask the Step B questions for the chosen answers and nothing else.
   - **Nothing**: no `setup-config` command runs and no project file is written: nothing is written to `.craft-config.yml`. The baseline of item 5 is the only write, and only when its mark is absent. The flow ends with the read-back of item 1 and the baseline report of item 5.
   - **Question 3 only** (alone or several): nothing is written, it writes no line. On "several", propose `craftsman-ci init` and `craftsman-ci export` as the Step B mapping says.
   - **Question 2 or 4**: run the command of Step C with the new answers. Take the answers not asked from the current file: `guided: true` gives `--guidance explain`. `guided: false`, or no `guided` line (the plugin then reads `false`), gives `--guidance short`. When question 2 is not asked, pass `--stage production` whatever the file carries (a `strictness: moderate` line, a `strictness: strict` line, a `strictness: relaxed` line or no `strictness` line): the file's own `strictness` line is kept as it is (item 4), so this flag only spares an exchange about a value nobody changes. `--project existing` and `--team solo` change no line. When question 2 is asked, the `lowers strictness:` exchange of Step C applies unchanged.
4. **Replace only the changed lines.** The new file is the existing file with only the lines of the changed keys replaced by the printed ones: the `strictness` line, present or absent, for question 2, the `guided` line for question 4. Keep every other line verbatim: `stack`, rule-id overrides under `rules:`, `context_budget` and any other key. Show the result and write it after confirmation. When the write is refused, follow **Project file, reconfiguring** of [When a config write is refused](#when-a-config-write-is-refused).
5. **Baseline.** When `.craftsman-baseline.json` exists, report it as already taken and never run `craftsman-ci baseline` again ("Already taken" in Step D). When it is absent, run Step D as written: this flow never leaves a repository unmeasured, and the `default=` value of the read-back depends on the mark.
6. **After a write**, validate the file and read it back again from disk, as the last paragraph of Step D says, and report the values read.

### Step A: Observe

```bash
bash "$(craftsman-path bin/craftsman-helper)" conventions signals
```

It prints one JSON line:

```json
{"existing_project": true, "commit_count": 200, "has_tests": true, "has_ci": false, "legacy_signal": true}
```

Read it as: `existing_project` becomes true past 20 commits, `legacy_signal` is true when an existing project has no tests or no CI. `commit_count` stops at 200: the command reads at most 200 commits, so a longer history reports 200. These are prefills, not decisions. The user still confirms.

### Step B: Confirm (4 questions maximum)

One `AskUserQuestion` call, every answer prefilled from the signals. Wording matters: these questions are read by people who have never heard of a ratchet, a baseline, or a doctrine. No jargon, no rule codes, no acronyms. Ask exactly these four and nothing else:

| Question | Prefilled from | What it decides |
|---|---|---|
| Existing project or a new one? | `existing_project` | how the baseline is taken |
| Prototype or heading to production? | `legacy_signal`, `has_tests` | strictness, through the command of Step C |
| Solo or team? | `has_ci` | whether a CI template and a doctrine export are proposed |
| Maximum help or maximum autonomy? | nothing, ask plainly | `guided: true` or `guided: false` |

Offer plain answers, never internal vocabulary:

- Question 1: "It already exists" / "I am starting it right now"
- Question 2: "It is a prototype, I am exploring" / "It is going to production"
- Question 3: "I work alone on it" / "We are several on it"
- Question 4: "Explain every blocked change to me" / "Just block, stay short"

Mapping, applied silently:

| Answer | Effect |
|---|---|
| Already exists | photograph the current state as the baseline |
| Starting right now | baseline starts empty, zero tolerance from the first file |
| Prototype | the command asks first, since `moderate` is below the derived default, then writes `strictness: moderate` |
| Going to production | no `strictness` line, the derived default (`strict` once Step D has taken the mark) |
| Alone | no CI proposal |
| Several | propose `craftsman-ci init` (pipeline template) and `craftsman-ci export` (shareable doctrine) |
| Explain every blocked change | `guided: true` |
| Just block, stay short | `guided: false` |

**Strictness is decided by a command, not by this table.** `craftsman-helper
setup-config` (Step C) prints the file, and the default it compares against is
`config_default_strictness` in `hooks/lib/config.sh`: a decision that opens or
closes the front door of the gate cannot depend on a model following prose.
An existing repository whose debt has never been measured defaults to
`moderate`, because `strict` there refuses most of the repository on the first
edit. Measured on a real Symfony application, 400 files sampled: 98% have no
`declare(strict_types=1)` and 88% are not `final`. Setup does not leave the
repository unmeasured, though: Step D takes the mark, and the mark is what
makes `strict` survivable on an existing repository. So the command judges
strictness as it will be once the mark is taken, and a production answer keeps
the derived `strict`, on a new repository and an existing one alike.

`moderate` relaxes design and style, never a boundary and never security:
`LAYER*` and `SEC*` keep their declared severity under it, which is asserted in
`tests/core/test-rules-engine.sh`. What it stops doing is refusing an edit
because of a class declaration two hundred lines above the change.

That sentence was written here before it was true. `SEC*` was missing from the
carve-out, so this change would have made a hardcoded secret advisory on every
repository with history, justified by a claim in a document a model reads to
decide. It is true now because the engine was fixed and a test holds it.

The baseline is the other half of the same answer: `craftsman-ci baseline`
records what the repository already carries, so a recorded violation reports
without blocking while a new one still refuses the write. Step D runs it.

The mark lives in `.craftsman-baseline.json` at the repository root, and the
question "which mark answers for this file" is settled by the file's own
directory, never by where the shell happens to be: a pipeline running from a
package directory, and a hook fired with whatever working directory the editor
has, read the same mark. A repository nested inside another (a submodule, a
package that took its own mark) answers for its own files.

Taking the mark is also what buys `strict` back. An existing repository whose
debt has never been measured defaults to `moderate`, where only a boundary or a
secret blocks. Once the mark is taken, the default is `strict` again, because
the debt `strict` would refuse is now recorded and reported without blocking.
Setup writes no `strictness` line for a production answer, so nothing outranks
that default after Step D.

Naming a rule in this repository's `.craft-rules.yml` outranks the mark:
`PHP001: block` blocks a recorded violation too, which is how a project takes
one rule back out of the debt once it has been cleaned up. The same line in the
global `~/.claude/.craft-config.yml` does not, because a preference held across
every repository on the machine is not a statement about this one.

The mark is taken once. A second `craftsman-ci baseline` is refused, and a
deliberate re-mark needs `--re-baseline --reason "..."` and says out loud which
files written since the first mark it absorbed.

Lowering it is the deliberate step. A prototype answer asks for `moderate`, and
the command prints that line only once the user has said yes to what it stops
blocking. Going back to the derived default later is one line removed from
`.craft-config.yml`.

With `guided: true`, every quality gate block gains a plain-language paragraph explaining why the rule exists and where to read more. Turn it off later by flipping the key.

### Step C: Show the derived config before writing it

Same contract as the rest of this skill: display what was inferred, wait for confirmation, then write. The project file of [The configuration file (v4)](#the-configuration-file-v4) is printed by one command, run from the project root with the four answers (`{project}`: `existing` or `new`, `{stage}`: `prototype` or `production`, `{team}`: `solo` or `several`, `{guidance}`: `explain` or `short`):

```bash
bash "$(craftsman-path bin/craftsman-helper)" setup-config --project {project} --stage {stage} --team {team} --guidance {guidance}
```

When its stderr carries a line starting with `lowers strictness:`, the file would leave the gate lower than this repository gets without it. Say in plain words what the lower setting stops blocking (under `moderate`, a missing `declare(strict_types=1)`, a class that is not `final`, a setter and the other design and style rules report as warnings instead of refusing the edit, while a boundary or a secret still blocks), and ask for a yes with `AskUserQuestion`. On yes, run the same command again with `--accept-lower`. Without a yes, keep the file printed without it.

Show the printed file, and after confirmation write it verbatim to `.craft-config.yml` with the `Write` tool. Never derive or edit its `strictness` line yourself. When reconfiguring, add below it the keys the old file carried, as [Full interactive walk-through](#full-interactive-walk-through) says. The file is checked after Step D, not here. When the write is refused, hand it to the user as [When a config write is refused](#when-a-config-write-is-refused) says, with these same answers.

Then offer the workshop profile (`--global`) to this repository, from the project root:

```bash
bash "$(craftsman-path bin/craftsman-helper)" preferred-tools
```

Each line it prints, `<language>: <tool> -> <install page>`, is a tool the developer prefers and this repository does not declare yet. Show each one as a proposal, and repeat that nothing is installed (ADR-0019): adding it is the user's call, in their own dependency manifest. It prints nothing when there is no profile or nothing to offer, and then say nothing about it.

### Step D: Take the baseline

The baseline is the photograph of the code as it is today. It is what lets the plugin demand better without punishing anyone for debt they inherited.

```bash
bash "$(craftsman-path bin/craftsman-ci)" baseline src
```

Pass the source directories the project actually uses (`src`, `app`, `lib`, `packages/*/src`), from the repository root. This is the canonical mark, the one the hooks and CI read: it scans with the same validators and severities, records the rule violations each file already carries, and takes the structural photograph in the same `.craftsman-baseline.json`. `ratchet.py init` alone is not a substitute: it records the structure and no rule, so every inherited violation still blocks the first edit.

- **New project**: the baseline is empty, so the very first file is already held to the full standard. Zero tolerance costs nothing when there is nothing to fix.
- **Existing project**: every violation already there is recorded. From then on it is reported as a warning and no longer blocks; a new one, or one more of the same rule in the same file, still blocks. A file that gets structurally worse than its photograph is reported, and improving one updates its entry. Legacy is never punished for debt it already had.
- **Already taken**: the mark is taken once. When `.craftsman-baseline.json` exists the command refuses and exits 1; leave it as it is and tell the user. Re-taking it is their decision (`--re-baseline --reason "..."`), never a setup default.

**In the default flow, the same scan also measures the practices the code already follows.** Run this block instead of the line above, in one Bash call. It is the same baseline command: `--report` keeps the JSON report of its scan in a private temporary directory, and the measurement folds that report instead of scanning the repository a second time. Pass the same source directories to `baseline`.

```bash
SETUP_SCAN=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-setup.XXXXXX") || exit 1
bash "$(craftsman-path bin/craftsman-ci)" baseline src --report "$SETUP_SCAN/report.json" \
    && bash "$(craftsman-path bin/craftsman-helper)" conventions practices --report "$SETUP_SCAN/report.json"
SETUP_STATUS=$?
rm -rf "$SETUP_SCAN"
exit "$SETUP_STATUS"
```

The measurement prints, for each rule a loaded pack owns, how many scanned files of each language follow it, the rule's current severity, and a verdict. A rule is proposed at `block` only when every language it is measured in follows it in 95% of its files, with at least 10 files in one of them. A proposal raises a rule or confirms it, never lowers one: lowering stays the strictness question of Steps B and C. It counts the findings of the scan, taken before the mark was written, so inherited debt counts as broken.

Show the user what it printed, measurement and proposal, as printed. Then say plainly that the proposal is not applied and that nothing was written from it: the mark is the only file this block writes. Ask no question about the proposal and write nothing from it. When the measurement exits non-zero, relay the line it printed on stderr and go on.

When the mark is already taken, the baseline command refuses before it scans, so no report exists. In the default flow, measure with `bash "$(craftsman-path bin/craftsman-helper)" conventions practices src` alone: its own scan is then the only one.

The measurement does not run in `--quick`, `--refresh` or `--global`, nor in the flow for a project file that already exists: there, Step D runs the line above alone.

Then tell the user, explicitly:

```
.craftsman-baseline.json must be committed. It is the shared reference:
without it in git, CI and your teammates measure against a different photograph.
```

Then validate the written file and read it back with the command of [The configuration file (v4)](#the-configuration-file-v4), now that the mark is taken: the values it prints are the ones the plugin uses from here on. Report them, not the ones you meant to write.

### Step E: `--quick` skips the questions

`--quick` bypasses the four questions entirely. It keeps the observed defaults
and still runs Step D, so a quick setup ends with a valid
`.craftsman-baseline.json` like any other.

Its strictness follows the same rule as the questions, and it does not need to
be re-derived: `config_default_strictness` in `hooks/lib/config.sh` is the one
implementation, and `config_strictness` already falls back to it. The table
above documents what the command prints, it does not compute it.

---

## The configuration file (v4)

Every mode writes this one format, the one `schemas/craft-config.schema.json`
describes and `hooks/lib/config.sh` reads. The project file is
`.craft-config.yml` at the project root: stack, strictness and guidance describe this
repository, not the machine.

```yaml
# .craft-config.yml, format v4 (schemas/craft-config.schema.json)
v: 4
stack: {stack}
strictness: {strictness}
guided: {guided}
```

- `{stack}`: `symfony` when only `composer.json` exists, `react` when only
  `package.json` exists, `fullstack` when both do, `other` when neither does.
  One word on the same line: the resolver reads a scalar.
- `{strictness}`: printed by `craftsman-helper setup-config` (Step C), which
  omits the line unless the user agreed to lower the gate. `--quick` omits the
  line too, and the plugin then derives it (`config_default_strictness`).
- `{guided}`: `true` or `false` (question 4). `--quick` writes `false`.

Never write `version:`, a `stack:` mapping of versions, a `packs:` mapping or
a `rules:` block of booleans: that is the format before v4. No consumer reads
the first three (every shipped pack loads on every stack and judges its own
file types), a `stack:` mapping leaves the resolver with no stack at all, and
`rules:` is read as rule-id overrides (`PHP001: warn`), never as switches.

The machine-wide keys live in `~/.claude/.craft-config.yml` and only the
machine owner sets them: `preferred_tools` (`--global`), `trust_project_tools`,
`hooks`, `packs: external`, `sentry_org`, `review`. A project file cannot
grant them: a `sentry_org` or a `review` line in a project file has no effect,
so tell the user to move it to the global file (or to set the `sentry_org`
plugin option, or `CRAFTSMAN_REVIEW_BACKEND`).

The headless semantic review (`hooks: agent_hooks`) is opt-in: off by
default, on only with `hooks: agent_hooks: true` in the global file, or with
the `agent_hooks` plugin option under Claude Code (which wins when set). In 30
days it ran 2,156 times and found something 3 times (0.14%), 14.4 s per run on
average and 8.6 h in total, and it was 22% of the outcome benchmark's cost
(3.60 of 16.36 USD) with no finding reaching the agent in 70 runs.

**Validate, then read it back.** A file that parses is not a file the plugin
reads as intended. Before saying setup is done, run the validator (schema,
resolver's own reader) and show the user the values the plugin will use:

```bash
bash -c 'source "$(craftsman-path hooks/lib/config.sh)"; config_validate .craft-config.yml && echo "stack=$(config_stack) strictness=$(config_strictness) default=$(config_default_strictness)"'
```

`strictness` is the value in force, `default` the one this repository gets with
no `strictness` line. They differ when the file sets one.

Any line it prints is a problem to fix before finishing; the healthcheck
reports the same problems as a config error.

**Migrating a pre-v4 file.** A `.craft-config.yml` without `v: 4` was written
for an older format. Keep what the resolver reads (`strictness`, rule-id
overrides under `rules:`, `context_budget`, `guided`, and in
the global file the machine-owner keys above, `packs: external` and `review`
included),
replace a `stack:` mapping with the detected word, drop
`version:`, the version numbers and the `packs:` switches, add `v: 4`, show
the result, write it after confirmation, and validate it as above. When that
write is refused, follow [When a config write is refused](#when-a-config-write-is-refused).

---

## When a config write is refused

A `Write` or `Edit` of `.craft-config.yml` (this project) or of
`~/.claude/.craft-config.yml` (this machine) can be refused, whatever refused
it. Under `bypassPermissions`, `config-protection.sh` always refuses it, on
purpose: an ask decision there proceeds without the user seeing it. The refusal
is not an obstacle to work around. Hand the write to the user, in this order:

1. **Name the file** by its absolute path.
2. **Give one command or one exact block.** On a first write of the project
   file, the one command below, which the user runs themselves. In every other
   case, the exact full content the file must hold, which the user puts in the
   file with their own editor.
3. **Wait** until the user says it ran. Offer to type it in the prompt after
   an exclamation mark, as `! <command>`, so its output lands in the
   conversation. Never run the write yourself.
4. **Run `config_validate`** on that file.
5. **Read it back from disk** and show the values read, not the ones you meant
   to write.

**Project file, first write** (no `.craft-config.yml` at the project root
yet). The file is the output of the Step C command, with the same four answers,
redirected to the file:

```bash
bash "$(craftsman-path bin/craftsman-helper)" setup-config --project {project} --stage {stage} --team {team} --guidance {guidance} > .craft-config.yml
```

Add `--accept-lower` before the `>` when the user said yes to the lower
strictness. The user's shell may not have the plugin's `bin/` on its PATH: run
`craftsman-path bin/craftsman-helper` yourself, and hand the user the command
with that absolute path in place of `$(craftsman-path ...)`, preceded by a `cd`
to the project root, in this shape:
`cd "<project root>" && bash "<absolute path of craftsman-helper>" setup-config <the same flags> > .craft-config.yml`.

Quick Mode hands over the same command with fixed answers: `--stage
production` leaves the strictness to the plugin, `--guidance short` writes
`guided: false`, and `--project existing --team solo` change no line. Like
every redirection, it applies only when no `.craft-config.yml` exists at the
project root. With `--force` over an existing file, follow
**Project file, reconfiguring** below instead: show the exact full content and
the user edits the file themselves.

```bash
bash "$(craftsman-path bin/craftsman-helper)" setup-config --project existing --stage production --team solo --guidance short > .craft-config.yml
```

Read the project file back with `config_validate .craft-config.yml` and the
file as it is on disk (the `Read` tool). The strictness read-back after
[Step D](#step-d-take-the-baseline) keeps its place.

**Project file, reconfiguring** (a `.craft-config.yml` exists, a pre-v4 file
included). A redirection empties the file before the command runs, so it would
drop the keys the old file carried. Show the exact full content the file must
hold (the printed file plus the keys kept, or the migrated file), and the user
edits the file themselves.

**Global file** (`~/.claude/.craft-config.yml`: the `preferred_tools` of
`--global`, the migration of a pre-v4 global file, the walk-through's profile
merge). No command prints it, because it is a merge that keeps the machine
owner's keys. Show the exact resulting full content, every kept key included,
and the user edits the file themselves. Read it back with:

```bash
bash -c 'source "$(craftsman-path hooks/lib/config.sh)"; config_validate ~/.claude/.craft-config.yml && cat ~/.claude/.craft-config.yml'
```

When `preferred_tools` changed, also run `bash "$(craftsman-path
bin/craftsman-helper)" preferred-tools --check` and relay every line it prints.

Do not:

- retry the refused write through the shell (`Bash` with `printf`, `echo >`,
  `cat >` or `tee`) or through another tool (an `Edit` after a refused `Write`,
  a patch, a script). The refusal is about the file, not the tool.
- ask another session or another agent to write it.
- hand the user a `printf` command you built yourself. The project file comes
  from `setup-config`, the global file from the user's own edit.
- say "setup complete", print the Quick Setup Complete banner or any summary while a
  handed-over file is absent from disk or `config_validate` reports a problem
  on it. Name the missing file or relay what the validator printed, and wait.

---

## Quick Mode (`--quick`)

When `$ARGUMENTS` contains `--quick`, skip ALL interactive questions and auto-generate configuration:

### Process

1. **Detect stack** using Glob tool:
   - `Glob("composer.json")` → PHP detected
   - `Glob("package.json")` → Node detected
   - Map it to `{stack}` as [The configuration file (v4)](#the-configuration-file-v4) says: PHP only → `symfony`, Node only → `react`, both → `fullstack`, neither → `other`

2. **Extract user name** from git, for the summary:
   - Run `git config user.name` via Bash tool
   - Fallback: `"Developer"` if not configured

3. **Write the project file** with the `Write` tool: `.craft-config.yml` at the project root, the v4 block of [The configuration file (v4)](#the-configuration-file-v4), with the detected stack, `guided: false`, and no `strictness` line (the plugin derives it with `config_default_strictness`). When the write is refused, hand the user the Quick Mode command of [When a config write is refused](#when-a-config-write-is-refused) instead, and wait for it. That command applies only when no `.craft-config.yml` exists: with `--force` over an existing file, the user edits it themselves with the exact full content shown, as that section says for reconfiguring.

4. **Take the baseline** exactly as [Step D](#step-d-take-the-baseline) says.

5. **Validate and read back** with the command of [The configuration file (v4)](#the-configuration-file-v4). Report its values, not the ones you meant to write.

6. **Offer the preferred tools** of the workshop profile, from the project root:

   ```bash
   bash "$(craftsman-path bin/craftsman-helper)" preferred-tools
   ```

   Show each line as a proposal and repeat that nothing is installed (ADR-0019).

7. **Biases** stay all enabled, by id: `acceleration`, `scope_creep`, `over_optimization`.

8. **Display summary** (no questions asked), only once step 5's read-back passed. While `.craft-config.yml` is absent from disk or `config_validate` reports a problem on it, there is no summary: name the problem and wait.

```
Quick Setup Complete!

  Name: {name} (from git config)
  Stack: {stack read back by config_stack}
  Strictness: {strictness read back by config_strictness}
  Biases: all enabled
  Baseline: {what Step D recorded, or "already taken"}
  Preferred tools: {each tool step 6 named, or "none"} (proposed, not installed)

Config saved to .craft-config.yml (this project)
Run /craftsman:setup for full customization (situational questions, biases to monitor)
```

### Guard: Existing Config

If `.craft-config.yml` already exists at the project root (the workshop profile in `~/.claude/` is not a project config and does not stop a project setup):

```
Config already exists at {path}. Quick setup skipped.
Use /craftsman:setup --quick --force to overwrite, or /craftsman:setup for interactive reconfiguration.
```

Exit without changes unless `--force` is also present in `$ARGUMENTS`. A file without `v: 4` is a pre-v4 config: say so and offer the migration of [The configuration file (v4)](#the-configuration-file-v4) instead of skipping silently.

---
## Full interactive walk-through

For the long guided flow (welcome, profile questions, bias protection, stack, summary), read `references/interactive-walkthrough.md` in this skill's directory, and only when the user asks for the full interactive setup or the situational flow above cannot answer. Whatever the flow:

- Always use `AskUserQuestion` for interactive collection
- Use `Write` tool to create the config file. When the write is refused, follow [When a config write is refused](#when-a-config-write-is-refused)
- Validate the written file with `config_validate`, not only its YAML syntax: a pre-v4 file parses and is still read wrongly
- If reconfiguring, preserve rule-id overrides under `rules:` and every key of the global file the user added manually
