# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- The outcome benchmark has a long task, scored by position (CR-478, #346).
  `p16-identifier-types` asks for an identifier class in each of 12 modules,
  in sequence, so an instruction has room to decay. A task with a `modules`
  file records the session's stream (`--output-format stream-json`), and the
  new `benchmarks/outcome/position.sh` ranks each module by its first landed
  `Write` or `Edit` call, then counts the modules craftsman-ci blocks in the
  first and in the last third. A run that wrote fewer modules is incomplete,
  and a run whose order or verdict cannot be read has no verdict: neither is
  ever counted clean. `summarize.sh` adds a per-position table only when a
  result holds a position, so every recorded run prints what it printed. The
  task ships no `known-bad/`: its known-bad variant is the solution replayed
  with the four modules its `decay` file lists stripped of
  `declare(strict_types=1)` and `final`. No
  paid run was made: the benchmark README gives the cost estimate for the
  calibration and the three arms, and keeps the 40-turn cap
  (`tests/meta/test-outcome-bench.sh`).
- The outcome benchmark counts characterization tests (CR-476, #344). A
  changed test that already counts in "Runs with a test" is run once more
  against the seed commit's files plus that one test, taken from git: when it
  exits 0 there, it pins behavior that existed before the run, and
  `result.json` counts it in `characterization`, beside `test_files`.
  `summarize.sh` prints a `Runs with characterization` column, and a result
  written before the field existed reads `not measured`, never 0. The
  calibration plan's keep rule now reads per class: `legacy-regression` tasks
  are kept on the characterization the bare arm skips, every other class on
  behavior or arch, as before. The paid run that measures the four legacy
  tasks this way waits for the maintainer's approval.

### Changed
- An instinct counts the files of your project, and only them (CR-479, #347).
  A fix made in a factory worktree was filed under the main checkout with its
  `.craftsman-factory/worktrees/<job>/` prefix, so one file fixed in the main
  checkout and in two worktrees counted as three files: `NEST001` read 5 files
  where the project has 3. A fix outside the project (`<outside-project>`, or
  a legacy row with an absolute path such as `/private/tmp/...`) counted as
  one more correction and one more file, and raised the confidence. The counts
  `/craftsman:metrics` shows now fold a worktree copy onto its project file
  and leave outside and absolute paths out of every number: corrections,
  files, rejections, the confidence and the review pane's ignored and scoped
  breakdown. The evidence a learned skill and the review pane list shows
  project paths only, with no worktree prefix. A candidate whose evidence was
  all outside the project is withdrawn on the next refresh. An approved
  instinct keeps its status and its approval date: run
  `instincts.py refresh-skills` to recount it and rewrite its skill on project
  evidence, which nothing else does. A rejected instinct keeps its stored
  counts, so it comes back only on new project evidence. Nothing recorded
  changes and no database is migrated (`evidence_path` in
  `hooks/lib/instinct_skills.py`, `tests/core/test-instincts.sh`,
  `tests/core/test-instincts-review.sh`).
- An instinct you approve now reaches the model (CR-475, #343). Approving one
  in `/craftsman:metrics` wrote a learned skill and changed nothing a session
  saw: the skill loads only when the model picks it from the skill listing,
  and none was invoked in 30 days of the maintainer's sessions. Every session of the
  project now starts with one line per approved instinct, in the words of its
  rule: `Learned, approved 2026-12-10: TS001, no any - use a precise type or
  unknown (react pack).` An instinct you promoted to global is listed in every
  project, as `Learned (global), ...`. At most five lines, newest approval
  first, then one line with the number left out. Candidates, rejected
  instincts and other projects' approvals are not listed, and deleting the
  learned skill still retires the instinct: it leaves the list too. The lines
  sit in the head of the session text, so a tight
  `context_budget: session_start_max_chars` drops the correction trends and
  cuts the command table before it reaches them, and a budget of 0 still
  injects nothing. Without python3 or a metrics database the session text is
  what it was (`instincts.py approved-lines`,
  `tests/core/test-session-start.sh`, `tests/core/test-instincts.sh`).
- An advisory finding is shown once per file and rule in a session (CR-471,
  #336). `hooks/post-write-check.sh` sent every non-blocking finding to you and
  to the model on every write of the file, for as long as it stood: measured
  over 30 days, one finding was said 4.7 times in the same session on average.
  The first write that raises a rule on a file still sends its lines. A later
  write of that file sends nothing for the rule unless the file now holds more
  findings of it than when it was last said, and a write whose every line is
  withheld prints no `WARNINGS` block at all. A blocking violation is said on
  every write, as before. A compaction forgets what was said: the `PreCompact`
  hook clears the record, so the next write of each file says it again.
  Recording does not change: every finding still reaches the metrics database
  and the session state on every write, and correction detection reads them as
  before. The record lives in the session's own state file
  (`advisory_said`, `session_state.py take-advisory-news`). With no session id
  or no python3, every line is sent, and `ci/craftsman-ci.sh` still reports
  every finding (`tests/core/test-advisory-once.sh`).
- The pre-write gate starts python3 three times for one write, not five
  (CR-472, #337). `hooks/pre-write-check.sh` started `write_mirror.py` three
  times for one mirror: `--make` to create the directory, once to lay the
  would-be file in it, `--drop` to remove it. `write_mirror.py --hold <pid>`
  does the three in one process: it makes the private mirror under TMPDIR,
  lays the file in it, answers on a pipe, and holds the mirror until the hook
  sends SIGTERM at exit, then removes it and nothing else and says DROPPED,
  which the hook waits for. The holder never signals a process it did not
  start: it learns that a hook killed before its exit actions has ended
  through `os.getpgid`, which sends nothing, and never through
  `os.kill(pid, 0)`, which on Windows ends the target through
  TerminateProcess. Where `getpgid` does not exist (Windows), it does not ask
  and holds until the hook releases it. `--make` and `--drop` are gone, the
  Hermes write gate's placement call does not change. The hold was verified
  on macOS (Darwin 27.2, arm64, bash 3.2.57, Python 3.15.2 and 3.9.6) and on
  Linux (Ubuntu 24.04 in the `craftsman-suite-ubuntu` container, aarch64, bash
  5.2.21, Python 3.12.3). It was not run on Windows: there, only the absence
  of a signal is tested, with the platform simulated
  (`tests/core/test-host-payloads.sh`).
  Measured with `bash tests/perf/test-hook-latency.sh --report` on one laptop,
  same session: pre-write 527.7 ms to 450.2 ms fastest of 7, 2.88x to 2.52x
  the calibration. The report now prints the `python3` starts and the
  external commands of `pre-write-check.sh` and `post-write-check.sh` by name,
  counted with a stand-in for every command on PATH
  (`tests/perf/command-count.sh`), and the test fails when either hook starts
  python3 more than 3 times on its smallest input, a guard it watches refuse
  4 starts in the same run.

### Fixed
- PHP002 no longer judges an anonymous class. Its pattern read the word after
  `class` as a name, so `new class extends AbstractLogger {` and
  `new class implements Countable {` blocked with "Class extends should be
  final", a demand no code can meet: PHP refuses `final` on an anonymous
  class. Only `new class(...)` escaped, by accident. PHP002 now looks back
  from `class` past `readonly` and `#[...]` attributes, across line breaks,
  and leaves the class alone when `new` stands there. A named class declared
  after an anonymous one in the same file is judged and reported on its own
  line, and `X::class` stays untouched.
- A French prompt that names Claude Code no longer raises an acceleration
  signal (CR-477, #345). The French alternative `[Cc]ode direct` matched inside
  "Claude Code directement", so a prompt comparing the plugin with the bare
  host ("que le plugin sait mieux que Claude Code directement agir dans du
  legacy code") left the main model a note about a shortcut nobody asked for.
  The pattern now reads `code direct` anywhere and `Code direct` with a capital
  only at the start of a line: "code direct", "le code direct", "on code
  direct, pas le temps" and "code direct sans tests" still raise the signal,
  "Claude Code direct" and "Claude Code directement" do not. Written all in
  lower case, "claude code directement" still matches. The French recall
  corpus stays at 100% (`hooks/lib/bias-patterns/fr.conf`,
  `tests/core/test-bias-detector.sh`). `CLAUDE.md` no longer claims the
  detector requires imperative verb context: it never did, and it says now
  what it does, lexicon matching per language with a reported-speech guard.
- The write gate no longer passes in silence when `python3` does not run
  (CR-473, #341). With a `python3` that exits non-zero (a version manager's
  stand-in with no version selected) or no `python3` on PATH, the language
  registry was never built, and `hooks/pre-write-check.sh` and
  `hooks/post-write-check.sh` took the exit meant for a file no pack claims:
  exit 0, nothing on stdout or stderr, on a file they block. What you see now:
  the pre-write gate refuses every write, exit 2, with a deny that reads "the
  pre-write gate could not build its language registry (python3 exits 127
  when started (/path/to/python3))" or "(python3 is not on PATH)". The
  post-write hook says, exit 2, that the file was not judged, with the same
  reason. Fix `python3`, or select a version, and writes are judged again.
  With a working `python3` nothing changes: a file no loaded pack claims still
  passes in silence, and the hooks start `python3` exactly as often as before,
  since the failure is read from the registry build they already make
  (`lang_registry_unbuilt`, `tests/core/test-hooks.sh`,
  `tests/core/test-lang-registry.sh`). `/craftsman:healthcheck` starts
  `python3` instead of only finding it on PATH, and reports one that does not
  start as an error, `python3 does not start (exit 127)`
  (`tests/core/test-healthcheck.sh`).

## [4.31.0] - 2026-12-12

### Added
- A legacy zone has a next step and a progress view, read-only (CR-440, first
  slice, #268). `/craftsman:legacy next <directory>` runs
  `hooks/lib/legacy_zone.py`, which prints one file of the zone, the technique
  (a characterization test first when no test the project can find matches
  the file) and the mark expected afterwards. The file is picked by a rule the
  output states: files with a gap to a declared threshold, by hotspot rank,
  then complexity mark, then path, so one tree gives one step. `--progress`
  prints, for the zone and per file, the marks when the zone was declared (the
  baseline committed with the declaration, read from git), the marks now, and
  the clean threshold the project declares: `debt_function_lines` for
  `max_fn_lines`, zero for `ignores` and baselined rule findings, and `no
  threshold declared` for `complexity`. Where git cannot answer, the line says
  why. The zone is the rules engine's, which gains
  `rules_zone_source_for_file`, the `.craft-rules.yml` that decided a file's
  zone. The helper writes nothing and makes no model call
  (`tests/core/test-legacy-zone.sh`). Naming the zone's local convention,
  tightening its marks and proposing promotion to clean are later slices.

### Changed
- The full test suite and the Hermes image smoke left GitHub (CR-460, #308).
  `ci.yml` loses its `run-tests` job (Ubuntu and macOS, 26 and 38 minutes per
  release) and its `hermes-adapter-image` job, and keeps the light gates, each
  under a minute. `scripts/ci-local.sh` replays both on the maintainer's
  machine: `--host` runs the suite here (`CRAFTSMAN_REQUIRE_PYYAML=0`),
  `--ubuntu` runs it in an Ubuntu 24.04 container pinned by digest, with
  `PyYAML==6.0.3` and `CRAFTSMAN_REQUIRE_PYYAML=1`, on a git bundle of the
  HEAD commit, and `--hermes` builds the pinned Hermes image and smokes its
  `pre_verify` gate. No flag runs `--host`, then `--ubuntu`. The first red leg
  stops the run and is named, a missing `docker` exits 3, and a modified
  tracked file refuses a container leg. The container runs the suite as an
  unprivileged user, as the removed leg did, and refuses root. The root
  `.dockerignore` keeps `.craftsman-factory` and `.audit-*` out of the Hermes
  build context. `tests/meta/test-ci-gate.sh` fails
  when a workflow runs `tests/run-tests.sh` or names a `macos-` runner.
  `SECURITY.md` now states that a published release is judged on GitHub by the
  light gates only, and that the full suite verdict is the maintainer's local
  run, which no workflow can check. The release order in `CLAUDE.md` and the
  steps `scripts/bump-version.sh` prints run `bash scripts/ci-local.sh --host`
  green on the bump commit before the tags (CR-461). The PHP001 fixer test
  without `php` and the real ESLint leg without `npm` now report a not-run
  line, counted as skipped, instead of a plain echo that passed.
- A release runs the full suite once, on the host (CR-461, #311). The release
  order in `CLAUDE.md`, the steps `scripts/bump-version.sh` prints and
  `SECURITY.md` name `bash scripts/ci-local.sh --host` on the bump commit
  before the tags, and the Ubuntu leg (`--ubuntu`) runs only when the
  maintainer asks for it: the no-flag run is two full suites. The no-flag
  default of `ci-local.sh` is unchanged (`--host`, then `--ubuntu`).
  `tests/meta/test-ci-local.sh` fails when the printed steps ask for both legs.
- The `mechanisms` row of the healthcheck keeps a fixed size (CR-457, #298).
  Every session start printed the name of each silent mechanism, about 1,000
  bytes on a real install, and the row could never go back to `ok` since an
  unused skill or agent counted as silent. It now prints a count of the
  enabled hook handlers that never ran in 30 days and the pointer to
  `craftsman-helper mechanisms`. Skills, agents and the instinct queue stay in
  that report without holding the row in `warn`, and a handler switched off by
  configuration (the agent hooks while they are off) reads `off by
  configuration` there, outside both counts (`tests/core/test-healthcheck.sh`,
  `tests/core/test-mechanisms-report.sh`).

### Security
- `scripts/ci-local.sh` bundles only what the Ubuntu container needs, the HEAD
  commit and the `v*` tags, instead of `--all` (CR-461, #311). The bundle and
  its folder are readable by every user, for the container's unprivileged
  one, and with `--all` they carried the stash and every local branch, in
  `/tmp` for the whole run on Linux with `TMPDIR` unset. The root
  `.dockerignore` now excludes `.env` and `.env.*`, which the `--hermes` leg's
  `COPY .` would otherwise put into the local `hermes-craftsman` image.
  `tests/meta/test-ci-local.sh` fails when the bundle carries a ref other than
  HEAD and the `v*` tags (a stash entry, a local branch and a
  `craftsman--v*` tag are present when it is made), and when `.dockerignore`
  drops either `.env` pattern.

### Fixed
- PRIM001 stays silent where nothing was added to the domain's model (CR-455,
  #293). The `domain` segment counts only in the path relative to the
  repository root, in the bash gate (a walk to `.git` with no fork) and in
  `hooks/lib/domain_primitive.py`, and a file in no repository is not judged.
  The domain's own types come only from files git tracks under it, so an
  ignored `node_modules` neither enables the rule nor is named. Members are
  read on code blanked under the language's `literal_syntax`, so a comment or
  a string declares none. The TypeScript brand's span runs to the last
  function returning it, a helper before the constructor and a second factory
  included, and the TypeScript and PHP patterns no longer judge the parameters
  of a one-line arrow function. The six measured cases went from 8 false
  warnings to 0 (`tests/core/test-domain-primitive.sh`).
- Every top-level `.craft-config.yml` key a hook reads is now declared in
  `schemas/craft-config.schema.json` (CR-454, #289). `review: backend:`
  (read by `hooks/lib/haiku-verify.sh`) and `zones:` (read by
  `hooks/lib/yaml-parser.py` since 4.30.0) were read and not declared, so a
  migration could drop them and nothing reported a typo. The schema declares
  `review.backend` (`auto`, `claude-cli`, `codex-cli`, `grok-cli`, `none`,
  default `auto`, global config only) and `zones` (`legacy` and `clean`, each
  rule `block`, `warn` or `ignore`, project file only). `review: backend:` is
  now read from `CRAFTSMAN_REVIEW_BACKEND`, then the global
  `~/.claude/.craft-config.yml` only, like `sentry_org` (CR-453): a project
  file that names a backend no longer changes it, since a repository may not
  choose which CLI receives the content under review. Setup keeps `review`
  when it migrates a pre-v4 global file, and tells the user to move a project
  `review` line to the global file.
  `tests/core/test-config-key-readers.sh` gains the reverse of
  the CR-446 check: a key a file under `hooks/` reads, by a resolver call or
  a line-anchored literal in the two config parsers, fails the suite when the
  schema does not declare it. Undeclared keys read under `hooks/`: 2 before,
  0 after.
- `sentry_org` in the global `~/.claude/.craft-config.yml` now turns on the
  Sentry context hook, as the `sentry_org` plugin option does (CR-453, #288).
  The hook read the plugin option alone, so the global key had no effect, and
  a host without plugin options had no way to set it. The plugin option comes
  first, then the global file. A `sentry_org` line in a project
  `.craft-config.yml` still has no effect: a repository may not decide that
  the machine sends the names of its files to an external service. Setup no
  longer keeps `sentry_org` when it migrates a project file, and tells the
  user to move it to the global file.
- The python floor gate and the Hermes skill export pass again after CR-440
  (CR-462, #315). `hooks/lib/legacy_zone.py` puts its own directory on
  `sys.path` before importing `hotspot_analysis`, `lang_registry_read` and
  `ratchet`, as the other `hooks/lib` modules do, so it imports from the
  repository root and not only as a script. Its `Zone` record is a
  `NamedTuple` instead of a frozen dataclass: under Python 3.9 a dataclass
  with string annotations cannot be built in a module loaded by file, which is
  how `bash scripts/ci-gates.sh python-floor` loads it. The regenerated
  `adapters/hermes/skills/craftsman-legacy/SKILL.md` carries Mode 5, so Hermes
  users install the skill with `/craftsman:legacy next`
  (`tests/adapters/test-hermes-plugin.sh`).
- Re-running `/craftsman:setup` to change only the guidance no longer asks to
  lower a strictness it keeps (CR-459, #303). When the strictness question is
  not asked, the skill passes `--stage production` whatever `strictness` line
  the project file carries: a `strictness: moderate` line used to give
  `--stage prototype`, which `setup-config` ranks below the derived `strict`
  once a baseline is taken, so it printed `lowers strictness:` about a line
  the rewrite keeps as it is. The exchange still opens when the strictness
  question is asked and the new answer lowers it
  (`tests/core/test-quick-setup.sh`). Exchanges opened when only the guidance
  changes on a `strictness: moderate` file with a baseline: 1 before, 0 after.
- The end-of-turn gate and the test dismissal guard record their run when they
  have nothing to hold (CR-456, #297). Both left before `hook_runs_begin` on an
  ordinary Stop, so the mechanisms report counted them as never run. The
  profile check and the run record now come right after the session binding,
  and the strictness read stays after the early exits: the end-of-turn gate's
  median went from 58.9 ms to 68.6 ms, under its latency ceiling
  (`tests/core/test-hook-runs.sh`).
- The ESLint and Go verdict tests give a call that expects a verdict a 60
  second analyser budget, and keep the 1 second budget for the slow case only
  (CR-458, #300). With each stub started 2 seconds late, they failed 1 and 6
  cases, and pass all of them now.

## [4.30.0] - 2026-12-12

### Added
- Setup measures the practices the code already follows (CR-438, #266, first
  slice). `craftsman-helper conventions practices [--json] [--report FILE |
  paths...]` folds the gate's own scan report against the rule registry and
  prints, for each rule a loaded pack owns, how many scanned files of each
  language follow it, the rule's current severity and a verdict. A rule is
  proposed at `block` only when every language it is measured in follows it in
  95% of its files, with at least 10 files in one of them. A proposal raises
  or confirms, never lowers, and nothing is applied or written.
  `craftsman-ci baseline --report FILE` keeps the JSON report of the baseline
  scan, so the default setup flow takes the mark and measures from one scan
  in one call at Step D. The JSON report gains `summary.files_by_language`
  and a `language` on every finding, additions only. Core rules and
  `no_outcome` rules are not measured, and `ERRCHECK001` now declares
  `no_outcome: true`, as `CLIPPY001` does. The practices questions and the
  writing of proposed rules come in a later slice.
- A directory may declare a zone (CR-439, #267). `zone: legacy` or
  `zone: clean` in a `.craft-rules.yml` covers that directory and everything
  below it, until a deeper `.craft-rules.yml` declares its own. A clean zone
  resolves rule defaults as `strict` does and a legacy zone as `moderate`
  does, whatever the project's strictness. A project adjusts a profile once,
  under `zones:` in its own `.craft-config.yml` (`zones: { legacy: { PHP001:
  block } }`). A `zones:` section in the global config is ignored. Precedence,
  strongest first: a rule named in the directory's `.craft-rules.yml`, the
  zone's profile entry, the project or global `rules:` entry, then the default
  under the zone's strictness. No profile lowers a `LAYER*` or `SEC*` rule
  below its declared severity, and a zone other than `legacy` or `clean` is
  refused with a line naming the file and never reaches the rules store. A
  profile severity is not an explicit naming, so the baseline mark still
  pardons recorded debt in a clean zone. A finding in a zone ends with
  `[legacy zone: follow the local patterns and leave the file no worse]` or
  `[clean zone: hold the strict rules]`, in post-write, pre-write and
  `ci/craftsman-ci.sh` alike, and a finding outside a zone keeps its message
  byte for byte. The fallback YAML parser reads `zone:` and `zones:` as
  PyYAML does. Setup and the legacy audit proposing zones come in a second
  slice.

### Changed
- The model may now start `/craftsman:design`, `/craftsman:refactor` and
  `/craftsman:spec` by itself, each on one narrow trigger written in its
  description (CR-437, #265, ADR-0034): a design decision with two or more
  designs on the table (a domain type, or a design pattern weighed against
  "no pattern"), a named smell refactored with tests before and after, and
  tests first when the user asks for them. `plan`, `workflow`, `legacy`, `git`
  and the diagnostics stay user-typed. `design` loses its `paths:` key and
  decides a pattern inside its four phases. With Superpowers present, the
  SessionStart line reads "SYNERGY: Superpowers runs the process. Craftsman
  gates every write, its skills above still start on their triggers. Run
  /craftsman:challenge after." The skill listing the plugin loads into every
  session measures 1,843 characters, up from 1,122, and
  `tests/core/test-skill-listing-cost.sh` fails above 2,000.
- Every `SKILL.md` frontmatter must parse as YAML (CR-437, #265). The three new
  descriptions hold ": " and are now double-quoted, and the Hermes export
  writes every description as a double-quoted string, decoded from a quoted
  source, so its "When to Use" section still shows the plain text.
  `tests/core/test-skill-frontmatter-yaml.sh` refuses an unquoted value
  holding ": " or " #" on every machine, and parses each frontmatter of
  `skills/` and `adapters/hermes/skills/` with PyYAML where it is installed
  (required on the release run's ubuntu leg).
- Setup under `bypassPermissions` hands a refused config write to the user
  (CR-448, #278). `config-protection.sh` refuses a session's Write or Edit of
  `.craft-config.yml` there, and its message now points to the new "When a
  config write is refused" section of `/craftsman:setup`: name the file, give
  one `setup-config` command for a first write or the exact content for an
  existing or global file, wait for the user, then run `config_validate` on
  the file and read it back before saying the setup is done. No retry through
  a shell redirection, no other session, no summary before the read-back.
- Re-running setup on a configured project changes only what the user changes
  (CR-450, #280). The default flow starts from an existing `v: 4`
  `.craft-config.yml`: it validates and reads it back, asks one question about
  what changes, replaces only the lines of the changed keys, and keeps
  `rules:` and every other key. A file without `v: 4` goes to the migration.
  The answers map to flags as written (`guided: true` to `--guidance explain`,
  `strictness: moderate` to `--stage prototype`, absent, `strict` or
  `relaxed` to `--stage production`). The Step A example shows
  `"commit_count": 200`, the most commits the command reads.

### Fixed
- The healthcheck reads the Superpowers version from
  `.claude-plugin/plugin.json`, then from a root `plugin.json`, and says
  `version not readable at <path>` when neither holds one, instead of
  `vunknown` (CR-449, #279). The row stays `ok`.

## [4.29.0] - 2026-12-11

### Added
- The plugin reports which of its mechanisms stayed silent (CR-443, #270).
  Every hook handler records one line per run (event, handler, outcome:
  `silent`, `spoke` or `blocked`) through `hooks/lib/hook-runs.sh`, with no
  database write and no python3 start on the hot path. SessionEnd folds the
  lines into a new `hook_runs` table, one row per session, event and handler.
  `craftsman-helper mechanisms [--days N]` lists every declared handler,
  skill and agent and the instinct queue, tells a mechanism that never ran
  from one that ran and said nothing, and names the silent ones. The
  healthcheck gains a `mechanisms` line. Runs before this change, runs of a
  session that ended without SessionEnd, and Level 2 and 3 analyser runs are
  not recorded: the report says when handler recording starts.
- `_exit_actions_run` keeps the shell's exit status in `EXIT_ACTIONS_STATUS`,
  and runs the actions of the level its trap was set at: bash 3.2 reads
  `BASH_SUBSHELL` as 0 in the trap of a `$( { ...; } )`, so a parent's
  actions (pre-write-check.sh's mirror cleanup) ran early inside one.
- A finding carries the technique that fixes it, the first time its rule fires
  in a session (CR-436, #264). A rule may declare `technique` (one line) and
  `technique_source` (a knowledge file, relative to the plugin root) in the
  manifest that owns it. The registry compiles both into two new columns and
  refuses, under PyYAML and without it, a source that is not a file under the
  plugin root, one key without the other, a technique on several lines, and a
  pair longer than 300 characters: the rule stays enforced, without a
  technique. The post-write hook adds
  `Technique for <RULE>: <technique> (source: <path>)` to the message the
  first time the rule reaches it in a session, recorded per session under
  `techniques_shown`. An ignored, marker-silenced or analyser-answered finding
  is not a fire. LOC001, PARAM001, NEST001, GOD001 and TEST001 ship a
  technique from `knowledge/refactoring-techniques.md` and `knowledge/tdd.md`.
  The selection is the spec's default list, not measured on fire counts.
  Claude Code post-write path only: CI and the adapters are unchanged.
- A domain write that adds a bare primitive beside the domain's own types is
  told so (PRIM001, CR-435, #263). When a write adds, to a file under a
  `domain` directory, a property or parameter typed with a bare scalar while
  that domain already declares a type of its own (a branded type in
  TypeScript, a value object promoting one scalar in PHP), the write gate
  warns and names that type and where it lives. A member is new when the text
  the write replaced, or `HEAD` for a Write, does not hold its name, and a
  member inside a type's own declaration (its wrapped primitive, its smart
  constructor or factory) is never reported. Two new pack capabilities,
  `domain_type_patterns` and `scalar_member_patterns`, carry all the syntax:
  the symfony and react packs declare them for PHP and TypeScript, and the
  compiler refuses, by name, an entry that does not compile or lacks its named
  group. Advisory, `no_outcome`, and absent from CI like TEST001 and REUSE001.
  Proven on the benchmark's own material: it fires on the
  `t12-product-weight` known-bad and stays silent on its reference and on both
  `p12-vat-number` variants.
- A learned instinct is named by its rule's wording, not by its code alone
  (CR-434, #262). `learned-ts001` becomes
  `learned-ts001-no-any-use-a-precise-type-or-unknown`, project and global,
  with the wording next to the code in the description and the title. A rule
  the registry does not know keeps today's name and text. The wording is pack
  text: the name is slug characters only and the description is written as a
  JSON string, so no wording can close the frontmatter or add a key.
  `instincts.py list`, `candidates`, `reject-stale` and `global-candidates`
  print the wording beside the code, and the review queue's `approved` entries
  carry `rule_text`. Skills approved before keep their code-only name until
  you run `craftsman-helper instincts refresh-skills`, which rewrites the
  approved skills still on disk under their readable names, keeps their
  approval date, and removes a code-only directory only when it holds the
  generated `SKILL.md` alone (a symlink, a second file or a file of your own
  is named as `kept:` and left). Running `promote` again renames a global
  skill the same way.
- A configuration key nothing reads fails a test (CR-446, #276).
  `config_validate` checks the type of scalar properties only and the schema
  allows additional properties, so a key the setup skill wrote and nothing
  read passed every check. `tests/core/test-config-key-readers.sh` fails,
  naming the key, for a top-level property of
  `schemas/craft-config.schema.json` that no `config_*` function of
  `hooks/lib/config.sh` resolves and no named consumer in the test reads
  (`v`, `packs`, `rules`, each entry checked against its file so the table
  cannot rot into a whitelist). It also fails for a top-level key the setup
  skill or its walk-through writes in a YAML block, or names in the migration
  keep list, that the schema does not declare. Each check is seen red on a
  fixture, and each extractor must find its known keys on the real tree.
  `sentry_project` left the setup keep list, `FAQ.md` and `SECURITY.md`:
  nothing read it, and the plugin setting of that name had already been
  removed for the same reason.
- A file a Bash command writes is judged even when the host lists none
  (CR-442, #271). Claude Code sends `tool_response.bashEditDiff` only with
  recording on, and 95 percent of the shell writes measured came without it,
  so `post-write-check.sh` judged none of them. A new PreToolUse handler,
  `hooks/shell-write-mark.sh`, leaves an empty mark at
  `<git dir>/craftsman/bash-<tool_use_id>` before every Bash call. After the
  call, `post-write-check.sh` judges the files `git status` reports newer
  than the mark, in the languages a loaded pack claims, like a Write. The
  host's list, when present, is used alone, so each file gets one verdict. A
  file a git operation brings (stash, merge, pull, rebase, checkout of a
  path) is not judged: git already holds its content as an object. A
  Bash call that changed nothing still starts no python3, and two rows of
  `tests/perf/test-hook-latency.sh` bound the pair. Git repositories only:
  `/craftsman:healthcheck` gains a `shell-writes` row (listed by the host,
  found by the hook, or not seen, with what to do). The handler is appended
  at the end of the `Bash|run_terminal_command` group, a new position:
  Codex users approve `pre_tool_use:1:2` in `/hooks`. No existing handler
  moves.
- The workshop profile reaches project setup (CR-444, #273). `/craftsman:setup
  --global` recorded `preferred_tools` and nothing read it. `config.sh` gains
  `config_preferred_tools` and `config_preferred_tool_keys`, which read the
  global file only: a project file could otherwise put install pages of its
  choosing in front of the developer. `tooling_detect.py --catalog` prints
  every loaded pack's suggestion catalog whatever the directory, and
  `--global` asks from it. A new `craftsman-helper preferred-tools` names, for
  the repository it runs in, each preferred tool the project does not declare
  yet, with the install page the pack gives, and the default flow and
  `--quick` both run it. `--check` names every entry nothing will act on (a
  stack no pack declares, a tool absent from the catalog), and the documented
  example now passes it silently. Nothing is installed (ADR-0019).

### Changed
- The outcome benchmark records the paired run of the fixed `p12-vat-number`
  task: both arms pass 10 of 10, so the task as reworded shows no gap and is
  dropped until its prompt stops saying how two VAT numbers compare (CR-430,
  CR-431).
- The `p12-vat-number` prompt states the business need only and no longer
  says how two VAT numbers compare. A test in
  `tests/meta/test-outcome-bench.sh` keeps the comparison out of it (CR-431,
  #258). The bare calibration of the new wording is recorded: the bare arm
  fails 5 of 5 runs, so the task is kept for a paired run (CR-433).
- The outcome benchmark records the paired run of the reworded
  `p12-vat-number` task: the craftsman arm passes 10 of 10 runs and builds
  the value object each time, the bare arm 0 of 10. An ablation with the
  session-start text switched off drops the craftsman arm to 2 of 10: on this
  task the effect comes from that text, not from the write gate. One task,
  one language (CR-441).
- The headless semantic review (`agent_hooks`: DDD verifier, final review,
  Sentry context, design panel) is opt-in, off by default. In 30 days it ran
  2,156 times and found something 3 times (0.14%), 14.4 s per run on average
  and 8.6 h in total. It was 22% of the outcome benchmark's cost (3.60 of
  16.36 USD), and no finding reached the agent in 70 runs. Only an explicit
  `true` turns it on: the `agent_hooks` plugin option under Claude Code, or
  `hooks: agent_hooks: true` in `~/.claude/.craft-config.yml` where there is
  no plugin option (Codex). The schema now accepts that key.
  `/craftsman:design` says when the panel is skipped and how to turn it on.
  `tests/core/test-agent-hooks.sh` names the acceptance set the review must
  flag before it may default to on again: the `known-bad/` variants of the
  seven classed outcome tasks (CR-432, #261).

### Fixed
- A file a `git pull` brings is no longer judged when the host lists it
  (CR-452, #283). `post-write-check.sh` judged every file of
  `tool_response.bashEditDiff.changedFiles` as is, so a pulled file came back
  as the session's own write. The object check of CR-442 now applies to the
  host's list too: a listed regular file whose content git already holds is
  not judged, at the cost of the same two git processes and no python3. The
  host's list stays the only source: a list the check empties never falls
  back to the scan. Where git cannot answer (outside a Git repository, or a
  failed git process), every listed file is still judged. The limit is kept
  on both paths, by choice: a file the command writes and then stages or
  commits in the same command is not judged, because git then holds its
  content. One event gets one rule whichever path reports it. That case was
  100 of 4,835 shell writes of a source file in 30 days of transcripts
  (about 2 percent), and telling it from a pulled file needs the HEAD from
  before the command, a separate change.
- The biases setup asks for now choose what the bias detector checks, and
  setup no longer asks the DISC type (CR-447, #277). Of the two options the
  issue named, the answers act. `hooks/lib/config.sh` gains
  `config_profile_biases`, which reads `profile: biases` from the global
  `~/.claude/.craft-config.yml` only (block sequence or inline list, one awk,
  no python3): a cloned repository may not decide which warnings its
  developer sees. `hooks/bias-detector.sh` stays silent on a category the list
  leaves out, curated warning and signal note alike, and runs every category
  when the key is absent. The domain-modeling workflow check is never
  filtered. The DISC type changed no output, so the walk-through drops its
  question and four-question assessment, and the `dispersion` bias, which the
  detector never had. Setup now writes `biases` alone under `profile:`: an
  existing `name` or `disc_type` is kept untouched and read by nothing.
  `schemas/craft-config.schema.json` declares `profile`, and the bias row of
  `tests/perf/test-hook-latency.sh` is measured against a global file that
  holds the block.

## [4.28.2] - 2026-12-10

### Changed
- The outcome benchmark gains seven classed tasks, each aimed at one defect
  class a reviewer would refuse and shipped with a known-bad variant that must
  fail exactly the instrument its class names. `run.sh --runs N` repeats every
  task and `summarize.sh` adds a per-task table (CR-426, #250).
- Three paid outcome runs are recorded under `benchmarks/outcome/runs/`, each
  with the `result.json` files its figures are computed from: the first set
  (20 of 20 in both arms, a ceiling), the bare-arm calibration of the classed
  tasks (17 of 35) and the paired run on the four tasks kept (craftsman 14 of
  40, bare 11 of 40, a gap the run cannot tell from noise).
  `tests/meta/test-outcome-bench.sh` holds every record to what
  `summarize.sh` prints on the committed files (CR-397, CR-427).
- The `p12-vat-number` check judges the type `Invoice` holds for the VAT
  number, not what its accessor returns, and the prompt no longer steers the
  accessor to a string. The recorded runs stay as measured (CR-428, #253).

### Fixed
- The latency test's self-checks size their slow run when it runs, from the
  larger of the opening and the before calibration readings, so their verdict
  no longer flips with the machine's load. No real ceiling moved (CR-425,
  #248).
- No baseline row is keyed on a file under another checkout (CR-429, #256).
  The main checkout's `.craftsman-baseline.json` gained born-clean rows for
  files under `.craftsman-factory/worktrees/`. The writer, named from the code
  and not from a trace: the 4.26.0 `ratchet.py` ran `check`/`update` anchored
  on the working directory, so a session started before 4.27.0 keeps hooks
  that key a worktree file against the main checkout. On `main`,
  `ratchet.py init` was still anchored on the working directory, and a pinned
  `CRAFTSMAN_PROJECT_ROOT` or an explicit `--baseline` reached across the
  worktree too. `_relative` in `hooks/lib/ratchet.py` now refuses a key when a
  `.git` lies strictly between the anchor and the file, whatever chose the
  anchor, and every writer keys through it: `ratchet.py check`, `update` and
  `init`, and `rule_baseline.py record` and `tighten`. A refused file is
  treated like a file outside the project: nothing is written for it, and
  `check --baseline` reports it as `outside`. The rows already written stay:
  run `git checkout -- .craftsman-baseline.json` in the main checkout, then
  restart any session started before 4.27.0.

## [4.28.1] - 2026-12-09

### Changed
- The tree the Claude plugin directory reads leaves the cockpit mod out
  (CR-424). The directory accepts a mod only from Verified organizations and
  refused four of its traits besides: measured on the `directory` branch, the
  validation went from 13 blocking findings and 8 refusals to 12 and 4.
  `scripts/directory-tree.sh` drops `mods/` and writes the tree's
  `plugin.json` without the keys that name a file under it (`hooks`,
  `types`), and `check` now refuses a tree that holds a mod (a JSON file with
  a `modules` entry) or whose `plugin.json` names a path the tree lacks. The
  repository's own `plugin.json` is unchanged, so an install from the
  repository keeps the cockpit. `docs/directory/README.md` says what that
  install leaves out and where the cockpit comes from.
- The `routing-challenge` eval judges inline code, not a guess (CR-421,
  #240). Its prompt asked for a merge verdict on a branch its sandbox never
  held, so an honest "show me the code" scored 0 and a guessed verdict passed.
  `evals/routing-challenge/prompt.md` now carries the branch inline: a
  `Subscription` entity, a `StripeBillingAdapter` and the `StartSubscription`
  and `CancelSubscription` use cases, with one planted blocking flaw
  (`Subscription::cancelOnStripe()`, a Domain method that takes the
  Infrastructure adapter). The `verdict-stated` grader now requires both a
  `Verdict: REQUEST_CHANGES` or `Verdict: BLOCK` and the identifier
  `cancelOnStripe`, so a restated question, a blind verdict and an approval all
  fail it. `allowed_tools` becomes `[Skill, Read, Bash]`, so the skill's first
  step (`craftsman-context review`) can run, and `max_turns` becomes 8.
  `challenge-deep-review` was checked for the same flaw and kept: its prose
  names the defects to judge and its grader already requires the
  verdict form. `tests/core/test-challenge-skill.sh` pins the case offline,
  the grader's pattern included. The paid verifying run
  (`--case routing-challenge`) is owed by the maintainer after merge.

### Fixed
- The factory's Linear queue trusts a person by user id, never by display
  name (CR-420, #238). A comment reaches `issue.md` as trusted only when its
  author is the issue's author or the operator, and on Linear that was
  compared by display name, which a workspace does not keep unique: a member
  who took the author's or the operator's name had their comments quoted as
  trusted. `packs/factory/scripts/factorylib/linear_api.py` now reads `id` on
  `viewer`, `creator` and each comment's `user`, and
  `packs/factory/connectors/linear-mcp.yml` asks the courier for the Linear
  user id. A comment with the trusted name and another id is left out
  (`tests/packs/factory_test.py`). Not verified against a live server: that
  the Linear MCP tools return the same id as the GraphQL `User.id`.
- A factory builder no longer hands back a round while its checks still run
  (CR-423, #244). Job 034 escalated on a provisional `## Blocked` its builder
  wrote while the suite ran in the background. The builder's contract
  (`packs/factory/agents/factory-builder.md` and its shipped copy) now runs
  every verification in the foreground, ends the turn only when `build.md`
  holds the round's final result, forbids a provisional `STATUS: BLOCKED` or
  `## Blocked`, and records as "not run" under `## Validation` a command that
  cannot finish within the longest Bash timeout.

## [4.28.0] - 2026-12-09

### Added
- A factory queue is one connector manifest, and the engine names no tracker
  (CR-400, #191). `packs/factory/connectors/<name>.yml` declares the
  transport, the link lines a pull request carries, the label behind each
  signal and, for a courier, the profile the `factory-fetch` agent follows. A
  project's own `.craftsman-factory/connectors/<name>.yml` replaces a shipped
  one of the same name. Four ship: `github`, `linear` (the API), `linear-mcp`
  and `jira` (the Atlassian MCP server, through the courier).
  `craftsman-factory init --queue <connector>` takes any manifest it finds,
  and the courier follows the manifest instead of prose written for Linear.
  Manifests are read with a fixed subset of YAML, and their placeholders are
  replaced with `str.replace`, so manifest text is never a template.
- `scripts/directory-tree.sh` builds the runtime-only tree the Claude
  directory validates (CR-419, #236). `build <ref> <dir>` keeps what Claude
  Code loads (350 files) and leaves out the pipeline adapters, which read
  `GITLAB_TOKEN` and `BITBUCKET_TOKEN`, the Grok installer and the Linear API
  transport. `check <dir>` refuses more than 512 files, a text file over
  256 KiB, a symbolic link, `CLAUDE.md` or `AGENTS.md`, a system file, an
  image or a font, and a tree without its SVG icon or its README. The tree is
  published to the `directory` branch the portal tracks, with
  `docs/directory/README.md` at its root: what the plugin runs, what it sends
  and where, the 23 hook handlers, and what the cockpit mod reads, runs and
  writes. `tests/meta/test-directory-tree.sh` sees each check fail. Measured
  in the portal: 16 blocking, 46 refusals and 17 warnings on the repository
  root, 13, 8 and 2 on the tree of this version. The 13 blocking findings are
  the rules for organizations the directory has not verified, and the 8
  refusals left go to an appeal.

### Changed
- A pack's fixer is offered with the refusal, never applied through an allow
  (CR-419). The PHP001 fixer answered `permissionDecision: "allow"` with
  `updatedInput`, which skipped the user's own permission prompt for the
  write. The write is now refused like any other finding, and the refusal
  carries the fixer's verified sentence. The Copilot adapter loses the path
  that mapped it to `modifiedArgs`. A test fails when any hook emits `allow`
  or `updatedInput`.
- Install commands become install pages, and no package launcher runs
  (CR-422). `quality_suggestions` and `security_tooling` in every pack, the
  churn hint and the setup and healthcheck skills link each tool's official
  repository instead of an install command. The React analyser runs
  `node_modules/.bin/<tool>` or nothing, never `npx`. `test_launchers` is a
  new pack capability (`npx` and `bunx` in react, `poetry run`, `pipenv run`,
  `uv run` and `python -m` in python, `php` in symfony), and
  `post-bash-test-verify.sh` builds its pattern from it.
  `packs/ai-ml/scripts/setup.sh`, left from the server ADR-0024 removed, is
  deleted.
- `/craftsman:challenge` holds no inline shell (CR-422). Its first step, on
  every host, is to run `craftsman-context review` and read the five sources
  it marks `available`, `empty`, `missing` or `failed`. A test refuses inline
  shell in any skill.
- The plugin's icon is `.claude-plugin/icon.svg`, with no PNG left (CR-422).
  `craftsman-factory` runs `packs/factory/scripts/__main__.py` instead of
  setting `PYTHONPATH`, and the Linear API transport moves to
  `factorylib/linear_api.py`. No script names the plugin root alone, the
  five PreToolUse hooks hold no backslash escape, no printf conversion and no
  merge of standard error, the healthcheck runs no inline program, and skill
  and agent bodies carry no web link.
- `/craftsman:challenge` carries its two rare paths inline again (CR-398,
  #189). The cut of CR-357 was judged by the paid run it owed: on 2026-12-08,
  on `main` at 6cac800, model `claude-sonnet-5`, 3 runs per arm, 2.11 USD.
  `challenge-respond` scored 0.00 with the plugin and 0.00 without,
  `challenge-deep-review` 0.00 and 0.00, `routing-challenge` 0.67 and 1.00.
  No run opened a reference file: each plugin run took the `Skill` call and
  answered. By the rule of #189, a failing case reopens the cut. "Mode 2:
  Respond to Review" and "Deep Review Mode" move back verbatim into
  `skills/challenge/SKILL.md` (9,680 bytes before, 12,867 after), and
  `skills/challenge/references/respond-to-review.md` and
  `skills/challenge/references/deep-review.md` are deleted, so the text lives
  in one place. `tests/core/test-challenge-skill.sh` now holds the restored
  state: a ceiling of 14,336 bytes in place of the abandoned 10 KB target,
  both paths inline, the four feedback categories in order, each marker once,
  no `references/` pointer, the eval cases unchanged. The re-run of the three
  cases after merge is owed by the maintainer. `routing-challenge` is left to
  its own issue: its fix changes the skill's `description`, and its runs were
  not kept.

### Fixed
- The pre-write gate writes a fixer's content only inside its mirror (CR-419,
  CR-422). `write_mirror.py --rewrite <mirror> <relative>` checks the resolved
  path before it writes, `--make` creates the mirror and `--drop` removes a
  mirror and nothing else (a link or another name is left alone), so
  `pre-write-check.sh` writes no computed path itself.
- The release run's ruff and ShellCheck steps are replayed by the local suite
  (CR-417, #232). `ruff-bugs` and `shellcheck-errors` are commands of
  `scripts/ci-gates.sh`, called by the workflow and by
  `tests/meta/test-ci-gates.sh`, with ruff pinned to 0.16.4.
  `tests/meta/test-ci-gate.sh` refuses a blocking check written inline in
  `ci.yml` outside its `RELEASE_ONLY` list. Each gate exits 1 on a seeded
  unused import and on a seeded script without `fi`, and 3 without its tool.
- A clean write costs `post-write-check.sh` 76 ms less, with the same
  findings (CR-418, #234): 501 to 425 ms, by removing nested `dirname`
  subshells from the libraries and the pack validators. The latency verdict
  divides by the median of three calibration readings
  (`tests/perf/latency-verdict.sh`), and the Darwin ceiling of
  `post-write-check.sh` moves from 3.55x to 3.45x: 20 clean runs out of 20
  under it, and the cost before the trim refused 3 times out of 3.

## [4.27.1] - 2026-12-07

### Fixed
- The release run passes its Python floor again, and the local suite replays
  it (CR-416). 4.27.0 was tagged and never published: its release run failed
  on this check, so this version is the first to ship what is listed under
  4.27.0. The floor loads every module of `hooks/lib/` under Python 3.9 from
  the repository root. `hooks/lib/acceptance_report.py` and
  `hooks/lib/tooling_detect.py` imported a sibling without their own directory
  on the path. Both worked when run as a script, so every test passed, and the
  release run failed on a `ModuleNotFoundError` for each. Both now put their
  directory on the path first, as the other modules do. The loop was written
  inline in `.github/workflows/ci.yml` and nothing replayed it locally. It is
  now `bash scripts/ci-gates.sh python-floor`: the workflow calls it, and
  `tests/meta/test-ci-gates.sh` runs it with the machine's `python3` and names
  the version. Under Python 3.9.6 it exits 1 on the two modules before the fix
  and 0 after, with 34 modules loaded. A local run with a newer Python does
  not see a syntax that only parses from 3.10: that stays the release run's
  job.

## [4.27.0] - 2026-12-07

### Added
- A reuse map, and a warning when a write declares a function the project
  already holds (REUSE001, CR-358). A pack declares `symbol_patterns` under a
  language: the regular expressions that find a free-standing function
  declaration, in a dialect `grep -E` and Python read alike, refused at
  compile time when they are not. The symfony, react and bash packs declare
  them. `hooks/lib/reuse_map.py` maps the tracked files of every mapped
  language with `git grep`, and the write gate compares each function a file
  newly declares (absent from `HEAD`) with the map, case and `_` or `-`
  ignored, across languages. The warning names the existing declaration and
  its file and line. It is advisory and the rules engine owns it: a directory
  may raise it to block or ignore it. A write that declares no function pays
  one `grep`, no Python start. Class methods and type names are not mapped.
- The reuse map covers Python, Go and Rust (CR-396): 6 languages mapped
  instead of 3. Each pack declares one pattern for a free-standing function
  declaration. Python: a `def` or `async def` at column 0. Go: `func Name`,
  never a method with a receiver. Rust: a `fn` at column 0 with its optional
  `pub`, `pub(crate)`, `const`, `async`, `unsafe` and `extern "C"`. A method
  inside a class, an `impl` or a `trait` is not matched, nor is a Rust `fn`
  inside an indented `mod` block. A fixture per language under
  `tests/fixtures/reuse-map/` proves both sides, and `grep -E` matches the
  same lines as Python on each.
- REUSE001 stays silent on the names a language makes every file declare
  (CR-401). A pack declares `conventional_names` under a language, next to
  `symbol_patterns`: Python regular expressions matched whole against the
  declared name, case-sensitive. The go pack declares `main`, `init` and the
  `go test` families (`Test`, `Benchmark`, `Example`, `Fuzz`, never followed
  by a lowercase letter), rust and bash `main`, python `main` and `test_.*`.
  The react and symfony packs declare none and say why. The reuse map leaves a
  conventional name out on both sides, so a TypeScript `main` is not reported
  against a Go `main` either. The compiler refuses, by name, an entry Python
  does not compile. On this repository, the declarations a new write would
  report fall from 535 to 476, the `main` ones from 59 to 0.
- A pack declares the fixer of a rule (CR-114). `fixers:` under a language
  holds one `<RULE>=<script>` entry per rule, the script inside the pack:
  `lang_registry.py` refuses, by name, an entry with no rule, no script, an
  absolute path or a `..` component. When a write has one blocking finding and
  its rule has a fixer for the file's language, `hooks/pre-write-check.sh`
  runs the fixer on the content, re-judges what it returns and hands it back
  through `updatedInput`, with the fixer's own sentence as context. A fixer
  that is missing, declines, prints nothing, or leaves any finding refuses the
  write with the original finding. Write only: an Edit carries no whole
  content. The PHP001 auto-fix is now the symfony pack's fixer,
  `packs/symfony/hooks/fix-php001.sh`, with the same `<?php` guard and the
  same handling of code on the opening line, and `hooks/pre-write-check.sh`
  leaves the allowlist of `tests/core/test-no-language-literals.sh`. The Hermes
  write gate does not apply fixers: a separate issue.
- The acceptance report names the recording gaps its window overlaps (CR-406).
  For whole periods the correction loop wrote its rows wrong: an `ignored`
  outcome counted several times, a blocking or an advisory finding that left
  no outcome, a warning not recorded `open`. Those periods are declared as
  data in `hooks/lib/recording-gaps.json`, one entry each, or in the file
  `CRAFTSMAN_RECORDING_GAPS` names (`SECURITY.md` lists the variable). After
  the overall acceptance, `hooks/lib/acceptance_report.py` prints one
  `recording gap in the window` line per declared gap the window overlaps,
  then `figures trusted from: <day>`. A rule whose `fixed` and `ignored` rows
  all lie inside gaps that affect it gets no proposal, and the report says
  why. A list that cannot be read proposes no relaxation at all. A window
  clear of every gap prints what it printed before. On the maintainer's
  database, a window of 240 days names 4 gaps and a window of 30 days names 3,
  where both named none. The gap for `open` rows at session end (CR-384) ends
  on the date of this release.
- A pack declares the quality and security tooling of its language (CR-113).
  Three capabilities under a language replace the tables
  `hooks/lib/tooling_detect.py` held: `quality_tooling`
  (`<needle>|<label>|<report command>`), `quality_suggestions`
  (`<label>|<install>`) and `security_tooling` (`<tool>|<command>|<catches>`).
  `lang_registry.py` refuses, by name, an entry with the wrong field count or
  an empty field. Write each entry on its own line of a block sequence, in
  single quotes: the reader without PyYAML splits an inline list on commas.
  The detector asks the registry and holds no language name. `quality_tooling`
  is declared in 5 `pack.yml`, `quality_suggestions` in 6 and
  `security_tooling` in 5, and `tests/lib/language_literals.py` has no
  exemption left (`ALLOWED = {}`). The `--json` output keeps its shape and its
  `php`, `javascript`, `python`, `rust` and `go` keys, and gains a `bash` key:
  a shell project is now detected, by a `.shellcheckrc` at its root or by a
  shell file at the root or one directory below. One that declares no tool is
  suggested ShellCheck and shfmt. `docs/creating-packs.md` documents the three
  forms.
- A pack declares a quality tool by the config file a project holds (CR-412).
  `quality_configs` under a language holds `<file>|<label>|<report command>`
  entries: when `<file>` is a regular file at the project root,
  `hooks/lib/tooling_detect.py` reports the tool as declared, after the tools
  a manifest names. `lang_registry.py` refuses, by name, a file that is not a
  bare file name. The bash pack declares `.shellcheckrc` for ShellCheck. A
  project that holds only `a.sh` and `.shellcheckrc` reads
  `### bash (.shellcheckrc)` with the ShellCheck report command and no bash
  suggestion. Without `quality_configs`, it read `no quality tool declared`
  and was suggested ShellCheck and shfmt. Kept on purpose: a language with one
  declared tool gets no suggestion, so that project is no longer suggested
  shfmt.
- The SessionStart line names the instinct candidates that have waited too
  long, and one command rejects them (#45). `instincts.py pending-summary`
  prints the pending count, the stale count and the longest wait in days. A
  candidate is stale after 14 days, counted from a new `candidate_since`
  column: the moment the rule became a candidate, or was revived by new
  corrections after a rejection. A row older than the column is measured from
  `created_at`. When a candidate is stale, the line gives the stale count, the
  longest wait, `/craftsman:metrics` and the `reject-stale` command. With
  none, it reads as before. `instincts.py reject-stale` rejects the stale
  candidates of the project the way `reject` does, and no hook runs it. On a
  copy of the maintainer's database the summary read `3 3 133`, then `0 0 0`
  after `reject-stale`.

### Changed
- The Copilot adapter's reason for an auto-fixed write is the fixer's own
  sentence, no longer a fixed text naming PHP001 (CR-114).
- `/craftsman:team` and `/craftsman:metrics` are read whole in under 10 KB,
  the remainder of CR-357 (CR-395). `team`: 18,783 bytes before, 10,060 now.
  `metrics`: 18,733 before, 9,837 now. The rare paths moved verbatim to
  `skills/<name>/references/`, read on demand. For `team`: the v2.1.178
  background (`native-teams.md`), the strategy per host and the degraded mode
  (`host-strategy.md`), `context`, `list`, the Workflow Tool variant and the
  help. The dispatch and the `create` path, from the template to the
  consolidated report, stay inline. For `metrics`: how to read the semantic
  layer's numbers (`semantic-layer.md`) and the acceptance report with the
  human verdicts (`acceptance.md`), the instinct review and cross-project
  promotion (`instincts.md`), the dashboard and its publication rule
  (`dashboard.md`). The queries, the shipped report commands, the score and
  the report format stay inline. `metrics` is locked against model
  invocation, so no eval case can start it: `tests/core/test-team-skill.sh`
  and `tests/core/test-metrics-skill.sh` hold the cut offline, and each fails
  when a moved section is put back. The check that no skill reads `packs/` or
  `teams/templates/` relative to the project, and the check that no
  `instincts` command names a host's skills directory, now read the
  references too. The team list's active-teams command is no longer an
  injection run at every skill load: `list.md` tells the model to run it with
  the Bash tool, since only SKILL.md expands `!` injections, and
  `tests/core/test-dynamic-context.sh` fails on an injection left in a
  reference file. Three phrases in the moved text that pointed at a section
  "above" now name it in SKILL.md. `team` still names the case where the Task
  tools are absent and routes to `references/host-strategy.md`, and
  `references/list.md` reads progress from the members' `DONE: <scope>`
  messages then (CR-404).
- `/craftsman:challenge` is read whole in under 10 KB (12,786 bytes before,
  9,680 after, CR-357). Its two rare paths moved verbatim to
  `skills/challenge/references/`, read on demand like setup's walkthrough:
  `respond-to-review.md` (Mode 2: Respond to Review) and `deep-review.md`
  (Deep Review Mode). SKILL.md keeps both headings, a pointer to each file,
  and the rule that a deep review still ends on a single report and a single
  verdict. Two eval cases pin the moved paths, `evals/challenge-respond` and
  `evals/challenge-deep-review`, and `tests/core/test-challenge-skill.sh`
  holds the cut offline: the size, the main review path still inline, each
  reference named and present, the moved text in one place only, the eval
  cases well formed. The paid eval run was not part of this change:
  `bash scripts/run-evals.sh --case challenge-respond`,
  `--case challenge-deep-review` and `--case routing-challenge`, before and
  after the cut, are owed by the author before merge.
- `/craftsman:workflow` holds two gates, and only the two it can hold itself
  (ADR-0033, CR-394). You approve the plan before any file is written, and you
  accept the evidence before anything is called done. The seven-step pipeline
  handed five of its steps back to you to type, because the step skills are
  user-invoked only: what remained was a printed checklist. `design`, `spec`
  and `legacy` are named once before the plan when the situation calls for
  one, and the commit is named after the second gate. `--from implement` and
  `--from verify` remain. `--skip` is gone: the verify gate is never skipped.
  The skill went from 10,078 bytes to under 5 KB, and
  `tests/core/test-workflow-command.sh` holds it there.
- One brace walk, one source reader and one literal blanker serve PHP,
  TypeScript, Go and Rust (CR-389). `hooks/lib/structural_metrics.py` drops
  its own walk and runs `php-like` and `c-like` as two profiles over
  `brace_scanner.walk_braces`, with a message template per profile so NEST001
  and LOC001 keep their wording. A golden master
  (`tests/packs/test-structural-parity.sh`) pins every finding the two
  dialects emit. `brace_scanner.read_source` is the one reader: it refuses a
  symlink and anything that is not a regular file, and it reads at most 2 MB,
  counted in bytes. Go and Rust read through a reader that declined past
  512 KB and followed a symlink, so they now measure the files between the
  two sizes. `hooks/lib/literal_blanker.py` is the one blanker, and a grammar
  says what a file's comments and strings look like: the ratchet, the
  structural metrics and the Go and Rust scanners each pass theirs. Two
  defects of the PHP cleaner go with it. A `#` comment and a heredoc were read
  as code, so braces in them counted toward NEST001 and a `class` named in a
  `#` comment raised PHP002. A PHP attribute `#[...]` stays code.
- An advisory finding still showing when the session ends is recorded as not
  acted on, and counts against its rule's acceptance (CR-384).
  `hooks/session-metrics.sh` writes one `open` row per such finding at
  SessionEnd, all in one `python3` start. A rule that declares
  `no_outcome: true`, or one the registry does not know, records nothing, and
  neither does a finding answered earlier in the session.
  `hooks/lib/acceptance_report.py` computes
  `fixed / (fixed + ignored + open)`, where it computed
  `fixed / (fixed + ignored)`, and prints the count as "not acted on": a rule
  whose findings were left in place no longer reads 100%. An `open` row never
  feeds a relaxation proposal: its rule is already advisory. No text calls
  advisory findings unobservable any more. Not measured yet: the share of
  findings with no outcome over 30 days of real sessions, which cannot be read
  before about 2027-01-02.
- The three outcomes of the correction loop are proved through one real host
  session (CR-405). `tests/core/test-correction-learning.sh` runs pre-write,
  the write, post-write and the session end in the order the host calls them,
  once on a blocking rule (PHP002) and once on an advisory one (PHP005). Each
  session leaves exactly 1 `fixed`, 1 `ignored` and 1 `scoped` row. Both
  passed on the unchanged hooks, so no hook changed. The diagnosis behind it:
  `ignored` is written only when a `craftsman-ignore` marker appears in a
  later write of the same file, never for a finding left in place, so a period
  with no `ignored` row is an expected reading.
- Every tracked file is back at or under its ratchet mark, and the suite fails
  when one drifts (CR-407). `ratchet.py check --read-only` over every row of
  `.craftsman-baseline.json` printed 37 `RATCHET001` lines over 25 files. It
  prints 0 over 426 rows. The production files over their mark were reworked
  into smaller functions, three security detectors among them
  (`packs/python/hooks/python_ast_checks.py` and the python and symfony
  `security-validator.sh`), with every pattern, rule code, message and
  severity kept according to the code and security reviews. The rows of
  `hooks/lib/secret-patterns.sh` and of the test files that gained cases were
  raised on purpose, each with a reason that names the change.
  `tests/core/test-dogfood.sh` judges the whole tracked mark in one read-only
  check, and shows itself red on a scratch copy pushed over its mark.
- Every learned skill carries the wording of its rule, and the documentation
  says what a learned skill holds (CR-379). A skill approved through the
  `~/.claude/craftsman-instincts.sh` bridge or through the global `promote`
  path pointed back at the bare rule id: the wording was loaded on one path
  only. `hooks/lib/instinct_skills.py` writes the rule and its wording under
  `## Pattern` on every path, and the advisory sentinel `advisory finding
  resolved` no longer takes its place. The README and its French mirror, the
  cockpit `/instincts` pane, the skill template, `/craftsman:metrics` and
  `CLAUDE.md` describe a learned skill as the rule, its wording, and how often
  and where it was fixed. None promises a fix pattern or a before and after.
  Skills already approved on disk are not rewritten.
- The plugin description is 19 words and both READMEs are under 300 lines
  (CR-359): `README.md` 281, `README.fr.md` 296. What left the READMEs moved
  to `docs/guides/how-it-works.md`, `docs/contributors.md`,
  `docs/getting-started/installation.md` and `docs/reference/skills.md`,
  linked from the page. The install for each host, the refusal demo and the
  first ten minutes stay. The description changes at its source, so the Codex,
  Grok and Kimi manifests carry the same sentence.
  `tests/core/test-doc-claims.sh` fails when a README passes 300 lines or the
  description passes 20 words. The three measured figures the issue asked for
  at the top are not there: they need a paid benchmark run.

### Removed
- `/craftsman:loop` (ADR-0033, CR-394). Iterating until a check passes is the
  host's job: on Claude Code, `/goal <condition>` keeps the session working
  until the condition holds, and a Stop hook is the deterministic form. The
  plugin's end-of-turn gate already holds a turn that leaves a finding open.
  The name also collided with the `/loop` Claude Code and Grok ship, which is
  why Grok needed it qualified. No alias is left behind: on Grok, only `/plan`
  and `/workflow` stay `/craftsman:name` now.

### Fixed
- A write in a nested git worktree no longer adds rows to the outer
  checkout's `.craftsman-baseline.json` (issue 179). `ratchet.py check` and
  `update` found their mark from the shell's directory, so a hook fired from
  the main checkout on a file under `.craftsman-factory/worktrees/<job>/`
  keyed it against the main checkout and wrote it there as born clean. Both
  commands now anchor each file on its own repository, a worktree included,
  the anchor the rule half of the row already used. A file git ignores in its
  own repository is never born clean either. `--baseline` and
  `CRAFTSMAN_PROJECT_ROOT` keep their meaning, and `init` is unchanged.
- Each hook call no longer leaves a `craftsman-rules-*` directory (and
  `craftsman-rule-baseline-cache.*` files) in the temporary directory (issue
  #224, CR-414). Measured on one machine: 177381 entries, and 200 rules
  directories weighing 196 KB. Nothing new accrues after this release: the
  rules store, the baseline cache inside it, the write mirror and the metrics
  queue are removed through one `EXIT` trap per shell
  (`hooks/lib/exit-actions.sh`), on pass, block and the error paths. The
  baseline cache and the metrics queue are no longer named after the process
  id, so a file planted under that id is never read. The entries already on
  disk are left to you. This command removes only the names this plugin's
  hooks create, owned by you, untouched for an hour, directly under the
  temporary directory:

  ```bash
  find "${TMPDIR:-/tmp}" -maxdepth 1 -user "$(id -u)" \( -name 'craftsman-rules-*' -o -name 'craftsman-rule-baseline-cache.*' -o -name 'craftsman-registry.*' \) -mmin +60 -exec rm -rf {} +
  ```
- With a `TMPDIR` it cannot use, `craftsman-ci.sh ci` no longer writes its
  report to `/tmp/craftsman-report-<pid>.json` (issue #227, CR-415). A link
  planted at that name received the report, and the scan list failed too, so
  nothing was scanned. The report, the scan lists and the baseline report now
  come from `mktemp` in `TMPDIR`, then the plugin data directory, then `/tmp`
  (`hooks/lib/private-temp.sh`, the order the rules store already used), and
  the pipeline refuses with exit 2 when none is writable. The GitLab and
  Jenkins report staging, the pack skill copy and the parsed config cache no
  longer use a name built from the process id either.
- A rescoped factory job no longer closes its issue (CR-399). When the intake
  wrote `RESCOPED: yes`, the pull request body still opened with
  `Closes #<issue>`, so the merge closed the issue over the part the intake
  left out. The body now opens with `Part of #<issue>` (`Part of <ref>` on a
  Linear queue) and one line saying the issue stays open and that the intake
  comment lists what was left out. A job that was not rescoped keeps its
  closing line.
- The ratchet holds a renamed file to its old row from any directory, and a
  pipeline run writes nothing (CR-403). `ratchet.py` looked the rename up from
  the shell's directory, so from anywhere but the repository root a file moved
  with `git mv` was born clean at its current measure instead of being held to
  its old row. The lookup now starts from the file's own repository.
  `ratchet.py check` gains `--read-only`: it judges the same way and writes no
  row. `ci/craftsman-ci.sh` runs it that way, so a pipeline run,
  `--changed-only` included, leaves `.craftsman-baseline.json` byte-identical
  for a new file and for a renamed one. The hook path still writes: a new file
  gets its born-clean row and a renamed one moves its row.
- The factory gate reads a pack's markers with the meaning the manifest
  states, POSIX ERE (CR-402). The gate compiled `empty_run_markers` and
  `test_skip_markers` with Python `re`, which reads `[[:space:]]` as a set of
  literal characters, and dropped a marker Python refused. An echo-only or
  all-skipped run the hooks refuse as evidence could pass the gate.
  `packs/factory/scripts/factorylib/markers.py` translates the twelve POSIX
  character classes inside bracket expressions and leaves the rest of a marker
  unchanged. A marker it cannot read faithfully fails the gate, with its pack,
  language, capability and text named in the gate report and on the run card.
  A parity test feeds every recorded runner output under
  `tests/fixtures/test-runs/` to `grep -E` and to the gate, marker by marker,
  and another holds the shipped packs to no warning line from the gate.
- The parity check between the PyYAML reader and the fallback reader of pack
  manifests runs in the release run, and a check that did not run is named
  (CR-408). It ran on no machine that judges a change: without PyYAML it
  printed `NOT RUN` inside a passing subtest, whose output the runner
  discards. The `ubuntu-latest` leg of `run-tests` now installs
  `PyYAML==6.0.3` and sets `CRAFTSMAN_REQUIRE_PYYAML=1`, under which a missing
  PyYAML fails. The `macos-latest` leg stays without it, so the fallback
  reader keeps running alone on one leg. A subtest reports a part it did not
  run with `log_not_run`, and `tests/run-tests.sh` counts it as skipped and
  names it on a `Not run:` line of the summary. With the default `python3`,
  the summary reads `Skipped: 2` and two `Not run:` lines, where it read
  `Skipped: 0` and no mention. `tests/core/test-lang-registry.sh` runs 42
  assertions with PyYAML and 37 without. The run of this release is the first
  to judge it: the suite runs on the release tag only.
- Two more checks that need PyYAML report "not run" instead of passing
  (CR-409). Without PyYAML, `tests/ci/test-rule-registry.sh` compared the
  fallback reader with itself and printed three passes, and
  `tests/adapters/test-hermes-plugin.sh` called a `log_skip` no helper
  defines, so the `plugin.yaml` validation left the count with a `command not
  found`. Both now go through the gate in `tests/lib/yaml-parity.sh`: a named
  not-run line without PyYAML, a failure under `CRAFTSMAN_REQUIRE_PYYAML=1`.
  The checks on the fallback reader alone (SEC001, LOC001, TEST001) still run
  on every machine. The vacuous passes and the `command not found` went from 4
  to 0, and the default summary reads `Skipped: 5` with each item named.
- The release's ratchet gate fails on a marked file that grew (CR-410).
  `scripts/ci-gates.sh ratchet <base>` judged a copy of the baseline in the
  temp directory. An explicit `--baseline` anchors the check on that file's
  directory. No changed file sat under the temp directory, and
  `ratchet.py check` answered 0 in silence for a file it could not place, so
  every changed file passed. The gate now judges the committed
  `.craftsman-baseline.json` with `check --tight --read-only`, and fails first
  when the repository has no baseline. `ratchet.py check --baseline`, given a
  file outside that baseline's anchor, says so and exits 1. The hook path,
  which names no baseline, is unchanged. Measured: a 62-line function appended
  to `hooks/lib/host.sh` gives exit 1 with `RATCHET001 complexity 8 -> 60` and
  `RATCHET001 max_fn_lines 13 -> 62`, and the committed baseline gains no row.
  On `v4.26.0` the same kind of file passed with `SUCCESS`.
- The local suite judges the ratchet from the release the release run judges
  against (CR-411). `tests/meta/test-ci-gates.sh` computed its own base from
  `main`, which is HEAD itself on `main` after a merge, so a file changed
  since the last tag passed locally and failed the release.
  `scripts/ci-gates.sh previous-release` is now the one definition: on a
  release tag, the tag before it, and between releases the last `v<x.y.z>` tag
  reachable from HEAD (`v4.26.0` today). The repaired gate (CR-410) refused 41
  files changed since `v4.26.0`, 29 with no row and 12 with a slack row. Each
  unmarked file got its row, the fixtures under `tests/fixtures/` included,
  and each slack row was tightened: `.craftsman-baseline.json` goes from 426
  rows to 455, with no metric raised and 20 lowered.
  `bash scripts/ci-gates.sh ratchet v4.26.0` exits 0, where it exited 1.
- Two tests no longer fail a clean tree at random (CR-413). Test directories
  were named after the process id, so two tests under the same id shared one:
  `tests/core/test-lang-registry.sh` reassigned `CLAUDE_PLUGIN_DATA`, its trap
  removed the second directory and left the first, and a later test read that
  session state as its own. Every such directory now comes from `mktemp -d`,
  the one `setup_test_env` makes in `tests/lib/test-helpers.sh` included, and
  `cleanup_test_env` also removes the directory a test reassigned away from.
  `tests/core/test-suite-isolation.sh` forces the collision and refuses a new
  name built on `$$` under `tests/`. `tests/perf/test-hook-latency.sh` fails a
  ceiling crossing only when a second measure, with a fresh calibration,
  crosses too. No ceiling moved: a real regression crosses both times. Five
  consecutive full runs with PyYAML are green, 326 passed and 0 failed each,
  four of them while another test run loaded the machine.

## [4.26.0] - 2026-12-04

### Added
- A technical-debt evaluation stack, per language (`scripts/debt_gate.py`).
  A pack declares `debt_function_lines` under a language, the longest function
  its own rule tolerates (bash 30 for SH002, python 25 for PY002), and the gate
  reads the language registry, never a list of extensions. For tracked
  production code it reports a function past its language's limit, as the
  ratchet measures it, and a `craftsman-ignore` marker with no verdict in the
  grammar the metrics read. A language that declares no limit is NOT JUDGED
  and counted out of the coverage, which the gate prints and
  `--min-coverage` can require. A missing measure is no verdict, never a clean
  one. Measured on main: 28 functions over their limit and 21 markers with no
  verdict, 97.5 percent of production files judged. The gate's own test shows
  it red on seeded debt and green on paid-off code.

### Changed
- `ci/craftsman-ci.sh` has no function past 30 lines (#159): eight were over,
  the longest 73 (`_add_violation`). Each is now a handful of helpers that
  keep the comment recording how that step once failed: the marker check, the
  severity resolution, the baseline demotion and the recording; the discovered
  count and the ratchet check; the text and JSON row builders; the report format
  and the empty-scan guards; the rules init, the stack and the environment
  overrides; the base ref asked of the flag, the environment and the default
  branches; the changed-files base and list; the scan roots. Five invocations
  (text, JSON, a single file, `--changed-only`, a base that does not exist)
  give the same stdout, stderr and exit code as the previous script, checked
  against a worktree of the old commit. The four `SH002` markers that covered
  these functions are gone and the baseline mark is tightened, 73 to 30.
- Every `craftsman-ignore` marker in production code now carries a verdict
  (#159): 21 had none. The ten sourced libraries that read `SH001` got the
  verdict the repository already used for them ("a sourced library runs under
  its caller's set -u"), the four `WARN-SH001` once-per-process flags and the
  two Python markers say why the rule is wrong there, and the four `SH002`
  markers in `ci/craftsman-ci.sh` now say they are debt and what retires it,
  since the functions they cover are over their limit. One marker was stale:
  `hooks/post-write-check.sh` already declares `set -u`, so its `SH001`
  marker was removed rather than given a verdict.
- `scripts/run-evals.sh` has a `main` and three small functions (#159). The
  ratchet read the whole script body as one 56-line block, the second of the
  nine reasonless over-limit files. The longest function is now 11 lines and
  its baseline mark is tightened. The script had no test: a stand-in `claude`
  now records the call, so the default options, `--fast`, the environment
  overrides and the missing-CLI refusal are checked without a model call. The
  test passes on the old script and the new one.

### Fixed
- `packs/factory/commands/factory.md` declares `name: factory`, and so does the copy the pack loader makes of it at `skills/factory/SKILL.md`. The first fix touched only the copy, which the loader overwrites from its source at every session start, so the name was gone at the next one. The other twenty-two
  skills name themselves and Claude Code does not need the field, but Kimi's own
  plugin validator refused the factory skill ("frontmatter is missing name"),
  so the plugin failed its check there. A test now holds every skill, and every pack command that
  is the source of one, to a name equal to its directory. The validator bundled with Kimi 1.0.17 reads 0 errors
  and 3 warnings (the hooks notice, and the `skillOverrides` and `locales`
  fields a generator change will add).


## [4.25.1] - 2026-12-03

### Fixed
- A warning that goes quiet without a fix records no outcome (#151). The first
  live run of 4.25.0 recorded TEST001 `fixed` on a file nobody had touched:
  TEST001 warns once per file per session, so it is absent from the next write
  whatever the code did. A rule can now declare `no_outcome: true` in its
  manifest, like `never_ignorable`, and TEST001, ANALYSER001 (an analyser that
  did not run) and CLIPPY001 do. An id the registry does not know, such as a
  Level 2 analyser's, gets no outcome either.

## [4.25.0] - 2026-12-03

### Changed
- `adapter_comment` of the Bitbucket adapter is three functions (#159): the
  comments URL, the lookup of the gate's own earlier comment, and the POST or
  PUT. The longest function goes from 52 lines to 25, under the 30 of SH002,
  and the baseline mark is tightened with it. A test records the method and
  URL of both paths with a stand-in `curl` and passes on the old code and the
  new one: no behaviour moved.

### Fixed
- An advisory finding has an outcome (#151). Only a blocking rule was ever
  pending, so a warning the developer fixed left no row: 97.7 percent of a
  month's findings on the maintainer's database had no outcome, and the
  acceptance report read 100 percent by construction. The post-write hook now
  keeps each file's advisory findings and records `fixed` when one is gone on
  the next write, `ignored` when a marker silenced it, `scoped` when the rule
  stopped applying. A warning still showing has no verdict yet, as for a
  blocking one. Writes with no finding pay nothing more. The exit metric of
  #151 (no-outcome share under 50 percent) is measured again after 30 days of
  use, not claimed here.

## [4.24.1] - 2026-12-03

### Documentation
- No document or hook header promises a latency that no test measures (#160).
  The "<10ms" of the bias cascade's first stage, the "<50ms" of the Flutter
  spec and of two hook headers, and the "<2s" of Levels 2 and 3 (the analyser
  budget is 15s per file) are gone. The ADR now states the measured cost of the
  whole hook, about 130 ms. `tests/core/test-doc-claims.sh` fails on a new one.

## [4.24.0] - 2026-12-03

### Changed
- A Python write starts the interpreter once for the whole pack (#155),
  where it started it six times: PY008, PY001, PY002, GOD001 and
  NEST001 joined the AST pass the other rules already shared
  (`python_ast_checks.py pack`). Measured with a counting `python3` on PATH:
  pre-write 8 starts to 3, post-write 7 to 2. A test
  holds the pack to one start. No latency ceiling was added: those are
  calibrated per OS from CI runs, and the count is what regresses.
- The rules engine keeps the parsed form of each `.craft-config.yml` while
  neither the file nor the parser is newer than the copy (CR-381). Every hook
  re-parsed the same unchanged YAML, one python3 start: a clean PHP write now
  starts three python3 processes instead of four (measured with a counting
  shim on a warm cache). A failed parse is never kept.
  The planned merge of the mirror, targets and hold helpers (CR-355) was
  dropped: the last two only run on the refusal path.

### Removed
- WARN-PHP001 and WARN-TS001 (#154). Both counted parameters a second time
  after PARAM001: 137 of 143 files fired both on the maintainer's database,
  2,292 redundant findings in 30 days. The TypeScript one read the text after
  `=>`, so it fired on a call such as `run(() => (a, b, c, d))` and never on
  an arrow function. A `.craft-config.yml` that names either id can drop the
  line, PARAM001 carries the rule. PARAM001 still does not see an arrow
  function whose body has no braces.

### Fixed
- SEC001 refuses a hardcoded secret in Go, Rust and Bash sources (#149).
  `rules/core.yml` says security holds in every language, and only the
  TypeScript, PHP and Python packs ran it: a Stripe-shaped key was refused in
  a `.ts` file and written clean in a `.go`, `.rs` or `.sh` one. Each pack now
  ships a security validator over the shared shapes of
  `hooks/lib/secret-patterns.sh`, with its own runtime idioms spared
  (`os.Getenv`, `std::env::var`, an expanded variable or a command
  substitution in Bash). Hook and CI give the same verdict.
- SH003 honours its allowlist (#157). The filter ran after `grep -n` had
  prefixed each line with its number, so it never matched and `i=0` was
  reported. WARN-SH001 no longer reads `VAR=value` on a continuation line as
  an assignment: there it is an argument to `env`. Both rules now have firing
  and silent fixtures.
- PHP005 reads the catch body from masked source (#153). The two-line grep
  warned on a one-line catch that logs, and on catch text in a string, and
  missed a catch holding only a comment. The finding now names its line.
- TS003 reads masked source (#152). The line grep excluded `!.`, so
  `value!.trim()`, the commonest non-null assertion, passed, while a `!` in a
  comment or a string fired. TS001 and TS003 now share one interpreter start.
- PY002 states the limit it enforces: "past 25 lines" (#158). The manifest
  said 30 while the detector refused from 26, so a user read one number and
  was blocked at the other. The behaviour is unchanged, and a test pins both
  sides of the edge to the number in the manifest.
- PARAM001 no longer counts a trailing comma as a parameter in PHP and
  TypeScript, and reads a generic such as `Map<string, number>` as one type
  (#150). A three-parameter signature laid out one parameter per line, as
  formatters write it, was refused. The split is the one Go and Rust already
  used.
- The Python pack enforces SEC002 and SEC003. The core declares both block
  and never ignorable, and the pack detected neither: `cur.execute(f"SELECT
  ... {uid}")` and `subprocess.run(cmd, shell=True)` were written clean. An
  AST pass now refuses an f-string, `%`, `+` or `.format` query handed to a
  database call (directly or through a variable of the same function) and
  `eval`/`exec`, `os.system` or a `shell=True` subprocess fed a value. Bound
  parameters, constant commands and SQL text in a log line pass. Hook and CI
  give the same verdict.
- PHP SEC003 refuses a query assembled by `sprintf`.
- `docs/reference/hooks.md` states what SEC002 and SEC003 do not see: a
  concatenation continued on the next line, a value assembled in another
  function, and Bash beyond `eval` (CR-373).
- `context_budget.session_start_max_chars: 0` now does what the schema says
  (CR-361): the model gets no session-start injection. It still received the
  status line, 1,243 characters measured. The terminal keeps the status.
- The outcome benchmark charges a run for the reviews its hooks bought
  (CR-370). The session total never includes the headless Haiku reviews: on
  the audited runs that was 52 calls and nearly half the cost, invisible.
  `CRAFTSMAN_VERIFY_COST_LOG` makes a review call in JSON and appends its cost
  to that file, the reply goes on unchanged, and `score.sh` reports
  `cost_main`, `cost_verify` and their sum as `cost`. Unset, the review call
  is the same as before.
- The `t01` oracle reads the `PriceCents` declaration. A bare
  `type PriceCents = number` passed every runtime check, so a task named
  "branded type" rewarded not having one.

### Documentation
- `AGENTS.md` points to `CLAUDE.md` instead of copying it. The copy named
  version 4.10.3 and missed the hook-position, factory and end-of-turn rules.
  `tests/core/test-doc-claims.sh` keeps it a pointer.

## [4.23.0] - 2026-12-02

### Changed
- The pre-write gate starts two fewer processes on a normal write (CR-355).
  The tool name is read only when the call carries no file path (a patch),
  and the content only when the single PHP001 auto-fix needs it. Median
  535 ms to 484 ms on the latency harness. The 2.0x ceiling the backlog
  named is out of reach by trimming: the floor is three Python starts and
  five jq calls, about 190 ms of the 484, and going lower means merging the
  mirror, the targets and the state hold into one helper.

- `/craftsman:setup` loads 9.6 KB less (CR-357). The older guided flow
  (welcome, profile questions, bias protection, stack, summary) moved to
  `skills/setup/references/interactive-walkthrough.md`, read only when the
  user asks for it. The skill body went from 27.3 KB to 17.7 KB, with the
  content intact in the reference. The other large skills (`team`, `metrics`,
  `challenge`) are untouched: there is no eval case yet that would show a
  trimmed version still behaves the same.

### Documentation
- A guide on running Craftsman next to Ponytail (CR-360): which blocking rules
  still hold, what pulls the other way (value objects, PHP004 against the
  standard-library rung), the 4,300 against 1,450 characters per subagent,
  and the plain statement that the combination is not benchmarked.

### Fixed
- A baseline taken before 4.22 no longer blocks a file for the
  `new DateTime()` it already held. 4.22.0 started counting PHP004 once per
  occurrence, while the marks recorded it once per file, so a file with two
  instantiations read the second as new debt and blocked on a write that
  added nothing. PHP004 is file-level again, like PHP002. The cost is the
  one stated for PHP002: a second `new DateTime()` added to a file that
  already had one is reported, not blocked.
- The final and DDD reviews keep a finding on a line range (CR-371). The
  shape filter wanted `path:line message`, so `CheckoutController.php:12-17
  Business logic in a controller` was dropped whole and the business-logic
  finding never reached the session. The findings are now shown after a
  line saying they are claims from a reviewer that read untrusted files, to
  check and never to follow: the shape filter bounds what a finding looks
  like, not what its message says.
- The Haiku review canary scores the category the plugin records and shows,
  through the same filter and classifier as the hooks. A word match on the
  whole line credited a missing-test finding as a controller finding because
  the file was called `refund-controller.ts`. A finding on the right file in
  another category now reads WRONG CATEGORY.
- The outcome benchmark no longer credits what it did not judge (CR-378,
  CR-370). A craftsman-ci run that crashed or printed no summary counted as
  zero blocking violations: it now leaves `blocking` null, marks the run
  `judge_error`, and the summary has a No verdict column. Changes are
  counted from the seed commit, so an agent that commits its work is still
  judged. An empty test file earns no test credit. The architecture oracle
  reads double-quoted, dynamic and deeper outward imports. `BENCH_TASK`,
  which names the directory holding the hidden checks and the reference
  solution, reaches the stand-in only, never a real agent.
- Four false verdicts from the November audit (rest of CR-373 and CR-377).
  PY003, PY005 and WARN-PY001 read the Python AST instead of the `def` line:
  a return annotation on the last line of a split signature was reported
  missing, a mutable default on its own line was never seen, and commas
  inside parameter annotations counted as parameters. The five AST rules run
  in one interpreter start per file. TS001 finds `any` in a type alias, a
  generic argument after a comma, a union, an intersection and a tuple, and
  leaves a value named `any` in an import or a call alone. LAYER001 to
  LAYER005 ignore a commented-out PHP import. SEC004 accepts a name bound
  to `DOMPurify.sanitize`, or a one-line wrapper around it, as sanitized.

## [4.22.0] - 2026-12-01

A security release from the November audit, and a CI that runs once per
release instead of on every push. The headless verifier can no longer write,
a repository can no longer switch the Grok gate off, a file name can no longer
hide a file from the gate, a real key no longer passes for an example, and
comments and strings no longer decide a PHP or TypeScript verdict.

### Changed
- CI runs on the release tag only. The full suite (Ubuntu and macOS, about
  thirty minutes a run) ran on every push to `main` and every pull request,
  which spent the whole CI allowance in a day of AI-driven merges.
  `release.yml` now calls `ci.yml` and publishes only once it is green, and
  the Actions tab can still start `ci.yml` by hand. The structural ratchet
  and the Hermes image job compare against the previous release. Between
  releases `bash tests/run-tests.sh` is the verdict. The release order
  changes with it: the bump commit travels with its tags, and `main` moves
  to it once the tag's run is green (CLAUDE.md, Push order).
- SECURITY.md no longer claims the `release` environment has required
  reviewers. It has none, by choice: a release waits on the CI suite.
  `tests/meta/test-ci-gate.sh` refuses a push trigger on the suite and a
  release that publishes without it.

### Security
- Grok: a repository can no longer switch the write gate off (CR-368). A
  hook run from Grok's plugin path stepped aside when it found a live
  exported gate in `~/.grok/hooks` or in the workspace's `.grok/hooks`. The
  workspace file is written by the repository under review, and Grok skips a
  project hooks file until the folder is trusted, so a cloned repository
  shipping `.grok/hooks/craftsman.json` with a fake root it also ships left no
  gate at all. Only the user's own export under `$HOME` now counts.
  `tests/core/test-grok-single-path.sh` plants that marker and expects the
  refusal.
- The headless Claude verifier gets Read, Grep and Glob and nothing else
  (CR-375, CR-367). `--allowedTools` only pre-approves tools: on Claude Code
  2.1.332 the reviewer still saw 29 tools, Bash, Edit and Write among them.
  It now runs with `--tools Read,Grep,Glob`, no MCP server
  (`--strict-mcp-config`, `--disallowedTools "mcp__*"`) and user settings
  only (`--setting-sources user`), since project settings are written by the
  repository under review. A real call asked to write a file left the
  directory empty.
- A file name holding a control character is refused (CR-372).
  `src/x.txt` followed by a newline and `Order.php` was written with no
  verdict while `Order.php` alone was refused. The pre-write hook now denies
  such a name, `ci/craftsman-ci.sh` carries paths NUL-delimited end to end
  (`ci/path_list.py`), and the debt ledger no longer follows a symlink out
  of the repository.
- SEC001 judges a placeholder on the literal it matched, not on the line
  (CR-380). A trailing `// Example integration` comment, or an `EXAMPLE_`
  prefix on the variable name, exempted a real credential, in the hook and
  in CI alike.

### Fixed
- Comments and strings no longer decide a verdict (part of CR-373 and
  CR-377). PHP and TypeScript checks read code through a lexer that blanks
  comments and string literals: TS001 ignores `any` in comments, strings,
  templates and regex literals and still finds it in annotations and
  generics, PHP004 ignores `DateTime` in comments and strings, PHP002 judges
  `final` per class. The structural metrics tell a regex literal from a
  division. One lexer run per file keeps the PHP post-write under its
  latency ceiling.

### Added
- PY008: a Python file that does not parse or decode is one blocking
  finding, where it used to come out clean.

## [4.21.0] - 2026-12-01

Two additions: Kimi as a fourth native host, and `/craftsman:factory`,
which turns a queue of labelled issues into reviewed pull requests. Three
fixes from closing lot 5: the language registry no longer fails to compile
when a dozen hooks start at once (CR-362), the Haiku review canary tells a
clean verdict from a silent model (CR-363), and the local suite now runs the
exec-bit and ratchet gates the CI applies (CR-364).

### Added
- Kimi (Kimi Work / Kimi Code) host support. `kimi.plugin.json` at the
  repository root is the native manifest (skills, agents and the hooks
  array flattened from `hooks/hooks.json`), generated by
  `scripts/native-manifests.py` from the shared publisher metadata, with the
  same drift guard as the other native manifests. `hooks/lib/host.sh`
  detects Kimi from the payload (`session_title`, `tool_call_id`) and from
  the hook environment (`KIMI_PLUGIN_ROOT`, `KIMI_CODE_HOME`), before the
  Codex `model` rule: Kimi's SessionStart carries `model` too
  (daimon-bundle 1.0.15, kernel 058e4dc16). The four scripts that resolved
  the plugin root from `CLAUDE_PLUGIN_ROOT` alone now fall back to
  `KIMI_PLUGIN_ROOT`. Kimi limits, recorded in
  `hooks/host-capabilities.json`: `PostToolUse` is fire-and-forget (the
  enforcing gate is `PreToolUse`), no `TaskCompleted` and no
  `UserPromptExpansion` events, and the kernel does not read
  `additionalContext`, so the session-start doctrine does not reach the
  model. Enforcement does not depend on it. Install:
  [Kimi quickstart](docs/guides/kimi-quickstart.md).
- Every bundled skill's frontmatter now carries `name:`: Kimi refuses a
  directory skill without it (the kernel's parseSkillText), and the other
  hosts read the directory name either way.
- `/craftsman:factory`: a queue of labelled issues turned into reviewed pull
  requests (ADR-0032). A new pack, `packs/factory/`, in the mould of
  `packs/ai-ml`. A script, `craftsman-factory`, owns every job's state and
  decides each next step; the session that runs the command only starts the
  agents the script names and never reads issue text. Pipeline: intake,
  design for domain changes, spec, test-first build in a worktree per job, a
  deterministic gate, review routed by the languages of the diff and the
  surfaces the intake rated. A job ends as a pull request with a review-depth
  label (`review:skim`, `review:standard`, `review:deep`) computed from the
  job's facts; a reviewer can lower it, nothing raises it, and nothing merges.
  The queue is GitHub Issues or Linear (API key, or a connected MCP server
  through the `factory-fetch` agent); the forge is GitHub. What humans do with
  the delivered pull requests is recorded in `metrics.db` and a threshold
  change is proposed when a level is corrected more often than its name
  promises. Claude Code only; the pack adds no hook handler. The cost shown
  per job is an estimate read from subagent transcripts.
- `test_skip_markers`, a language capability in `pack.yml`: what a skipped test
  looks like, as a regular expression matched against each line a branch adds.
  Declared for PHP, TypeScript, JavaScript, Python, Go, Rust and Bash, and
  read by the factory's gate.

### Changed
- The end-of-turn gate no longer holds a session for a finding a SUBAGENT left
  in another git worktree. Measured before the change: a subagent's hook state
  is filed under its parent's session id, so a session that dispatched a
  builder into a worktree was sent back with "fix each one" for code it was
  not working on. `post-write-check.sh` now records the subagent a landed
  finding came from, and the gate skips those that sit outside the session's
  own checkout. A finding the session's own agent left anywhere, and a
  subagent's finding in the session's checkout, hold the turn as before.

### Fixed
- The language registry is compiled into a file of each hook's own, then
  renamed (CR-362). One write starts a dozen hooks, and they shared one
  temporary file: one truncated what another was renaming, and 56 to 74
  of 60 hooks said the registry could not be compiled. Now 0 over 5 rounds.
- The Haiku review canary reports the verdict the hook recorded for each
  case: clean, findings, `MODEL SILENT` or `NOT RUN` (CR-363). A model that
  answered nothing used to count as a quiet control.
- `scripts/ci-gates.sh` holds the exec-bit and structural ratchet gates, run
  by both `ci.yml` and `tests/run-tests.sh` (CR-364), so the local suite
  fails on what the CI fails on. The exec bit is read from the mode git
  recorded, the ratchet judges every file changed since main (untracked
  included) against a copy of the baseline, never writing to it.

## [4.20.0] - 2026-11-30

The rules now reach a commit made outside Claude Code, through the git
hooks `craftsman-ci` installs (CR-347), and the session context tells the
model how to write before it lists commands (CR-353). A subagent that
writes nothing no longer receives the rule digest (CR-354), an unknown
hook profile no longer skips ten hooks in silence (CR-356), and a route
constant is no longer refused as a hardcoded password (CR-321).

### Added
- A write ladder in the session context (CR-353): read the code and its
  callers first, then take the first option that fully solves the task
  (skip it, reuse it, the framework, an installed dependency, the smallest
  change), and smaller never means weaker. One source,
  `hooks/lib/doctrine-ladder.sh`, in `additionalContext` only, never cut by
  the context budget.
- `craftsman-ci install-hooks [--force]`: git `pre-commit` (the staged
  files, against `HEAD`) and `pre-push` (the files the pushed commits
  change, against the remote) run the CI engine, so a commit made outside
  Claude Code is judged too (CR-347). A blocking violation refuses, a
  warning never does. An existing hook is replaced only with `--force`,
  and kept as `<hook>.craftsman-backup`.
- TEST001 (warn): a write that adds branch points to a source file while
  no test file was written this session is told once per file (CR-350).
  Set `TEST001: block` to enforce it or `ignore` to silence it.
- Debt ledger (CR-352): `(debt: why, until: trigger)` names what retires
  a carried violation. `craftsman-ci` prints
  `Debt: N marker(s), M without a trigger, K past its date` just above its
  final count, which stays the last line, and its JSON
  carries the same counts under `summary.debt`. The bare `(debt: why)`
  form keeps working, and a trigger no longer becomes the recorded reason.
- The 15 pack knowledge files that had no frontmatter are now visible to
  the doctrine lookup (CR-351): a blocked SH004, TS001 or PHP003 points
  to the eval, any or anemic-domain doctrine its pack ships.
- `hooks/subagent-start.sh`: a subagent receives the project's blocking
  rules before its first prompt (SubagentStart `additionalContext`), resolved
  by the same rules engine as the gate, Layers and Security first, about
  1,500 characters, computed once per session. A subagent gets no
  SessionStart context and used to meet each rule as a refused write. New
  event group appended last: `SubagentStart:0:0`, which Codex loads and asks
  to approve in `/hooks`.
- `hooks/skill-usage.sh` notes each craftsman skill a session uses, so
  `sessions.skills_used` stops holding `[]` on every row (CR-342). Two new
  handlers, both appended at the end of their event: `UserPromptExpansion`
  (matcher `^craftsman:`, a command the user typed) and a last `PreToolUse`
  group on `Skill` (a call the model made). Codex users approve the new
  `PreToolUse` position in `/hooks`. Codex does not load
  `UserPromptExpansion`. SessionEnd reads the note and never the
  transcript: its budget is 1.5 s, and a 310 MB transcript took 5.8 s.
- A release no longer stops a hook under Codex without saying so (CR-320).
  Codex trusts a plugin hook by its position in `hooks/hooks.json`, so a
  handler inserted ahead of others made Codex skip them until reviewed in
  `/hooks` (CR-317). The suite now compares every position the last tag
  published with the same position now, and refuses one whose definition
  changed unless this changelog names its key. New handlers go at the end of
  their group. Measured on the 4.17.0 change that added the end-of-turn gate
  at the head of `Stop`: it is refused, on the three positions it moved.

### Removed
- `knowledge/design-patterns.md` and the Symfony pack's
  `ddd-domain-design.md` and `ddd-cqrs-architecture.md`: deprecation stubs
  that announced their removal in v4.0. Their content lives in
  `knowledge/patterns.md` and `knowledge/ddd/`.
- `monitors/monitors.json` and the `test-failures.log` it tailed (red team
  D7). A plugin monitor receives no exported environment, so it tailed a
  fallback file the writer never used (0 bytes on a live install). The
  session already wakes on a regression through `post-bash-test-verify.sh`.
- `setup/wizard.md` (red team D8): referenced nowhere, superseded by
  `/craftsman:setup`.
- `post-compact-verify.sh` and `tool-failure-tracker.sh` (red team D6).
  Claude Code discards the `systemMessage` of PreCompact and PostCompact
  hooks (hooks reference), so both compaction hooks showed nothing to
  anyone, and the failure list was read only by those summaries. Codex
  loads `PostCompact`: its position is removed, not moved, so there is
  nothing to approve. The `PostToolUseFailure` handler that remains is
  now `PostToolUseFailure:0:0`, an event Codex does not load.
- Plugin settings that nothing ever read (red team D2, D3): `sentry_token`
  (stored in the keychain, used nowhere: clear it if you set one),
  `sentry_project`, and `packs` (pack selection follows `stack`, and the
  same packs loaded whatever it held). `packs.external` in
  `.craft-config.yml` is unchanged. `context_budget.max_learned_skills` is
  gone too: no code enforced it.
- The Sentry circuit breaker, channel cache and channels library (red team
  D1): nothing recorded a failure since March, so the breaker could never
  open, and the hook it guarded makes no network call.
- `hooks/file-changed.sh` and its `FileChanged` handler (CR-339). It never
  ran: the event matches the changed file's basename, and only letters,
  digits, `_` and `|` take the exact-match path (code.claude.com/docs/en/hooks,
  read 2026-11-29). The handler shipped `*.php|*.ts|*.tsx`, then
  `src/|app/|lib/|libs/|packages/|apps/`, and neither can match a basename.
  Its five tests called the script directly and stayed green on a hook that
  was never wired to anything. `test-hook-inventory.sh` now refuses a
  `FileChanged` matcher that is not a list of literal names. Codex does not
  load `FileChanged`, so no trusted Codex position moves.

### Changed
- SubagentStart sends the write ladder, then the blocking rules, to the
  agents that write, and nothing to `Explore`, `Plan` and
  `claude-code-guide`, which write nothing (CR-354). The list is
  `context_budget.subagent_digest_skip`. An unknown or missing agent type
  still gets the digest.
- The session menu folds the commands the user types into one line, each
  command once, and the Superpowers note into one line (CR-353). The menu
  drops from 1,605 to 811 characters and the session context from 2,077 to
  about 1,950, of which the write ladder and the residual-risk line are 40
  percent.
- `pre-compact-save.sh` prints plain text, which Claude Code uses as the
  instruction for the compaction summary: every finding that landed and is
  still open, and every red test run, so they survive a compaction. It
  prints nothing when nothing is open.
- The README header shows the marks of the four hosts the plugin runs on,
  Claude Code, Codex, Grok and Hermes, each linked to its install section.
  The host badges lose their logos: the Codex one named a Simple Icons slug
  that no longer exists and showed none, and the Grok one showed the X logo.
  Sources and licenses: `.github/assets/hosts/NOTICE.md`.

### Fixed
- An unknown `CRAFTSMAN_HOOK_PROFILE` (a typo, `strict`, or `full`, which
  SECURITY.md advertised) skipped the ten secondary hooks in silence. It now
  runs as `standard` with a warning on stderr (CR-356). `minimal` and
  `standard` are the two profiles.
- In guided mode, a rule whose doctrine lives in a pack pointed to
  `knowledge/packs/...`, a file that does not exist. A pack concept id is
  now its path from the plugin root.
- `bias-detector` honours `CRAFTSMAN_DISABLED_HOOKS` (CR-339). The hook
  profile documentation used it as its example and it never read the switch.
- A route constant is no longer read as a hardcoded password (CR-321). SEC001
  took any literal of 12 characters or more assigned to a name ending in
  `password`, `token` or `secret` for a credential, so
  `FORGOT_PASSWORD: '/forgot-password'` refused every write of the routes file
  that held it (seen 2026-11-21, where an agent then worked around the gate).
  A lowercase URL path is now a route for the name rule, value by value: a
  secret beside a route on the same line still counts, and a value that opens
  on `/` with an uppercase letter, a `+` or a `=` is still a secret. Issuer
  prefixes are caught wherever they sit, as before.

## [4.19.0] - 2026-11-19

Under Codex the healthcheck names each plugin hook Codex skips until it is
reviewed in `/hooks` (CR-317), and a PHP write no longer passes before the
write to be blocked after it (CR-314).

### Added
- Under Codex, the healthcheck names the plugin hooks Codex skips (CR-317).
  Codex runs a plugin hook only once its exact definition is trusted, and
  keys that trust by the hook's position in `hooks/hooks.json`. A release that
  inserts a handler ahead of others moves them onto keys trusted for another
  definition, so they stop running until reviewed in `/hooks`, and the row
  said "trust is not measured here". It now reads the record Codex keeps in
  `config.toml` and lists each hook never approved, changed since approval or
  disabled. Its verdicts match Codex 0.163.0's own `hooks/list` on all 19
  handlers of 4.18.0. On a machine whose approvals dated from September, 9 of
  19 were skipped, among them the git guard and the end-of-turn gate.

### Fixed
- One PHP write gets one verdict (CR-314). PHP002 only looked for `class` at
  the start of a line, so `<?php class Bad {}` passed before the write. The
  PHP001 auto-fix then moved that class below the declare, and the post-write
  blocked what the pre-write had allowed. PHP002 now sees a class declared
  after the opening tag or a statement on its line, and the pre-write judges
  an auto-fixed write as it will land, so a project rule anchored on the line
  start agrees with the post-write too.

## [4.18.0] - 2026-11-18

On Grok each write is judged once, by the exported gate, which keeps the git
guards (CR-310), and no model call holds a write any more (CR-315). Claude
Code and Codex are unchanged.

### Fixed

- On Grok each write is judged once (CR-310). Grok 1.0.62 discovers the plugin
  Claude Code installed and runs its hooks, and runs the exported gate in
  `~/.grok/hooks` too: every hook ran twice (measured with `grok -p` and its
  debug log). The plugin path also skips the git guards, which carry `if`. A
  hook Grok runs from a plugin path now steps aside when a live exported gate
  is there (`hooks/lib/exported-gate.sh`), and the export marks its own
  handlers so they never do. A Claude Code session started from a Grok shell
  keeps its gate, and an exported gate whose checkout is gone is not stepped
  aside for.
- On Grok the agent hooks no longer hold every write for seconds (CR-315).
  Grok has no `async`, so the DDD verifier, a `claude -p` call, ran in line:
  8.3 to 9.3 s per write, and the final review overran the session-end
  budget. The Grok export turns the agent hooks off with the switch they
  already honour (`CLAUDE_PLUGIN_OPTION_AGENT_HOOKS=false`). The cheap async
  handlers, the test-run reader among them, stay.

## [4.17.0] - 2026-11-17

A turn no longer ends with a blocking finding left on disk (CR-259): the
model is sent back to the file it was told to fix, once, with each file and
rule named. A violation a Bash command wrote during the session no longer
passes later edits as if it were the file's past (CR-313).

### Added

- A turn does not end with a blocking finding left on disk (CR-259). A
  post-write refusal comes after the write landed: the model read "BLOCKED"
  and could still report the work done without coming back to the file. A
  synchronous `Stop` hook, `end-of-turn-gate.sh`, now sends the turn back
  with each file and rule named while a blocking finding a write of this
  session left on disk is still there: strict blocks, moderate warns, relaxed
  is silent, and a turn already sent back once is never looped. It reads the
  session state alone (58 ms median when nothing is open, under the cheapest
  hook already bounded). A refusal of the pre-write gate never landed, a file
  deleted since and a finding the file held before the session never hold
  the turn.

### Fixed

- A blocking finding a write of this session left on disk is no longer held
  as the file's past (CR-313). Since 4.16.0 the file on disk is an implicit
  mark, so a violation a Bash command wrote (read back by the post-write,
  never refused) let every later edit of that file through. The rules a
  post-write of this session reported blocking on a file are now left out of
  its mark, and the next edit is refused for them.

## [4.16.0] - 2026-11-17

The gate judges an edit by what it brings. A one-line change to a file that
already carried a blocking finding goes through, with the finding reported
as held, and the post-write gives the same verdict (CR-306). On Grok, a
write the host truncated is refused instead of judged on the part that
arrived (CR-311), and from Grok 1.0.71 the exported write gates fail closed
(CR-310).

### Changed

- An edit is refused for what it brings, not for what the file already held
  (CR-306). The pre-write gate judged the whole would-be file, so a one-line
  edit to a file that already carried a blocking finding was refused for code
  it did not touch, in every project that had not marked its debt first. The
  file as it stands on disk is now an implicit mark: the Nth occurrence of a
  rule is reported but held back when the file already held N. What the edit
  brings still blocks, a new file holds nothing, and secrets (SEC*), the
  structural ratchet and any severity set by name in `.craft-rules.yml` still
  block. The post-write of the same file agrees: the gate hands it the counts
  it held, so the model no longer reads "allowed" before a write and
  "BLOCKED" after it. The file on disk is only judged on the way to a
  refusal, so a clean write costs nothing more.

- On Grok 1.0.71 and later the write gates fail closed (CR-310). Grok fails
  a hook open on timeout or crash unless the handler sets `failClosed`, so a
  gate that crashed let the write through. The Grok export now sets it on the
  handlers `hooks/hooks.json` already declares `onFailure: block`, and on no
  prompt or session hook. An older Grok loads the field without effect
  (measured on 1.0.62), so re-running `craftsman-grok-install` is safe on any
  version.

### Fixed

- A write the host truncated is refused instead of judged on the part that
  arrived (CR-311). Grok cuts the long strings of a tool input over 128 KiB
  and sets `toolInputTruncated`; nothing read it, so a violation in the cut
  end of a large write passed the gate. The refusal says why and asks for
  smaller edits. Other hosts' payloads pay no extra process for the check.

## [4.15.0] - 2026-11-16

The gate reports what it does, and long files stop costing seconds. A PHP or
TypeScript file of 2000 lines is checked in a fraction of the time it took.
The session banner no longer says no pack is loaded while every pack refuses
writes (CR-301), `ratchet.py check` judges every file a pipeline hands it
(CR-280), and in this repository's CI the Python 3.9 floor gates merges again
(CR-305).

### Changed

- A write to a long PHP or TypeScript file no longer costs seconds. PHP003
  (public setter), TS001 (`any`) and TS003 (non-null assertion) spawned one
  `grep` per line of the file, so the post-write on a 2000-line file took
  6.4 s in PHP and 11.5 s in TypeScript. Each rule now runs one `grep` over
  the file and loops only over the lines it returns: 0.8 s and 0.6 s on the
  same files (best of three runs against the previous code, macOS, bash
  3.2). Two new fixtures witness that PHP003 and TS003 still report.

### Fixed

- The session banner no longer says `packs: none loaded` while every pack is
  loaded and refusing writes (CR-301). The packs loaded inside a command
  substitution, so they vanished with the subshell before the healthcheck ran
  in the hook's own shell: the same banner read `PACKS:ai-ml,...,symfony` and
  `packs: none loaded`, and the false half is the one a debugging session
  trusts. `tests/core/test-session-start.sh` now holds the two halves to agree.
- `ratchet.py check` judges every file it is given (CR-280). `check a b`
  measured `a` and exited 0 whatever `b` held, so a caller passing several
  files believed all of them were checked. With one file the output is
  unchanged, which is what the hooks and `craftsman-ci` parse. With several,
  each line names its file. A call with no file prints the usage and exits 2.
- The Python 3.9 floor runs again and gates merges (CR-305). `ubuntu-latest`
  moves to 26.04, where setup-python publishes no 3.9, so the job went red on
  every run from 2026-11-02. Nobody saw it: `CI Summary`, the one check branch
  protection reads, listed twelve of thirteen jobs by hand and not this one.
  The job is pinned to `ubuntu-24.04`, the summary fails over every job in its
  `needs` (a cancelled one included), and `tests/meta/test-ci-gate.sh` holds
  every job of `ci.yml` in those `needs`.

## [4.14.1] - 2026-11-16

Correction learning records again. Since 4.10.2 a write refused before it
reached disk left nothing for the next write to answer, so the loop that turns
your fixes into instincts went quiet on Claude Code, Codex and Grok alike. A
refusal is now a finding the next accepted write settles (CR-300).

### Fixed

- Correction learning records again (CR-300). Since 4.10.2 the pre-write
  gate refuses a blocking finding before the file lands, and it dropped the
  finding: post-write had nothing pending to answer, so the loop recorded
  almost no correction (176 in August, 3 in November on one machine under
  daily use). A refusal is now recorded as a blocking finding and left
  pending on its file, and the next accepted write records `fixed` through
  the existing check. Covered for Claude Code `Write` and `Edit`, Codex
  `apply_patch` and Grok `search_replace`. A refusal costs about 170 ms more,
  a clean write nothing. ADR-0020 amended.
  A cross review (Codex) found three ways the first version recorded on
  the wrong file or lost a finding, fixed before release: two packages of
  one patch with the same relative path, a payload cwd apart from the
  hook's, a second refusal dropping a rule.

## [4.14.0] - 2026-10-24

Two guards, a faster gate, and a cockpit you see without opening it. A git
command that switches the project's hooks off is refused (CR-258), and a red
test waved away as flaky without a ticket sends the turn back (CR-289).
SEC001 covers JavaScript and Python with today's key shapes (CR-257), files a
Bash command changed are reviewed (CR-256), and a test run that tested
nothing grants no evidence (CR-255). A write costs about half of what it did,
a prompt a third, and a session start half (CR-278, CR-290). On Claude Code
the cockpit now ships in the plugin: a line above the prompt says where the
session stands, and each answer that changed it gets a receipt.

Upgrading can refuse a file that 4.13.1 let through: a credential literal in
a `.js`, `.jsx`, `.mjs`, `.cjs` or `.py` file, and a key with a recent issuer
prefix (`sk-ant-`, `sk-proj-`, `glpat-`, `npm_`) in any covered language.
SEC001 is never ignorable: move the value to the environment and rotate it.

The cockpit now ships in the craftsman plugin. If you installed the separate
`craftsman-cockpit` plugin, uninstall it: its 4.14.0 is empty, so updating it
also removes the old module.

### Added

- On Claude Code, a line above the prompt says where the session stands: the
  writes the gate judged, the blocks still open with their rule and file, the
  warnings, and what the tests say (red with the run that failed, verified, a
  run that tested nothing, not run). It appears once the session has
  something to report and is redrawn after every write the hooks judge;
  Ctrl+X then Ctrl+A folds it. Each answer that changed it gets one line
  under it, as in `craftsman: 3 writes, 1 blocked, 0 warnings · 1 open:
  LAYER001 Order.php · tests not run`; a turn that only read or talked gets
  none. Both read `craftsman-helper session status`, a JSON view of what the
  hooks keep for the session, and decide nothing (ADR-0031). Measured in a
  headless Claude Code 2.1.310 session on a synthetic project: the receipt
  line came from the real hooks through the real helper.
- SEC001 covers JavaScript and Python, and knows today's key shapes. An
  Anthropic or OpenAI project key was written to a `.ts` file with no
  finding while the repository's own secrets scanner knew both prefixes, and
  a `.js` or `.py` file got no SEC001 at all. The shapes now live in one list,
  `hooks/lib/secret-patterns.sh`, that every pack reads: Anthropic `sk-ant-`,
  OpenAI `sk-proj-`, `sk-svcacct-`, `sk-admin-` and legacy `sk-`, GitLab
  `glpat-`, npm `npm_`, Slack webhooks, GitHub `ghs_`, `ghu_`, `ghr_`, Stripe
  `rk_live`, AWS `ASIA`, a typed `API_TOKEN: str = "..."`, and a `*_KEY`
  constant holding a 32-character key. Issuer prefixes match with case and
  never inside a longer word, so `Asia/Kolkata`, `task-...` ids and storage
  keys stay silent. An env read on the line no longer hides an issued key:
  `process.env.KEY ?? "sk-ant-..."` ships the key. This reverses the CR-231
  choice to leave secrets out of JavaScript (CR-257).
- A turn no longer ends on a red test waved away. A new synchronous Stop
  hook, `test-dismissal-guard.sh`, sends the turn back when a test run that
  failed in the session is still outstanding and the last message calls it
  flaky, intermittent, known, pre-existing, unrelated, or green alone, with
  no ticket named (`ORD-42`, `#123`, an issue URL). A test red in the suite
  and green alone depends on shared state, order, time or the filesystem: a
  defect, not noise. Blocks in strict, warns in moderate, silent in relaxed;
  a second stop on the same excuse is shown to the user, never looped. The
  words are data, a `TEST_DISMISSAL` category of the bias patterns (English
  and French). `/craftsman:debug` and `/craftsman:verify` name the excuse
  among their red flags, with pre-existing deprecations reported instead of
  fixed (CR-289).
- The agent can no longer switch the project's git hooks off. A new
  PreToolUse hook, `git-bypass-guard.sh`, refuses `--no-verify` on any git
  subcommand, `git commit -n`, `-c core.hooksPath=...`, `git config
  core.hooksPath <dir>`, `HUSKY=0`, `SKIP=...`, `LEFTHOOK=0`, and a `git
  stash` run in the same command as a commit, with the reason. A model has
  been seen committing six times in a row with `--no-verify` and `git stash`
  against rules forbidding it (anthropics/claude-code #40117): a rule the
  model reads is advice, a refusal is not. The command is read token by
  token, so `--no-verify` quoted in a commit message passes. It runs on the
  git subcommands Claude Code's `if` filter sees, which is best effort
  (`env git ...` and `sh -c` are not seen), and fails closed. The user keeps
  the choice: run the command themselves, or set `hooks.disabled:
  git-bypass-guard` (CR-258).
- Files a Bash command changed are reviewed. Claude Code 2.1.269+ lists them
  in `tool_response.bashEditDiff`; `post-write-check.sh` now runs after every
  Bash call and judges each listed file as a Write, under its own path. A
  call that changed nothing leaves before any library loads. The host records
  the list in bypass and auto mode, elsewhere only with `bashEditDiffEnabled`
  in user or managed settings, and documents it as best effort: the pre-write
  gate remains the only refusal before the disk (CR-256).

### Changed

- The latency suite's ceilings follow the hooks down: post-write from 6.5 to
  3.55 times the calibration baseline on macOS and from 11.4 to 4.9 on Linux,
  the other rows alike, from four CI runs on the final code and a
  maintainer's laptop under load. Left where they were, they sat at twice
  what the hooks now cost, so a doubling would have passed.
- The cockpit moved into the craftsman plugin: one install, and `/instincts`
  finds the core at the plugin's own root instead of through the session
  binding, the repository layout and `PATH`, the lookup two field failures
  came from (CR-279, CR-291). Codex and Grok never see the module: it is
  declared by `hooks/claude-code.json`, which only Claude Code's manifest
  names, while `hooks/hooks.json` holds none. Measured: a module that fails to
  load leaves the command hooks running on 2.1.310, and Claude Code 2.1.218,
  the minimum, ignores the module file and runs the hooks (ADR-0031 amended).
- Every write costs less: a post-write about half, a pre-write about a
  third less (median of seven alternating runs against the previous code,
  2043 to 1030 ms and 1421 to 905 ms on a loaded machine). Claude Code had
  started offering to disable the plugin's slow hooks. Each hook now reads
  a pack manifest once instead of four times through subshells, a write
  reads the metrics schema stamp instead of running ten migration probes,
  and the craft config is read in one jq instead of five per custom rule
  (CR-278). A second pass, from a profile rather than a guess, took a
  further 16 percent off a post-write and 15 off a pre-write (CPU time,
  alternating runs against the previous code: 600 to 503 ms and 558 to
  480 ms). The manifest memo of the first pass searched every pair for
  each question, 2,200 loop turns per hook; it now jumps to the key. The
  PHP root namespace lookup ran a process per directory up to `/`, the
  project root behind every metrics row ran `git` four times, and each
  pack manifest had its own `stat`; each is now done once or in-shell.
- A prompt waits less before the model sees it: the bias detector, which
  runs on every prompt, takes about 70 percent less CPU (alternating runs
  against the previous code under the same load: 478 to 144 ms on a prompt
  with no bias, 496 to 149 ms on a signal hit), and the latency suite reads
  it at 0.50x its baseline instead of 1.60x. The pattern registry derived
  each language's variable suffix in a subshell, thirteen times for every
  pattern it was asked for: 221 subshells per prompt. It now derives them
  once, when it loads. The reported-speech check ran once per category
  instead of once per prompt, and the pending Sentry request was read by a
  Python start where jq does (CR-278).
- A session starts in about half the time: SessionStart, which Claude
  Code waits for before its first response, went from 1630 to 900 ms at
  startup and from 1680 to 950 ms after a compaction (alternating runs
  against the previous code, on a copy of a 26,000-violation metrics
  database), same banner. On macOS each pack skill cost a python3 start to
  compute a relative path; the known-language registry was rebuilt by each
  of eight subshells; the healthcheck and the routing table ran an awk and
  a grep per skill; and the metrics database ran its fourteen migration
  probes although it carried this version's schema stamp. Each is now done
  once or in-shell. The cost: SessionStart no longer re-runs the migrations
  over a database damaged by hand whose stamp still matches, the same trade
  the write hooks already made (CR-290).
- SessionStart sweeps the files of sessions that ended without a SessionEnd
  once a day instead of on every start: what it takes is a week old, and it
  cost each start a find and a Python start (32 ms). The sweep had no test;
  it has three now.
- The structural ratchet records function-level debt only: worst-function
  complexity, longest function and suppression count. A file that grew with a
  feature failed the ratchet until someone raised its budget: on this
  repository 270 of 473 raises moved `file_lines` alone, while LOC001, the
  rule that owns file length, is advisory. `file_lines` and `fan_out` are
  still printed by `ratchet.py measure` and dropped from an older row on its
  next update. A raise keeps one reason, the newest (git keeps the history),
  and `ratchet.py check --tight` refuses a mark looser than its file or a
  touched file with no row, so a pipeline can require the tightened mark to
  be committed. ADR-0025 amended (CR-288).

### Fixed

- A compaction no longer restarts the session's metrics. SessionStart fires
  again after a compaction, with the same session id, and it rewrote the
  session's start time and deleted its write and violation tallies: a
  session that ran five days and compacted five times was measured from its
  last compaction, with every earlier write gone. After a compaction the
  session now keeps both; a session that starts, resumes, forks or clears
  restarts them as before (CR-296).
- `craftsman-ci` scans a file once however it is spelled on macOS. The key
  that deduplicates the scan folds `//`, and under bash 3.2 that fold kept a
  backslash, so `src//Order.php` and `src/Order.php` were two files and
  their findings counted twice. Linux runners, on bash 5, were not affected
  (CR-297).
- Pack skills no longer disappear while a session starts. SessionStart
  deleted every pack skill and copied it back, and Claude Code's hooks
  reference says skill discovery runs before SessionStart hooks finish, so a
  session that looked in between could start without them (deduced from
  that timing, never observed). A skill a loaded pack still serves is now
  refreshed in place (CR-290).
- The pack manifest identity list from the second CR-278 pass never
  answered under bash 3.2, the macOS shell: `${path//\/\//\/}` keeps the
  backslash there, so no lookup matched and every manifest was stat'ed on
  its own. Answers were right, the saving was not there. A test now fails
  when a manifest the list holds is stat'ed (CR-290).
- A new interactive Claude Code session was taken for a Codex session: its
  SessionStart carries `model` and no `prompt_id`, which the host detection
  read as Codex. The session binding went under `~/.codex`, the startup
  healthcheck talked about Codex, and the cockpit mod's `/instincts` pane
  said "craftsman-helper not found". Found on 32 sessions of one machine
  since 4.12.3. Claude Code's `scratchpad_dir` now names it, and `model`
  means Codex on SessionStart only with Codex's `permission_mode`; the
  interactive payload is captured as a fixture (CR-291).
- A test run that failed no longer has its failure erased by a narrower run
  that passes. The suite went red on one test, the agent ran that test alone,
  it passed, and `post-bash-test-verify.sh` granted the verification evidence
  and cleared the failure: the plugin endorsed "flaky, passes alone" instead
  of refusing it. Each red run now stays outstanding until a run that adds no
  argument to it passes (`hooks/lib/test_scope.py`): a filter, a path or a
  test name may narrow the run, and which flags narrow is each runner's
  business, so any added argument counts. Another suite going green does not
  answer this one either. The cost of that doubt is one re-run of the red
  command (CR-289).
- The structural ratchet measured every PSR-12 method (opening brace on its
  own line) as complexity 0 over one line, and a multi-line signature as its
  signature only: it closed the function on the brace. It now finds the body
  after the header, so PHP methods and functions with long parameter lists are
  measured. The ruler changed (instrument 3): a mark taken by the previous
  one is re-taken on the next touch, without failing an untouched file
  (CR-288).
- Re-taking a mark after an instrument change erased the row's reason and the
  rule baseline's counts stored with it, so inherited rule findings would have
  blocked again after an upgrade. Only the measured numbers are re-taken now
  (CR-288).

- A test command that exits 0 no longer grants verification evidence when it
  tested nothing: an npm script that only echoes, a suite with every test
  skipped, PHPUnit with zero assertions. Packs declare the wording in a new
  `empty_run_markers` capability, each marker taken from a real capture in
  `tests/fixtures/test-runs`; the skill's `set-verified` is refused until a
  run that tested something passes (CR-255).
- A plugin update inside a session left the session binding on the old
  plugin root, so the cockpit mod ran the previous version's helper
  (`/instincts` printed a usage line in its pane). The binding now follows
  the root the hooks run from, and the pane names the helper it ran when it
  fails (CR-279).

### Removed

- `config/default-config.yml`. It said it was copied to
  `~/.claude/.craft-config.yml` on first run; no code has read it since the v4
  configuration format, and it described that file in the pre-v4 one
  (`version: "2.1"`, a `packs:` mapping). The configuration follows
  `schemas/craft-config.schema.json` and `/craftsman:setup`.

## [4.13.1] - 2026-10-20

A refusal no longer offers a `craftsman-ignore` marker that the rule ignores
(CR-230). LAYER004 recognises the Domain under any root namespace your
`composer.json` declares, not only `App\` (CR-244). The FAQ and both READMEs
now say which PHP rules hold on any framework (CR-242).

Upgrading can refuse a file that 4.13.0 let through: raw SQL in a Domain
namespace under a root other than `App\`, outside a `/Domain/` path. To phase
it in, set `LAYER004: warn` for that directory in its `.craft-rules.yml`.

### Fixed

- LAYER004 (raw SQL or DQL inside the Domain) recognised a Domain namespace
  only as `App\Domain`, so a project whose `composer.json` declares another
  root (`Acme\`, a Slim or Laravel application, a monorepo package) passed it
  outside a `/Domain/` path. It now reads the root from the psr-4 map, as
  LAYER001 to LAYER003 already did, through one shared reader in the PHP pack
  (CR-244).
- The FAQ said language rules "only activate for the packs you enable". Every
  shipped pack judges its own files whatever the `stack` setting says, and the
  setup's framework question and the pack's Symfony name read as "Symfony
  only" to a PHP developer on Slim. The FAQ and both READMEs now say which PHP
  rules hold on any framework, which two rule behaviours know Doctrine, and
  that `stack` switches no shipped pack's rule; `tests/core/test-doc-claims.sh`
  reads the pack manifests and the namespace reader before it reads the
  documents (CR-242).
- A refusal offered a way out the gate then refused: SEC001 ended on "Use //
  craftsman-ignore: <RULE_ID> to suppress", a marker SEC001 to SEC003 never
  honour (`never_ignorable: true`), the post-write JSON and the project-wide
  pattern said the same, and post-write's stderr claimed no SEC rule takes a
  marker, false for SEC004. `rule_marker_advice` now reads the manifest: the
  marker is offered only to the rules that honour it, the others are named as
  "No marker silences ...: fix the code.", in stderr, in the JSON, in the
  warning actions, and in the exported doctrine (`no marker`). The subagent
  gate let a marker hide SEC001; it honours the manifest like the write gates
  (CR-230).

## [4.13.0] - 2026-10-19

JavaScript gets the craftsman rules (`.js`, `.jsx`, `.mjs`, `.cjs`, native
JavaScript and jQuery included), SEC004 refuses unescaped values reaching an
HTML sink in TypeScript and JavaScript, the instinct review pane ships as the
`craftsman-cockpit` companion mod (ADR-0031), and the hooks follow Claude
Code's recent changes: background test runs, the Task tools, a write gate that
fails (CR-218 to CR-220, CR-226, CR-231).

Upgrading can refuse a JavaScript file that 4.12.3 wrote without a word. To
phase the rules in on an existing codebase, set them to `warn` for a directory
in its `.craft-rules.yml`.

### Fixed

- A test suite run in the background never counted as verification
  evidence: Claude Code 2.1.277 removed `TaskOutput`, the only event that
  carried its result. On 2.1.302 the run ends as a task notification and
  `UserPromptSubmit` fires on it, so `post-bash-test-verify.sh` now also
  listens there (async) and reads `<task-id>`, `<status>` and the exit code,
  tied to the Bash that started it by task id. Captured, not documented for
  shell tasks: see `tests/fixtures/hosts/PROVENANCE.md` (CR-218).
- `/craftsman:team`, `/craftsman:plan` and the `team-lead` agent required
  TaskCreate/TaskUpdate/TaskList, which Claude Code no longer offers on
  Opus 4.8, Sonnet 5, Fable 5 and newer without
  `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`. Each now says what to do without the
  Task tools: coordinate through messages and keep the ledger in the
  reports, as the agent teams documentation prescribes (CR-219).
- A write gate that timed out, was killed or could not start let the write
  through. `pre-write-check.sh` and `config-protection.sh` now declare
  `onFailure: "block"` (Claude Code 2.1.295); older builds ignore the key
  (run on 2.1.294). `pre-push-verify.sh` stays advisory (CR-220).
- The PHP001 auto-fix wrote a file PHP refuses to compile when code shared
  the opening line: `<?php echo 1;` came back with `declare(strict_types=1);`
  below it ("strict_types declaration must be the very first statement").
  The declare now goes right after the tag and that code moves below it; a
  first line that is not a real opening tag (`<?phpx`) is refused instead of
  rewritten. `php -l` judges the result (CR-226).

- On Grok, `instincts approve` refused `.grok/skills`, the one directory Grok
  reads skills from: `instinct_skills.py` kept its own list of host
  directories with Claude Code's and Codex's only. The destinations now come
  from `hooks/host-capabilities.json`, which declares `user_skills_dir` for
  Claude Code and Codex; global promotion on a host that declares none (Grok)
  is refused instead of guessed.
- The suite's shared assertions could give the wrong verdict on a long text:
  `echo "$text" | grep -q` under `pipefail` reports the writer's SIGPIPE when
  grep stops at the first match, so `assert_contains` failed on a text that
  held the needle (macOS CI) and `assert_not_contains` passed on one that held
  the forbidden text. Measured on a 1 MB text: 100 wrong verdicts out of 100,
  none with a here-string, which they read now
  (`tests/core/test-assert-helpers.sh`).

### Added

- JavaScript gets the craftsman rules: `.js`, `.jsx`, `.mjs` and `.cjs`,
  native JavaScript and jQuery included. A `src/domain/order.js` importing
  `../infrastructure/db` was written with no rule at all while the same file
  as `.ts` was refused. The `javascript` language of the react pack now runs
  LAYER001, LAYER004, SEC002 and SEC003 through the same function bodies as
  TypeScript, so the two cannot disagree, plus ESLint at Level 2, the
  protected linter configs and the test runners (`mocha` added). The
  TypeScript-only rules (TS001 to TS003) and SEC001 (secrets, repository
  security rather than code quality) stay out of it (CR-231).
- SEC004, TypeScript and JavaScript: an HTML sink fed by a value the code did
  not write as a literal (`innerHTML`, `outerHTML`, `document.write`,
  `insertAdjacentHTML`, jQuery `.html()`, `dangerouslySetInnerHTML`, and
  interpolated or concatenated markup passed to `.append()` and its
  siblings). `DOMPurify.sanitize(...)` is accepted. Unlike SEC001 to SEC003 it
  is ignorable with a stated `craftsman-ignore: SEC004`, because "a variable
  reaches a sink" is a heuristic.

- ADR-0031: function-hook mods are a companion surface for Claude Code, never
  a gate. A mod lives in `mods/<name>/` as its own plugin, reads and writes
  through `bin/craftsman-helper` only, and registers no tool that could reach
  a decision reserved for a person.
- `craftsman-cockpit` mod: `/instincts` opens a pane listing the project's
  candidate instincts with their evidence, in Wilson-bound order, with
  Approve and Reject buttons wired to `instincts approve|reject` (#45).
  Install: `/plugin install craftsman-cockpit@ai-craftsman-superpowers`.
- The instinct pane explains each candidate: the rule's wording, pack and
  default severity, the acceptance rate with refusals split between
  `craftsman-ignore` and config, the last fix date, what Approve and Reject
  do, and a preview of the exact skill Approve writes.
- A learned skill whose corrections recorded no context carries the rule's
  own wording as its pattern instead of "see the rule definition".
- `craftsman-helper instincts review` (`hooks/lib/instincts_review.py`):
  the review queue as JSON (candidates with evidence,
  approved instincts), refreshed like `candidates`; repository text passes
  the same single-line filter a generated skill uses.
- `tests/mods/test-mods.sh`: the ADR-0031 rules on every mod, each proved
  able to fail on a fixture, plus `claude plugin validate` and `claude plugin
  test` when a `claude` binary is present.

### Changed

- LAYER001 and LAYER004 also read `require(...)` and `import(...)`, not only
  ESM `from`. A TypeScript domain file that reached infrastructure through
  `require` was let through before and is now refused.

- `/craftsman:metrics` step 9 reads `instincts review` and presents each
  candidate from its fields (wording, severity, refusal split, last fix,
  evidence, the exact skill Approve writes), the same data as the cockpit
  pane, on every host. Repository text in the queue is quoted as data.
- `instincts approve`, `review` and `promote` take the skills directory as
  an optional argument: left out, it is the current host's, so the skill no
  longer spells a directory per host.
- `scripts/native-manifests.py` keeps only the root plugin in the Grok
  catalogue: no other host loads a mod.
- A mod's version lives in its marketplace entry only, which
  `scripts/bump-version.sh` already carries.

## [4.12.3] - 2026-09-28

Bugfix release: the PHP analysers report a run that gave no verdict, PHPStan
never runs without its pinned configuration, and the CI comment heading
agrees with the job's exit (CR-211, CR-212). No rule changes.

### Security

- PHPStan no longer runs when its pinned configuration cannot be written.
  The fallback ran it bare, and a bare PHPStan auto-discovers the
  repository's `phpstan.neon`, whose `bootstrapFiles` run PHP (CR-212).

### Fixed

- PHPStan and deptrac report a run that gave no verdict as ANALYSER001, like
  the ESLint, dependency-cruiser, errcheck and clippy adapters. A fatal
  PHPStan error, a deptrac run that failed before analysing (a missing
  depfile) and a run the budget stopped all left the gate as silent as a
  clean file. deptrac's exit 1 counts as a verdict only when it printed a
  finding line. A clean deptrac run still declares no coverage of LAYER001 to
  LAYER004: exit 0 with nothing printed is also what a depfile that does not
  cover the boundary produces, and the regex keeps reporting then (CR-212).
- The CI comment heading agrees with the job's exit. A report that scanned
  no file outside `--changed-only` read "Passed" while the job failed with
  exit 2; the heading now comes from `adapter_compute_exit`, and a zero-file
  comment says whether the diff held nothing to validate or the run did not
  happen (CR-211).

## [4.12.2] - 2026-09-28

Bugfix release: the P2 findings M1 to M18 and I1 of the review of main
eb54d13 (CR-171 to CR-178), and macOS latency ceilings set from measured
spread (CR-179). One new advisory rule, ANALYSER001; no rule becomes
stricter.

### Upgrading

- **Configuration**: `/craftsman:setup` now writes a v4 file (`v: 4`, a
  scalar `stack`, `strictness`, `guided`). A pre-v4 file (`version: "1.0"`
  with a `stack:` mapping) was silently read as `fullstack`; the healthcheck
  now names it as a warning with the keys the resolver ignores. Rerun
  `/craftsman:setup` to migrate. A v4 file with an invalid value is an error.
- **Custom rules** declared in `.craft-config.yml` now run before the write
  as well as after it. A `severity: block` rule refuses the write instead of
  refusing the file once it has landed. An edit to a file that already
  violates such a rule is refused before the write, as pack rules already
  are; the rule baseline mark still demotes inherited occurrences. The hook
  message gains a `line N: ` prefix.
- **Rust with clippy trusted**: a clean clippy run now supersedes RUST001
  and RUST005 as `packs/rust/pack.yml` declares, so an unwrap is reported as
  the advisory CLIPPY001 instead of the blocking RUST001.

### Security

- The secrets scan reads the repository it is given.
  `.github/scripts/secrets-scan.sh` listed tracked files relative to the
  target but let grep open them relative to the caller's working directory,
  so a key in the target could come back SUCCESS. The target is now
  canonicalised and entered before any read (CR-177).
- Exported host gates run whatever the plugin root is called. The
  `grok-hooks` export spliced the raw root into the command body, so a root
  containing `$`, `"` or a backtick was expanded or split and the gate exited
  127 without running. Each manifest command is rebuilt word by word with
  the root quoted; a manifest command that is more than plain words is
  refused at export instead of being written with another meaning (CR-177).

### Added

- ANALYSER001 (advisory, `rules/core.yml`): an analyser that gave no verdict
  is reported. A crashed or stopped ESLint, dependency-cruiser, errcheck or
  clippy left the gate as silent as a clean file. The message names the tool
  and its exit status, never its stderr (CR-174).
- `dashboard.py <db> --score [DAYS]` (through `craftsman-helper dashboard
  --score 7`): the quality score over the last DAYS days, the DAYS before,
  and the trend.

### Fixed

- Custom rules: one pass, `rules_check_custom`, shared by pre-write (on the
  would-be file), post-write and `ci/craftsman-ci.sh`. Each rule is reported
  once, at its first matching line, with severity resolved per file.
  `tests/adapters/test-parity.sh` checks the three front-ends at block, warn
  and ignore (CR-171).
- Rust: an external `#[cfg(test)] mod tests;` opened a test range that ran
  into the body of the next production function, whose `.unwrap()` lost
  RUST001 in the scanner, the hooks and the pipeline. The range ends on the
  item's own `;` or closing `}` (CR-172).
- Analyser coverage reaches the flush. errcheck and clippy declared the rules
  they answer for from inside a command substitution, and the declaration
  died with the subshell: an errcheck finding came out twice, a clean
  errcheck left GO006 standing, a clean clippy left RUST001 in place.
  Adapters now return an `@covered <RULE>` record that the hook and the
  pipeline apply before the flush (CR-172).
- errcheck runs under `sa_timeout` with the per-file budget. Only its two
  verdicts (exit 0 and 1) answer for GO004 and GO006; a fatal exit or a
  stopped run leaves them to the regex (CR-172).
- Semantic fix witness: the content hash that proves a file changed between
  two verdicts was looked up by directory, so a run on `src/Domain/B.php`
  became the witness for an unchanged `src/Domain/A.php`, and a CLEAN on A
  recorded a fix. `haiku_runs` records each run's exact path (additive
  `file_path` column), and a finding with no recorded content for its own
  file stays open (CR-173).
- Quality score: one formula, `quality_score` in `hooks/lib/dashboard.py`
  (findings per write: blocked 1, warned 0.3, each `fixed` correction gives
  back 0.6). `/craftsman:metrics` computed its own score from
  `action='fix'`, a value the corrections table never holds, so the fix
  bonus was always zero (CR-173).
- SubagentStop gate: rule severities are honoured. It never initialised the
  rules engine and `add_warning` bypassed `rules_severity_for_file`, so a
  rule set to `ignore` still reached the main loop and a `block` rule was
  filed as a warning (CR-174).
- Final review scope includes untracked files that `.gitignore` does not
  exclude. A class created during the session and never staged was absent
  from the review that looks for new classes without tests (CR-174).
- `/craftsman:setup` Step D takes the canonical baseline with
  `craftsman-ci baseline`, which records rule violations as well as
  structure, so inherited debt reports as warnings instead of blocking the
  first edit (CR-175).
- `config_validate` in `hooks/lib/config.sh` checks a config against the
  schema with the resolver's own reader; the healthcheck config row uses it
  (CR-175).
- doc-writer and ui-ux-director no longer open on a shell command their tools
  allowlist refuses; they start from the context their caller provides. The
  turn-budget suite fails when an agent body prescribes a shell command
  without Bash in its tools (CR-176).
- security-pentester no longer isolates into a worktree, where the
  uncommitted changes it audits are absent. The turn-budget suite refuses
  worktree isolation on any agent that reviews or audits (CR-176).
- The Mikado method, the refactor and legacy skills, the legacy-surgeon agent
  and the characterization example no longer prescribe `git reset --hard` or
  a path checkout to undo an attempt. A mark taken before the attempt
  reverses exactly what the attempt changed, and the user's uncommitted and
  untracked work survives. `tests/core/test-attempt-revert.sh` runs every
  documented sequence on a throwaway repository (CR-176). The skills exported
  to Hermes carry the same correction: the committed export was regenerated
  without a drift check, so it still prescribed `git reset --hard`, and
  `tests/adapters/test-hermes-plugin.sh` now fails when regenerating it
  changes a file.
- An unreadable CI report is never commented as Passed. The shared comment
  formatter fell back to zero counters while the job failed with exit 2; it
  now renders `Craftsman Quality Gate -- Error`, checked for github, gitlab,
  bitbucket, jenkins and generic (CR-177).
- The PHPStan diagnostic example checks the `trust_project_tools` consent and
  calls Level 2 active only after a probe shows a finding (CR-178).

### Changed

- ADR-0023 gains an amendment recording what shipped: the test-failure
  wake-up, the evidence gate and its exemptions, a single monitor, and a
  pre-push hook that only warns (Hermes is the one host that refuses a push).
  README (both mirrors), SECURITY.md, references and guides are aligned
  (CR-178).
- macOS latency ceilings are set from 30 measured runs of the runner's own
  spread instead of a guess, and `tests/perf/test-hook-latency.sh` fails when
  a ceiling exceeds 1.5 times its quiet reading, so a ceiling cannot drift
  into meaninglessness (CR-179).

## [4.12.1] - 2026-09-27

Bugfix release: the Hermes gate findings B6 to B8 of the review of main
eb54d13 (CR-170) and their Strix follow-up, a Python pack false positive, and
a repository layout fix. No configuration or rule changes.

### Security

- Hermes terminal gate: the command is read the way a shell runs it. `echo
  ok;git push`, `env git push`, `sh -c "git push"`, `eval git push`,
  `$(git push)` and a git alias for push all went through while `git push`
  was refused. Operators count even glued to a word, wrappers and assignments
  are stripped, nested shell text is read, aliases are resolved, and a push
  or commit the reader cannot place is refused as `unknown`.
- Hermes terminal gate: a push is judged on what it publishes. After a pass
  on HEAD, `git push origin unsafe` published another branch's tree. Every
  refspec source must carry the judged tree; `--all`, `--mirror`, `--tags`,
  glob refspecs, `push.default=matching` and `remote.<name>.push` rules are
  refused because their sources cannot be listed. Deleting a remote branch
  still passes.
- Hermes terminal gate: every gated git call of a compound command is judged
  (Strix review). Only the first was, so `git push origin HEAD; git push
  origin unsafe` published a tree nobody judged. Several pushes are each
  judged; a commit next to a push in one command is refused, since the
  commit the push would publish does not exist yet; a push naming a ref that
  does not exist says so.
- Hermes conclusion gate: a CI report is a verdict only when it parses,
  carries its summary, agrees with its exit status and covers the changed
  source files. An unparsable report or a zero-file report with exit 2 was
  read as no finding and recorded a pass; it is now an unknown verdict, and
  the conclusion waits. A turn that changed no file of a known language still
  passes.
  A language registry that cannot be read is an unknown verdict too, never a
  turn with nothing to judge.

### Fixed

- The Python pack's WARN-PY001 counted the commas of a return annotation as
  parameters: `def resolve(verb, args, where) -> tuple[str, list[str]]` was
  reported as a function with four or more parameters. The pattern now stops
  at the closing parenthesis.

### Removed

- `.codex/config.toml` is no longer in the repository. It was a
  contributor's own Codex project layer (it set a Claude Code flag in Codex
  shells) committed by mistake, next to `.codex-plugin/`, the manifest Codex
  actually installs. `.codex/` is ignored like `.grok/`.

## [4.12.0] - 2026-09-27

Native install on the three hosts that load plugins (Claude Code, Codex,
Grok), a Grok write gate that actually runs, and per-host session isolation.
Hermes keeps its own plugin manifest (`plugin.yaml`).

### Upgrading

- **Grok**: run `bin/craftsman-grok-install` again (or
  `craftsman-ci export --target grok-hooks --into ~/.grok/hooks`). The gate
  that runs is now the global `~/.grok/hooks/craftsman.json`; a project
  `.grok/hooks` file from 4.11.0 still needs `grok --trust` to run.
- **Codex**: install from the native entry point
  (`codex plugin marketplace add BULDEE/ai-craftsman-superpowers`, then
  `codex plugin add craftsman@ai-craftsman-superpowers`) and trust the
  handlers in `/hooks`. Installing never grants trust.
- **Skills and scripts that read the metrics database** from a shell: resolve
  it with `bash "$(craftsman-path bin/craftsman-runtime)" metrics`. The
  `~/.claude/craftsman-metrics-db-path` bridge is a Claude Code fallback only;
  native Codex and Grok sessions never read it.
- `/craftsman:healthcheck` names the export command when a gate is missing,
  behind this install, or written by another install.

### Added

- Grok native install (`.grok-plugin/plugin.json`,
  `.grok-plugin/marketplace.json`) and `bin/craftsman-grok-install`, which
  installs the plugin and writes the global gate. Grok lists a plugin's
  `hooks/hooks.json` as `hookType: file` and runs none of it on a fresh
  process (measured on 1.0.34 and 1.0.40), so the gate is exported from the
  same manifest instead of typed twice. It judges `write` and
  `search_replace` before disk and keeps `pre-push-verify.sh`. When no other
  review CLI is installed, the semantic review falls back to `grok -p`.
- Codex native entry point (`.codex-plugin/plugin.json`, catalogue in
  `.agents/plugins/marketplace.json`). The native loader reads the 22 skills
  and 14 handlers without the Claude manifest. Codex 0.155.1 omits hooks from
  the portable root `plugin.json` format, so the package ships no competing
  root manifest.
- All 12 agent missions ship as ordinary files before the first session.
  `scripts/native-manifests.py` generates the Codex and Grok manifests and
  `--check` fails on drift between the six pack agent copies and their
  sources; `scripts/bump-version.sh` runs it.
- `bin/craftsman-runtime`: one resolver for the current host and session
  store (`metrics`), used by skills and one-off queries.
- Grok slash names: `/name`, except `/plan`, `/loop` and `/workflow`, which
  Grok already owns and which stay `/craftsman:name`.
- The shared `hooks/hooks.json` matchers also name Grok's write tools, and
  the healthcheck gained a `write-gate` row: ok when the gate's owner marker
  matches this install, the export command otherwise.

### Changed

- Every session store is bound to its host and session. A validated binding
  from the hook payload wins over inherited environment variables, Grok
  bindings are recovered from all supported aliases after a hook reload, and
  an unbound native session reports missing state instead of reading another
  host's data. Metrics and correction persistence never bypass validation
  when the store is unavailable: the write gate still judges the code.
- The session context is resolved in one Python process instead of several
  helper processes per hook.
- Host facts live in `hooks/host-capabilities.json` only. The gate exporter
  (`ci/host_hooks.py`) reads each host's `gate_file` and `gate_export` row
  (timeout, native environment names, tool aliases, conditional handlers,
  data directory) and derives the events a host does not fire from its
  `events_loaded`. A test fails when a host name, host environment name or
  host tool name is typed in the exporter again.
- `craftsman-ci export --target codex-hooks` is refused and writes nothing.
  Codex runs the plugin's `hooks/hooks.json` natively once trusted and reads
  user or project hooks only from `hooks.json` or `config.toml` next to a
  config layer ([Codex hooks](https://developers.openai.com/codex/hooks)),
  never from `.codex/hooks/*.json`: the file this target wrote was read by
  nothing.
- `bin/craftsman-grok-install` reads `grok plugin list --json` to know
  whether this checkout is already installed, instead of matching the
  wording of an install error, and prints the checkout's origin and commit
  before trusting it.

### Fixed

- Grok's default hook timeout is 5 seconds and fail-open. The Grok export
  alone sets `timeout: 15` on every handler. `hooks/hooks.json` stays
  without a timeout, so Claude Code and Codex keep their 600 second default.
  The export sets each host's own root and data variables (`GROK_PLUGIN_*`
  or `PLUGIN_*`) and still sets `CLAUDE_PLUGIN_*`, which the engine scripts
  read on every host. A Codex gate does not carry `GROK_*`. The gate file
  is replaced atomically (`mkstemp` in the same directory, then `os.replace`),
  keeping the existing mode.
- Each generated gate names the install that wrote it. The healthcheck is
  ok when the marker matches, and names `craftsman-ci export --target
  <host>-hooks` when the same install is behind. A 4.11.0 gate with no
  marker is a warning, and SessionStart adopts it, when its
  `CLAUDE_PLUGIN_ROOT` is this install. Any other root is an error that
  names both paths and the export command, and the file is left untouched.
  The export, the healthcheck and the refresh share one relative path,
  `.<host>/hooks/craftsman.json`. `craftsman-grok-install` still exports
  the gate when the plugin is already installed, and prints the installer's
  own output on success.
- Session lifecycle stores are isolated per native session: start, write,
  verify, failure, compact and end read and write the same store, and a
  parent session's sentinel is left intact (#103).
- Pre-write caches are scoped to the bound session. A cache filled for one
  store could answer for another after the store changed between two
  `pack_loader_init` calls.
- Grok config protection covers the host's own hook configuration, so the
  model cannot relax the gate through an edit.
- Hermes exported skills expand the native helper paths.
- Hook libraries import their siblings under the Python 3.9 floor.
- The Linux latency ceilings in `tests/perf/test-hook-latency.sh` were inside
  the spread of one commit on `ubuntu-latest`. They are now 1.35x the quiet
  reading and at least 1.15x the fast one, still under twice the quiet
  reading, so a 50 percent regression still fails.

- `/craftsman:healthcheck` no longer warns about the write gate on every
  Claude Code session. The row warns only where the host's capability row
  records a trust step (Codex: review the handlers in `/hooks`), and is ok
  where plugin hooks run on install.

### Security

- Test evidence is granted from shell grammar, not from text separators.
  `hooks/lib/command_grammar.py` lexes the command with `shlex`, so a quoted
  or escaped runner (`printf '%s\n' 'hello; ./run-tests.sh --quick'`) no
  longer sets `verified`, which gates a push. Runners after `&&`, by path,
  and through `python -m` or `npx` stay qualified.
- Redirections are part of the command, not separators. Before this release,
  `pytest -q 2>&1` lexed as `2>`, `&`, `1`, so a failing run kept the
  evidence green; `&>`, `>/dev/null 2>&1` had the same hole, and `|&` read as
  one word hid a pipe. `<` and `>` are now lexer punctuation, `|&` is a pipe,
  and a command sent to the background (`pytest -q &`) grants and revokes
  nothing, since its status is the shell's.
- A runner fed by a pipe (`echo n | ./run-tests.sh`) no longer grants the
  evidence: it ran on input the model chose. A failure there still revokes.
- The Grok semantic review runs with the read-only allowlist of Grok's
  headless guide (`--tools read_file,grep,list_dir`). The previous denylist
  named the shell tool `run_terminal_cmd` while hook payloads name it
  `run_terminal_command`; an allowlist with a wrong name fails closed.
- Config protection judges the file a write REACHES, whatever its spelling.
  A bare relative path, `//`, `/./`, an inner `..`, a symlinked parent
  directory and a case change (`.Claude/Settings.json`, `PHPStan.neon`, an
  upper-cased plugin path) all reached a protected file with exit 0 on
  Claude Code and Grok. Each path is now joined to the payload's `cwd`,
  resolved physically, and classified case-insensitively.
- Under `bypassPermissions` the gate's own configuration (`.craft-config.yml`,
  `.craft-rules.yml`, `.craftsman-baseline.json`) is denied instead of
  asked: in that mode an ask proceeds without the user seeing it, and one
  write of the global config could set `hooks.disabled` for every later
  session. In the default mode it is still put to the user. If you run
  `/craftsman:setup` in bypass mode, edit the file yourself or approve it
  outside bypass mode.
- The plugin's own data is protected like its code: registry caches, session
  state, session bindings and the `~/.claude/craftsman-*` bridges. A forged
  registry cache had turned a denied `phpstan.neon` into an allowed one. A
  shell command can still write there (see SECURITY.md).
- A registry that cannot be built refuses the write instead of judging it
  against an empty list of protected configs; an unwritable cache directory
  with no earlier cache compiles a private copy first.
- A skill's `set-verified` is refused after a failing test run, until a
  passing run clears it: the evidence a failure revoked can no longer be
  restored by asking.
- Session bindings (`~/.<host>/craftsman/sessions/*.json`) are swept after 7
  days with the other session files; nothing removed them before.
- A session started from another host's shell carries both hosts' ids;
  skills now resolve the innermost one (the most recent binding) instead of
  whichever host a fixed order named first.
- A gate is never written through a symlink: a symlinked gate file or gate
  directory is refused and its target left untouched. A first write honours
  the umask (0644 under 022) instead of the 0600 of a temporary file.
- `SECURITY.md` gains "Host limits that weaken the gate": Grok's fail-open
  hook timeout, Codex's trust step, and shell-written files.

### Fixed (test suite)

- A test whose `cd` fails inside the plugin repository now stops, and no test
  may run a git write there (`tests/lib/test-helpers.sh`). With `/tmp`
  unwritable, `tests/core/test-hostile-repo.sh` fell back to the repository
  and committed its fixtures on the current branch. Its work directory now
  comes from `mktemp` under `$TMPDIR`.

### Documentation

- README and README.fr rewritten for adoption: one install block per host
  (Claude Code, Codex, Grok, Hermes), a "first ten minutes" path that
  provokes a refusal on purpose, and a host support table read from
  `hooks/host-capabilities.json`. The Codex and Grok badges read their
  qualified version from that matrix, so they cannot drift from it.
- New `docs/guides/codex-quickstart.md` and `docs/guides/grok-quickstart.md`
  (install, verify, limits, uninstall), on the model of the Hermes one.
- Every command now has a worked example: `agent-design`, `ci`, `loop`,
  `mlops`, `rag`, `scaffold` and `spec` had none. `COMMANDS-QUICK-REF.md`
  says who starts each command and links its example.
- `tests/core/test-command-docs.sh` fails when a skill has no example, when a
  document names a command that does not exist, when the quick reference
  misses a command or its example, when the README's invocation split
  disagrees with the skills' frontmatter, and when a host that runs no plugin
  hook lacks its gate command in either README.

## [4.11.0] - 2026-09-20

### Changed

- The verification evidence is revoked whenever a failing command ENDS on a
  test runner, not only when the runner is the whole command. A session that
  ran `echo 1 > pytest.rc && ./bin/pytest -q`, saw it exit 1 on a red suite,
  and kept `verified` true was measured on 2026-09-20; `verified` gates a
  push, so doubt revokes it. The session is still woken with "REGRESSED" only
  when the failure can be attributed to the runner alone; a compound failure
  revokes quietly and says how to grant the evidence again. If your habit is
  to chain a command before your test runner, expect to re-run the runner on
  its own to restore the evidence.

### Added

- Host adapters, one core (ADR-0029, campaign of 2026-09-15). The write gates
  read a Codex `apply_patch` (V4A, multi-file, moves, `@@` anchors, End of
  File) before it lands and refuse the gate's own configuration with `deny`
  where the host cannot `ask`; test runs are decoded per host from the shapes
  the hosts actually send (`hooks/lib/tool_result.py`), and a host whose shell
  output carries no exit code grants and revokes nothing; every hook names
  its session from its payload (`session_files_bind`); the doctrine export
  owns one delimited block of `AGENTS.md`; pack skills ship as regular
  files and learned skills may land in `.agents/skills`; agents export as
  Codex roles (`craftsman-ci export --target codex-agents`); the challenge
  skill collects its context with `craftsman-context review`; the semantic
  review has a backend port (`claude-cli`, `codex-cli`, `none`) and each run
  row names its backend; a per-host event matrix
  (`hooks/host-capabilities.json`) and a host row in the healthcheck say
  what each host loads and observes; a Copilot adapter honours the
  documented contract, surfaces still to qualify; a fresh install from the
  built archive is tested; every handler carries a `statusMessage`.
  Fixtures under `tests/fixtures/hosts/` are captured from the real CLIs with
  their provenance (`tests/fixtures/hosts/PROVENANCE.md`), which also records
  what each host was seen NOT to do.

- Codex qualified by Codex (2026-09-20): a Codex session installed this
  branch natively (`codex plugin marketplace add`, which reads the Claude
  marketplace manifest, then `codex plugin add`) and reported what it found.
  Four defects fixed, each with a witness seen red first. `model` without
  `prompt_id` names Codex and a string transcript path no longer names Claude
  Code: run through its app server, Codex 0.154.0 sends a REAL transcript
  path where a project hook of the same version sent null, so that session
  called itself claude-code and wrote Claude Code's bridge. A shell with
  `CODEX_SESSION_ID` or `CODEX_THREAD_ID` names Codex, so
  `craftsman-healthcheck` no longer reports "unknown host" about its own
  host, and the session-bridge row is read per host instead of judging every
  host by `~/.claude`. The rules store honours `TMPDIR` and the plugin data
  directory before `/tmp`, which a sandboxed Codex could not write, turning
  `mktemp: mkdtemp failed` into the refusal the model read. The Codex row of
  the capability matrix records twelve event kinds (Interrupt included), that
  installing and enabling a plugin does not trust its hooks, and that a
  background hook cannot force a continuation there.
  Two limits are now stated rather than implied (`docs/reference/hooks.md`,
  README): the gate judges the host's write TOOLS, so a file written by a
  shell command the model runs is caught by CI and the pre-push gate, not
  before disk; and async delivery is the host's, which Codex does not offer.

- A host's hooks file is generated from the manifest, never typed twice:
  `craftsman-ci export --target grok-hooks` (and `codex-hooks`) writes the
  handlers with `${CLAUDE_PLUGIN_ROOT}` expanded and carried in each
  handler's environment, the events that host does not fire dropped, and the
  conditional handlers that are Claude Code's dropped. Grok needs it because
  it discovers a plugin's `hooks/hooks.json` and runs none of it; the
  generated file was replayed on the real CLI and gives the same refusals.
  `/craftsman:healthcheck` gained an `agent-roles` row: on Codex it counts
  the craftsman roles in that host's home and names the export command when
  there are none, since installing the plugin does not write them and,
  written, all twelve are offered to spawn_agent. README documents the native
  install on both hosts, including the steps installing does not perform
  (trusting the hooks, exporting the roles) and what each host does not
  offer.

- Grok 1.0.30 as a host, measured (audit of 2026-09-15): the write gates
  judge its `write` and `search_replace` tools (they exited 0 in silence on
  the captured envelope), `host_detect` names `grok` from the envelope
  (`workspaceRoot` and a lowercase `hookEventName`; it was read as Copilot
  because both carry a `timestamp`) and from `GROK_SESSION_ID`, the
  capability matrix has a `grok` row and the healthcheck describes any host
  from that row instead of a case per host, and `run_terminal_command`
  results carry `exit_code`, so the verification loop is live there. The
  mirror now holds one table of host tool names to a kind of write
  (`WRITE_TOOL_KINDS`), and the pre-write gate no longer branches on a tool
  name. What Grok does NOT do is recorded too: it discovers a plugin's
  `hooks/hooks.json` and loads none of its handlers (headless, project plugin
  enabled; `tests/fixtures/hosts/PROVENANCE.md`), so on Grok the engine runs
  only from a project or global hooks file, and "compatible Grok" is not
  claimed.

- Hermes: a `git push` between two conclusions waits for the conclusion
  gate. `adapters/hermes/pre-tool-call.sh` now reads `terminal` and refuses a
  push (and a commit under `strict`) unless `pre-verify.sh`'s last verdict is
  a pass on the tree that would be published; the verdict is recorded with
  that tree (`terminal_gate.py`, `<git-dir>/craftsman-verdict`), so a pass on
  one tree does not authorise another, and with no verdict at all the push
  waits. The matcher becomes `^(terminal|write_file|patch)$`.
  `tests/adapters/test-hermes-terminal-gate.sh` covers no verdict, a refused
  turn, a pass, a different tree, a pipeline, `git -C`, and the two
  strictness levels; every refusal was seen red before the branch existed.

### Fixed

- The engine holds no list of languages, as CLAUDE.md has said since the
  language registry: the `FileChanged` matcher carried a glob the event does
  not support (`*.php|*.ts|*.tsx`, so the hook never fired; it now watches
  the common source roots and the registry decides the language), the
  session banner found only `composer.json` and `package.json` (it now reads
  every pack's `entry_markers` and compares pack names), the codemap and the
  write mirror kept their own extension and marker lists (they read the
  registry), the metrics extractor took a language name in place of the
  declared `metrics_dialect` (it takes a dialect only, and the symfony pack
  declares `php-like`, which is what it always received), the engine kept
  the one list of rule ids it says it must not hold (`relaxed_in_tests:
  true` is declared on the rule, compiled as the registry's seventh column,
  and asked through `rule_relaxed_in_tests`), and the PHP namespace reader
  and the Python AST checker lived in `hooks/lib` (each is in its pack).
  `tests/core/test-no-language-literals.sh` scans `hooks/` and `ci/` and
  fails on any language name or extension outside a comment: fourteen hits
  before, zero after, two of them kept on an explicit allowlist with a
  backlog line each.
- A baseline row had two owners with two cadences: the structural mark
  tightened on every green pass, the rule counts were written once by
  `craftsman-ci baseline` and never moved. Debt that was paid kept its
  count, so the same debt coming back was reported as inherited on the very
  write the ratchet refused as a regression. A green pass now tightens the
  rule counts to what it observed (`rule_baseline.py tighten`), and a
  `git mv` keeps the file's mark instead of photographing the renamed path
  at whatever state the first write left it in.
- Five session-state keys were read and written by nothing: `design_used`
  (the design-pass exemption in the bias detector never fired; a
  `/craftsman:design` prompt now sets it), `writes_count` (the
  TaskCompleted evidence gate saw zero writes; it counts the session-writes
  file), and `agent_invocations`, `team_type`, `completed_tasks`
  (`sessions.agents_spawned` held `[]` on every row; it carries the agent
  types the subagent gate records). The README rows saying the plugin
  blocks a design decision now say it warns, which is what it does.
- `ci/craftsman-ci.sh` exited 0 on a checkout missing `rules-engine.sh`,
  `pack-loader.sh` or `precedence.sh`: it scanned nothing and reported
  clean. The four libraries the gate is made of now load through one
  function that exits 2 naming the missing file; the standalone severity
  table and config parser, reachable only in that state, are gone.
- Five published claims the code contradicted: the Level 2/3 budget
  (15s per file, 30s per project, not `<2s`), `pre-push-verify.sh` warns and
  does not gate, Levels 2 and 3 are off until `trust_project_tools`, all
  eighteen `CRAFTSMAN_*` switches are named in SECURITY.md, and the rules
  table in `docs/ci-integration.md` (13 of 66) is replaced by the export
  command that prints the live list. `tests/core/test-doc-claims.sh` reads
  the code first and the document second.
- `plugin.yaml`, the Hermes manifest at the repository root, is now the fifth
  file `scripts/bump-version.sh` tracks, so `--check` and `release-guard.sh`
  refuse a release that leaves it behind. It was off the list, and 4.9.0 and
  4.10.x shipped with `hermes plugins` reporting 4.8.1. The manifest is at
  4.10.3 again and `tests/meta/test-release.sh` carries the drift fixture.

## [4.10.3] - 2026-09-14

A security patch and the tail of the whole-plugin review. On a machine
without PyYAML (the macOS system python, the CI runners) `never_ignorable`
compiled as `no`, so an ignore marker silenced a hardcoded secret on the
hook, the pipeline and the Hermes write gate alike; the compiler now reads
the YAML boolean whichever reader produced it. With it: unknown capability
keys refused at compile time, the ratchet inert without a mark and anchored
on the file, the dogfood test walking every shipped script through the
rules engine, and CI on `main` green again.

### Fixed

- **`never_ignorable` held only on machines with PyYAML.** The registry
  compiler compared the manifest value to the boolean `True`; the fallback
  reader, the only one on a machine without PyYAML (the macOS system
  python, the CI runners), hands the string `true`, so SEC001, SEC002 and
  SEC003 compiled as ignorable there and an ignore marker silenced a
  secret on the hook, the pipeline and the Hermes write gate alike. The
  parity suite was red in CI for six merges while green on a laptop with
  PyYAML installed. The compiler now reads the YAML boolean whichever
  reader produced it, and `tests/ci/test-rule-registry.sh` compiles the
  core manifest with an import shim that removes PyYAML and asserts the
  sixth column both ways. Seen red without the shim.

- **CI on `main` is green again.** Besides the PyYAML defect above, the
  dogfood merge left five files above their ratchet mark (`update` refuses
  a growth; the marks are re-taken with a reason), and the Darwin
  pre-write latency ceiling of 3.5x, set from one laptop when the gate
  moved to the mirror, sat inside the macOS runner's noise (2.79x to 3.73x
  on the same code). It is 5.0x, 1.35x over the worst reading and under
  twice the fastest, the rule the file states.

- **The dogfood test walks every shipped script and judges it as a user's
  file.** `tests/core/test-dogfood.sh` walked `hooks/`, `ci/`, `adapters/`,
  `scripts/` and the packs' `hooks/`, and counted a finding as blocking
  from its own list of advisory rules, a third copy of what the manifests
  declare. It now resolves each finding through `rules_severity_for_file`,
  honours a `craftsman-ignore` marker unless the rule is `never_ignorable`,
  and walks `.github/scripts`, the packs' `scripts/`, `static-analysis/`
  and `knowledge/canonical/`, and the root scripts as well; a shipped
  `.sh` or `.py` outside that scope fails the test. The widening surfaced
  seven functions over the structure thresholds in the Go and Rust packs
  and the GitHub adapter (SH002, PY002, one PY001); each is split into
  named helpers rather than marked. Seen red on a 30-line function added
  to a newly walked directory.

- **The ratchet is inert until a project opts in, and anchored on the
  file.** `ratchet.py check` on a file with no mark anywhere created a
  baseline next to the file; the hooks hid that behind a gate on
  `$PWD/.craftsman-baseline.json`, which was the other defect: the rule
  baseline walks up from the file, the ratchet was anchored on the shell's
  directory, so a hook fired from `src/` of a marked project skipped the
  ratchet entirely (architecture review, MUST-FIX). `check` and `update`
  now do nothing where no mark exists, and both front-ends gate on the mark
  above the file (`rule_baseline_marked`), the same anchor the rule
  baseline uses. Seen red both ways.

- **`test-legacy-command.sh` asks the consumer.** The routing assertion
  sourced three libraries into the suite's own shell and went red once in
  thirteen full runs with an empty detail; it now reads the table from
  `hooks/session-start.sh`, the process that injects it, and keeps the
  output on failure.

- **A capability key the engine does not read is refused at compile time.**
  `lang_registry.py` skipped unknown keys silently, so a pack could declare
  `fake_cap: [x]` under `languages:` and every suite stayed green while
  CLAUDE.md claimed the opposite (architecture review); a typo in
  `extensions` would have been a language that validates nothing. The
  compiler now refuses the entry by name, listing the known keys, and
  `tests/core/test-lang-registry.sh` asserts the refusal.

### Changed

- **Five ADRs amended to what shipped** (architecture review): ADR-0025
  (no strictness wiring on the ratchet, loosening through `init --reason`,
  no `--repair`, no duplication metric, the row schema), ADR-0017 (pack
  `commands/` directories survive and are symlinked), ADR-0020 (`scoped`
  has a writer since #73; the global promotion tier is named), ADR-0028
  (the forking set is empty), ADR-0029 (`inject` on Hermes is trends only).

## [4.10.2] - 2026-09-14

The rest of the whole-plugin review's blocking findings, every one seen red
first and verified on the real consumer where there is one: the Haiku
verifier no longer grades itself, a secret is never ignorable, an Edit is
judged before it lands, a gate that cannot run refuses, session state is one
file per session, the pre-write gate judges through the packs on a mirror
instead of a fork of them, one global configuration layer for every
front-end and none for a gate, and the Hermes conclusion gate finds its own
files whether git lists them or not.

### Fixed

- **Hermes: a gate file hidden from git is still the gate's own, and
  committed work is scanned without a remote.** `echo .craft-rules.yml >>
  .git/info/exclude` took the file out of the turn's scope, `GATE_TOUCHED`
  was never set, the engine read the hidden file anyway and the rule went to
  `ignore` (guardrail review, H4). The gate's own names are looked up by
  name now, ignored or untracked or modified. And with no remote, no
  upstream and no `CRAFTSMAN_DIFF_BASE`, the branch point did not resolve
  and the committed diff was skipped, so a violation the agent had already
  committed was never scanned (H6): the root commit is the base of last
  resort. Seen red on both.

### Changed

- **One global configuration layer, read by the hooks and CI alike, and by
  no gate.** The pipeline read `$HOME/.craft-config.yml` while the hooks
  read `~/.claude/.craft-config.yml`, the documented location: a global
  `PHP002: warn` applied at the keyboard and not in CI (architecture
  review, BLOCKING 3). `config_global_dir` is the one answer. The Hermes
  adapters set `CRAFTSMAN_GLOBAL_CONFIG_DIR` to nothing: a layer the same
  uid can write outside the gated turn must not shape a gate's verdict
  (`strictness: relaxed` in the bot's home degraded SEC001, guardrail
  review H5b). Parity case on the three front-ends.

- **The pre-write gate judges through the packs, on a mirror.** Its
  detectors were a fork of the pack validators, written for the content in
  hand: `App` hardcoded where `packs/symfony` reads composer.json's psr-4
  root, path-only where the pack is path-or-namespace, PHP001 only on a
  file declaring a class (architecture review, BLOCKING 2). Measured: an
  `Acme\` project passed pre-write and was refused post-write on the same
  file. The would-be content is now laid out under a mirror of its workspace
  (`hooks/lib/write_mirror.py`, moved from the Hermes adapter and shared
  with its write gate) with the rule files, the namespace roots and the
  baseline mark the engine reads for it, and the same pack validators
  post-write and CI run are run on the mirror. One set of detectors. The
  pre-write latency ceiling is raised on purpose (2.5x to 3.5x on Darwin,
  7.3x to 9.0x on Linux; this laptop 1.91x to 2.64x): 150ms for parity.

### Fixed

- **Session state is one file per session.** One flat `session-state.json`
  for the whole machine meant a session's SessionEnd deleted another's
  pending findings (its next fix recorded nothing), one project's cross-file
  patterns surfaced in another ("PHP001 found in 3 files" with one file
  local), and `verified` set by any project satisfied `pre-push-verify` in
  every other. Reproduced by the learning-loop review with two repositories.
  Every hook and the `set-verified` skill path now resolve
  `session-state-<id>.json` (and the start marker, the write and violation
  tallies) from `CLAUDE_CODE_SESSION_ID`, which Claude Code sets in hook and
  Bash tool subprocesses alike, through one resolver
  (`hooks/lib/session-files.sh`); SessionEnd deletes only its own files, and
  SessionStart sweeps files of sessions that ended without one. With no id
  the shared path is used, unchanged. Seen red on both leaks.

- **One finding, one verdict, also for rules that fire once per line.**
  TS001 and PHP003 report every offending line, and the pending set kept
  each occurrence: two `any` on two lines, one fix, two `fixed` rows, and
  every count built on `corrections` (instinct occurrences, acceptance)
  inflated by the line count. The pending set now holds each rule once.

- **The `/craftsman:metrics` wrapper hashes the project the hooks hash.**
  `~/.claude/craftsman-instincts.sh` and `craftsman-codemap.sh` hashed
  `$PWD`; the hooks hash the git toplevel's physical path. From a
  subdirectory, or through a symlinked path, the skill answered "no
  instincts" while SessionStart announced candidates, and `approve` could
  not find the id. Both wrappers resolve the hash through
  `metrics_project_hash`.

- **An Edit is refused before it lands, like a Write.** `pre-write-check.sh`
  read `.tool_input.content` only, which an Edit does not carry, so the
  same layer violation that Write refused went through untouched as an
  `old_string`/`new_string` pair (guardrail review, E2 against E1). The gate
  now judges the file as it WOULD be: the current content with the edit
  applied, or what the edit adds when its anchor is absent, never nothing.
  The Write path is unchanged and pays no interpreter start.

- **A gate that cannot run refuses the write.** Both PreToolUse hooks
  trapped their own crash into `exit 0`, and the write landed with a
  `WARNING` nobody reads: the fail-open ADR-0029 forbids and the Hermes
  adapter already refused. They now exit 2 with the line and a retry advice.
  Malformed input is not a crash: it names no file and passes as before.
  Claude Code's own limit stays and is written where it applies: a hook
  that times out does not block the call.

- **A secret cannot be silenced with a marker, on any front-end.**
  `// craftsman-ignore: SEC001` on the line made a hardcoded secret pass the
  hook, the pipeline and the Hermes write gate whose README said "No escape
  is offered for a secret" (guardrail review). The baseline already refused
  to hold `SEC*`; the marker was the same class of escape, honoured by three
  readers. `rules/core.yml` now declares `SEC001`, `SEC002` and `SEC003`
  `never_ignorable: true`, `rule_registry.py` compiles it into the registry,
  and every marker reader asks `rule_never_ignorable` before honouring one.
  The registry cache is rebuilt when the compiler changes, not only when a
  manifest does. Parity case on the three front-ends, seen red with the
  manifest key removed.

- **The Haiku verifier no longer grades itself.** Any reply that was not the
  findings token was read as CLEAN: a rate-limit message, a refusal, an
  empty body, a truncated answer, a sentence with the word in it. The run went
  into `haiku_runs` as `clean` and `haiku_close_resolved` marked every earlier
  finding on the file "fixed" with the file unchanged, so the Haiku fixed rate
  that `/craftsman:metrics` uses to recommend `agent_hooks: false` was fed by
  the model's variance and its outages. Reproduced by two reviewers with a
  stubbed `claude`. Two locks now: only the exact token `CLEAN` is a clean
  verdict, anything else is recorded `unavailable` and closes nothing; and a
  CLEAN closes a finding only when the file's content changed since the run
  that raised it (`haiku_runs.content_hash`, migrated in place). Seen red both
  ways, five reply shapes.

## [4.10.1] - 2026-09-13

The two features that were in review when 4.10.0 was tagged, one hook wiring
defect, and the documentation pass the claims audit asked for: every count,
price, model and path the docs state was re-measured against the code
(agents, ADRs, skills the model may start, hook latency, analyser budgets,
pricing per model, the GitLab artifact shape, a lesson describing a feature
removed in ADR-0024).

### Fixed

- **`pre-push-verify.sh` ran on every Bash call.** `hooks.json` carried
  `"if": "Bash(git push*)"` beside `matcher`, and Claude Code reads `if` on
  the handler only (2.1.270 accepts `matcher` and `hooks` at that level and
  logs `unknown key "if" in hooks.PreToolUse[1] ignored`). The hook's own
  `grep "git push"` kept the behaviour right; the filter that avoids the
  spawn did nothing. Moved onto the handler; `tests/core/test-hooks.sh` and
  the CI schema job refuse any other key at matcher level.

### Added

- **A finding can be judged right or wrong, and each rule's acceptance is
  reported (#44).** `/craftsman:metrics` reports acceptance per rule,
  fixed / (fixed + ignored), proposes a relaxation under the threshold, and
  names the share of blocking findings that never got an outcome. A verdict
  is about a finding, not an outcome, so it lives in its own `verdicts`
  table with two human writers: the reason spelled out in the suppression at
  the moment of the decision (`craftsman-ignore: RULE (wrong: why)` or
  `(debt: why)`, transcribed by the hook), and `metrics_record_verdict`
  from the review after the fact, which refuses a file that does not exist.
  No path writes a verdict the developer did not spell out. Found necessary
  by the learning-loop review: an acceptance rate alone measures tolerance,
  not correctness.

- **Hermes: the write-time promise, opt-in (#21).** The gate on Hermes
  refuses the conclusion by default, and the main README now says so plainly.
  `write_gate: on` registers `pre_tool_call` (`adapters/hermes/pre-tool-call.sh`
  and `write_gate_place.py`) for `write_file` and `patch` only, judging the
  content as the file would be on SEC001 (a hardcoded secret, the one cost
  waiting does not bound) and LAYER001 (outside test paths) and nothing else;
  every other rule still waits for the conclusion, with the skill that fixes
  it. Not SEC002 and SEC003, though the issue first named them: both are
  line-local regexes without a notion of a sanitizer, measured firing on the
  documented mitigations (`escapeshellarg`, a DQL string with a bound
  parameter), and telling those apart is taint analysis, which is what
  Level 2 supersedes the regex with at the conclusion and which no write-time
  budget can afford. Two reviewers measured the first version against the Hermes
  source and it held only through the plugin: the shell wire carries the
  tool arguments as `tool_input`, not `args`, so Path 1 judged nothing; no
  cwd reaches a plugin hook and the shell hook's is the gateway process's,
  so a session's first turn was judged from `/`; a fuzzy or V4A patch passed
  unjudged; `.craft-rules.yml` could be written through the very hook. Both
  argument keys are read, the workspace is the written path's own with
  every directory `.craft-rules.yml` on the way in the mirror (the parity
  suite carries this gate as a fourth column), the plugin asks Hermes's own
  `get_session_cwd` for the task's directory and a relative path it cannot
  anchor is refused rather than guessed, a patch is judged on what it adds
  when its text is not in the file, a V4A patch is refused as unread with the
  form to use, and the gate refuses its own configuration the way
  `pre-verify.sh` does. Its failure refuses the write without needing
  python3, exit 2, and says whether to retry (a verdict that failed on this
  file) or not (infrastructure missing on every write). The write gate's
  budget (`write_gate_seconds`, 20 by default) sits under Hermes's 30s
  callback cap; Path 1 gets the shell-hook declaration with a timeout above
  the script's own bound.


## [4.10.0] - 2026-09-13

Twenty-nine pull requests since 4.9.0. The first half closed every open
issue (#35 to #50: packs validate their files whatever the stack says, the
advisory default is declared once in the manifest, one brace walk for every
brace-delimited pack, the routing table says which commands the model can
call, `--changed-only` in CI, per-environment latency ceilings, the ratchet
re-taken once). The second half came out of a whole-plugin review by four
reviewers crossed with the maintainer's knowledge base on guardrails, evals
and production feedback loops; every finding below carries the measurement
that found it, and every fix was seen red first.

The one to read if you read one: **every Haiku verification used to end the
real session** (1460 of 1599 sessions in 30 days had no write; they were
verifiers). The correction loop was measuring its own verifier. Fixed, and
proven on the real consumer.

### Fixed

- **The pre-write gate resolves severity through the rules engine, like
  every other front-end.** `pre-write-check.sh` decided block-or-warn
  through `config_should_block`, config.sh's strictness table plus a
  hand-kept advisory list (`WARN*|PHP005`), and never asked
  `rules_severity_for_file`. Measured by the architecture review: the same
  file, the same rule and the same `.craft-rules.yml` demoting LAYER001 gave
  "BLOCKED" before the write, nothing after it, and nothing in CI: two
  verdicts inside one front-end, invisible to the parity suite because it
  ran the relaxation case through post-write only. The gate now runs
  `rules_init` and resolves each finding per file: `ignore` leaves the list,
  `block` refuses the write, `warn` reports and lets it through, and the
  strict_types auto-fix applies only where PHP001 would have blocked.
  `config_should_block` and its advisory list are gone (the second one the
  engine was not supposed to have, #37); the parity suite runs the demotion
  case through pre-write and CI.
- **The gated party no longer reconfigures the gate.** Measured by the
  guardrail review: a Write to `.craft-rules.yml`, `.craft-config.yml`,
  `.craftsman-baseline.json`, `.claude/settings.json` or the installed
  plugin's own `rules-engine.sh` passed `config-protection.sh` with exit 0,
  and `strictness: relaxed` in the first two disarmed pre-write and
  post-write in the same session; the block message even named the
  environment switch that turns the hook off. The hook now answers by kind:
  tool configs denied as before; the gate's own `.craft-*` files handed to
  the user through `permissionDecision: "ask"` (scoping a rule is the
  user's decision by design, and `/craftsman:setup` goes through the same
  prompt; in bypass mode the docs say "ask" proceeds, and that limit is
  written where it applies); Claude Code's settings files and anything
  under the installed plugin denied. The switch is no longer offered to the
  model.

- **An explicit strictness option outranks the global file.** `rules_init`
  applied `CLAUDE_PLUGIN_OPTION_strictness` first and parsed
  `~/.claude/.craft-config.yml` after it, so `strictness: relaxed` in the
  global file overrode an explicit `strict` option and disarmed post-write
  (guardrail review, E9ter). The engine now resolves project file, then
  option, then global file, the order `config.sh` already used.


- **`agent_hooks: false` (and every other plugin option) never reached a
  hook.** Claude Code exports an option as `CLAUDE_PLUGIN_OPTION_<KEY>` with
  the key UPPERCASED; every reader in `hooks/`, `hooks/lib/config.sh`,
  `rules-engine.sh` and `ci/craftsman-ci.sh` read the lowercase spelling, and
  the suites set the lowercase spelling themselves, so the guard had never
  met its consumer. Found by the claims audit, verified in the 2.1.270 binary
  (`.toUpperCase()` before the prefix). Every reader now takes the exported
  spelling first and the lowercase one second; the tests set the exported
  one. The README's "turn it off with `agent_hooks: false`" is true from
  this release, not before.

- **An approved instinct was written where Claude Code never looks.**
  `instincts.py approve` wrote `.claude/skills/craftsman-learned/learned-<rule>/SKILL.md`,
  one level below the only depth a project skill is loaded from
  (`.claude/skills/<name>/SKILL.md`); measured with `claude -p --debug`, two
  project skills on disk at the two depths loaded as `project: 1`. Every
  approval since 4.0.0 produced a file the model never saw, and the test
  checked that the file existed rather than that the consumer read it. Found
  by two reviewers independently. `approve` now writes to
  `.claude/skills/learned-<rule>/`, refuses any other depth by name, and
  SessionStart names the files left at the old depth with the `mv` to make.
  ADR-0020 amended.

- **Every Haiku verification ended the real session.** `haiku-verify.sh`
  runs `claude -p`, and that subprocess fires this plugin's SessionStart and
  SessionEnd hooks like any session: SessionStart restarted the real
  session's clock and deleted its write and violation counters, SessionEnd
  deleted `session-state.json`, with the pending findings the next write
  would have turned into a verdict, and inserted a zero-write `sessions`
  row. On a live database, 1460 of 1599 sessions in 30 days had no write
  at all, and 321 blocked writes produced 86 verdicts: the correction loop
  was measuring verifiers. Found by the learning-loop review. Both hooks now
  step aside under `CRAFTSMAN_HEADLESS_VERIFY`, the guard the verifier
  already sets, proven on the real consumer (a `claude -p` under the guard
  inserts no session). The verifier also passes
  `--settings '{"disableAllHooks": true}'`, which measured on 2.1.270
  silences the operator's own hooks in the subprocess and not plugin hooks,
  and is written up as exactly that.
- **A scoping decision is no longer recorded as a fix.** A rule gone from a
  write's blocking findings was recorded `fixed` whatever made it go: a
  directory `.craft-rules.yml` demoting it, or a baseline mark holding it,
  counted as a fix, and three such files made a candidate for a learned
  skill at 0.57. The developer had said "this rule is wrong here" and the
  loop proposed to teach it. `scoped` existed in the schema with no writer.
  The hook now resolves the rule's severity for the file before concluding:
  a demotion records `scoped` (with the resolved severity), a finding the
  baseline mark held on that write records `overridden`, and only a rule
  still blocking that is now gone records `fixed`. The instinct gate reads
  both as rejection (#45) and the acceptance report keeps both apart (#44).
  Found by the learning-loop review; seen red first through the real hook.


- **The instinct gate counts files, and the Level 1 loop records which file.**
  ADR-0020 says a candidate needs corrections "across files"; the extraction
  counted `corrections.file_pattern`, a directory glob, so
  `MIN_DISTINCT_FILES=3` was a count of DIRECTORIES and a rule fixed in twenty
  files of one directory counted as one. Measured on a real database: 23
  PHP001 fixes under a single glob, no candidate possible. It counts
  `corrections.file_path` now, the exact file, which only the semantic layer
  passed (`haiku-verify.sh`): `post-write-check.sh` and
  `precedence_note_superseded` pass it too, and a database whose `corrections`
  table predates that column is detected and counts its globs rather than
  raising into the silent zero `session-start.sh` would have read. Two test
  defects came with it: `tests/core/test-correction-learning.sh` ran the hook
  from the plugin's own directory, so every assertion measured the degraded
  `<outside-project>` bucket with no file, and nothing covered the exact file
  reaching the row at all.

- **The correction loop records one verdict per finding, not one per write
  (#68).** The pending verdict for a blocked file was keyed on its directory
  glob (`src/Domain/**/*.php`) and never cleared, so every later write to
  ANY file under the glob re-recorded the same `fixed` or `ignored`: on a
  production database PHP002 carried 106 `ignored` rows from one pattern
  against 56 blocking findings, 5 of 10 rules had more outcomes than
  findings, and outside a repository every file shared the single key
  `<outside-project>`. The key is the exact file now, and the pending set is
  replaced on every write with what that write still violates, empty
  included, so a verdict is recorded once and a settled file leaves nothing
  behind. A clean write with nothing pending pays no extra start. The
  cross-file pattern detection keeps its directory bucket and now counts
  files rather than globs. `tests/core/test-correction-learning.sh` asserts
  the rows through the real hook: a fix once, the same clean file again
  nothing, a clean neighbour under the same glob nothing, a
  `craftsman-ignore` once across two writes; and it isolates `HOME`, because
  `metrics_init` adopts the machine's legacy database into a fresh one and
  seeded 366 rows into what the suite counted as empty.

- **A language pack validates its files whatever stack the project
  declares (#35).** `packs/python`, `packs/react` and `packs/symfony` were
  gated by `compatibility.stack`, so a `.php` file in a `react` project, a
  `.py` file in a `symfony` one, came back clean: exit 0, nothing printed to
  say the pack was skipped. The three now declare `["*"]` like every other
  language pack, `hooks/pre-write-check.sh` keys its layer and strict_types
  checks on the file's language rather than on `config_php_enabled`, and
  those two helpers are gone with the "PHP rules: OFF" banner that read from
  them. The stack still selects the doctrine and the setup hints. BREAKING
  for a repository that relied on the stack to leave a language unvalidated:
  relax or ignore its rules in a `.craft-rules.yml` placed in that directory.
  `tests/packs/test-polyglot.sh` drives `craftsman-ci.sh` against each
  foreign-stack project, and proves it can fail by putting the old gate back
  in a copy of the plugin.

- **`docs/guides/model-tiering-explained.md` claimed aliases follow model
  releases.** They do not. The models overview states that every Claude model
  ID is a pinned snapshot, including the dateless ones from the 4.6 generation
  on, and that a dateless ID is its own snapshot rather than a pointer. So
  `claude-opus-5` will not become the successor to Opus 5 on its own, and
  moving a tier is an edit that belongs in a release. What an alias still buys,
  remappability and per-provider resolution, is unchanged and now stated
  without the false part. `hooks/lib/haiku-verify.sh` records why its pinned id
  is pinned, and that it carries the nearest retirement date in the lineup.

- **The structural ratchet counted control keywords inside strings and
  comments (#41).** `BRANCH_RE` matched `for`, `if` and `while` anywhere on a
  line, so `logger.info("retrying if the lock is free")` carried two decision
  points. RATCHET001 refuses a file whose complexity rose above its mark, which
  made rewording a log message able to fail a build. The other direction was
  worse: a reworded message could LOWER the number, `update` would write that
  as the new mark, and a real branch added later would fit under a budget
  nobody earned. Comments and string literals are blanked before the four
  structural metrics are measured, by the grammar each pack declares under a
  new `literal_syntax` capability (`hash`, `hash-triple`, `slash`,
  `slash-template`, `slash-raw`, `slash-double`, `both`), because one blanker
  cannot serve every language: `#` opens a comment in a shell and a private
  field in TypeScript, `&'a str` is a lifetime in Rust, a Go raw string has no
  escapes, and PHP has heredocs. The engine holds a table of grammars, never of
  extensions, and the compiler refuses a grammar it does not know. String
  delimiters are kept and only the content blanked, so `fan_out` still sees a
  quoted import. `ignores` reads the raw source, since a craftsman-ignore
  marker lives in a comment by definition.

  Every mark now carries the instrument that took it (`"instrument": 2`),
  because the two rulers disagree on untouched files and not in one
  direction: a mark from an older instrument is re-taken on the next touch,
  said on stderr, instead of failing a build for a measurement change. The
  committed baseline is re-taken whole with that reason. ADR-0025 records the
  decision. The span finder also recognises `export function` and
  `export default function`, which it never had; a TypeScript module's every
  function had been invisible to it.

- **Issue #46's premise does not survive the harness, and the mechanism it
  asked for is not shipped.** The issue said `post-write-check.sh` recorded
  phantom violations in plan mode. It was built, then two reviews ran Claude
  Code 2.1.269 with logging hooks: a Write refused in plan mode never reaches
  a PostToolUse hook at all, because PostToolUse runs after a tool call
  succeeds. The only PostToolUse Write seen with `permission_mode: plan` is a
  write that really happened (the plan file, or a session with bypass
  available, where the documentation says the edit runs), so a plan-mode
  guard on a PostToolUse hook can only ever skip the recording and the
  verification of a real write. The three-mode gate matrix in
  `tests/core/test-gate-independence.sh` covers all six modes now for both
  blocking hooks, and the reason no hook reads the field is written next to
  the guard that forbids it.

- **`SECURITY.md` said "19 scripts, 13 events" against 17 and 12 wired.** A
  reader auditing what runs on their machine counts the entries and finds a
  discrepancy they cannot explain, in the one document where that is least
  acceptable. `docs/reference/hooks.md` and `docs/getting-started/concepts.md`
  said 13 too. All three corrected, and `tests/core/test-hook-inventory.sh`
  counts what `hooks.json` wires (not files on disk: `hooks/design-panel.sh`
  is a skill helper no event runs) and fails when any document drifts from it.

### Added

- **A finding can be judged right or wrong, not only fixed or ignored (#44).**
  `corrections.action` records what the user DID, so every rate built on it
  measures tolerance: a rule suppressed 153 times may be wrong 153 times or
  right and inconvenient 153 times, and only the first is a rule to relax. A
  loop that records the outcome and never the ideal answer is a mirror of
  current behaviour. A verdict is about a finding, not about an outcome (the
  321 blocked writes with no outcome in a month, and every advisory finding,
  are exactly what a column on `corrections` could never judge), so it has a
  table of its own, `verdicts`, and two human writers: the reason spelled
  out in the suppression at the moment of the decision, `craftsman-ignore:
  PHP002 (wrong: Doctrine proxies subclass entities)` or `(debt: ...)`,
  transcribed by the hook as it records the outcome; and `/craftsman:metrics`
  after the fact, which refuses a file that does not exist rather than file
  a verdict under a typo. No path writes a verdict the developer did not
  spell out. The acceptance report prints the judged rate beside the
  accepted one wherever someone has ruled, says plainly that the rate is
  tolerance when nobody has, and reads a database from before the table as
  no verdicts, not as a crash. The first cut of this was a column on
  `corrections` written by `/craftsman:metrics` alone; the learning-loop
  review showed it could only ever judge findings that already had an
  outcome, three weeks after the context was gone.

- **`/craftsman:metrics` reports whether each rule earns its severity (#44).**
  The correction loop recorded whether a user fixed a finding or suppressed
  it, and nothing read the number back: on one real database PHP002 was
  fixed 2 times and ignored 153, a 98.7% rejection, still blocking every
  write. `hooks/lib/acceptance_report.py`, reached through
  `metrics_acceptance_report [days] [--threshold PCT] [--min-occurrences N]`,
  prints acceptance per rule (`fixed / (fixed + ignored)`, lowest first,
  HAIKU rows left to their own report), the rules proposed for relaxation
  under the threshold once enough outcomes exist, under the `rules:` key a
  `.craft-rules.yml` needs and with a note when one directory holds most of
  the rejections (a scope, not a relaxation: the one decision this
  repository recorded was of that kind), and the findings with no verdict in
  the window, blocking apart from advisory. Two things the review of this
  change measured on the real database and the report now states rather
  than hides: the hook records an outcome per WRITE under a directory glob,
  not once per finding, so a rule with more outcomes than blocking findings
  is being recounted and gets no proposal (PHP002 there: 106 `ignored` from
  one pattern against 56 blocking findings); and 99.5% of the silent volume
  was advisory, which the loop cannot observe by construction. A verdict is
  a `fixed` or `ignored` row in the window on both halves of the report; an
  `overridden` row or a fix from a year ago answers nothing. A script rather
  than rows for a model to add up, because it proposes relaxing a gate; the
  skill reports the proposals and leaves the decision to the user.
  `tests/core/test-acceptance-report.sh` asserts the values on a database
  whose arithmetic is known, each guard seen red.
- **The semantic layer records what it does.** `hooks/agent-ddd-verifier.sh`
  and `hooks/agent-final-review.sh` shell out to a headless Haiku subprocess on
  every Write/Edit and at every Stop, and recorded nothing at all: measured on
  this repository's own database, 19303 violations over five months and not one
  row from that layer. So "does Haiku catch what Level 1 misses" had no answer
  and could not have one, in a plugin whose doctrine is that a guardrail never
  seen red proves nothing.

  Each finding is now a `violations` row with `source='haiku'` and a bounded
  rule identifier (`HAIKU_LAYER`, `HAIKU_AGGREGATE`, `HAIKU_VALUE_OBJECT`,
  `HAIKU_GOD_CLASS`, `HAIKU_CONTROLLER`, `HAIKU_MISSING_TEST`, `HAIKU_OTHER`),
  filed under the file the finding names rather than the file the hook was
  handed. A new `haiku_runs` table holds the denominator: a run that found
  nothing, and a run that could not happen at all, are the other half of every
  rate, and cost per finding cannot be computed from findings alone.

  Both layers now record the exact project-relative path beside the directory
  pattern, in a new `file_path` column, because "did the other layer see THIS
  file" cannot be answered by a bucket that maps every `.php` in a directory to
  one glob. Rows written before that column exists are excluded from the
  comparison rather than counted as unseen, and the report says how many it
  could compare.

  The layer closes its own loop: when a later verification of the same file no
  longer reports a finding, that is recorded as a correction with
  `source='haiku'`. The existing correction learning loop cannot do this job,
  because it keys on the directory bucket and reads "absent from this write" as
  fixed, which would have marked a Haiku finding resolved on the next write to
  any neighbouring file.

  `/craftsman:metrics` reports three numbers through `metrics_haiku_report`:
  the share of Haiku findings Level 1 never saw on the same file, the Haiku
  fixed rate against Level 1's own, and Haiku seconds per accepted finding.
  With the decision that follows from them written down: below Level 1's fixed
  rate after 200 verdicts, `agent_hooks` should default to `false`. An `n/a` is
  an empty sample and never a reason to switch the layer off.

  Cost, measured against `main` on the same fixture with a stubbed CLI: +180ms
  on a run that produces a verdict, against a subprocess that takes seconds in
  production, and nothing at all when the layer steps aside (low effort, or no
  CLI installed), where it was +200ms for a row saying the run did not happen.


- **A rule baseline, so inherited debt reports without blocking.** The
  structural ratchet already answered "is this file worse than it was" for
  complexity and size; `craftsman-ci baseline` now answers it for rules.
  Measured on a real Symfony application, 400 files sampled: 98% have no
  `declare(strict_types=1)` and 88% are not `final`, so under the default
  `strict` the first edit to nearly every file was refused for code the user
  did not write, and the rational response was to relax every rule until the
  plugin enforced nothing.

  A recorded violation is **reported and not blocked**, with the reason said
  out loud in the message: a gate that hides the debt lies about the state of
  the file, and one that blocks on it cannot be used. A file with no recorded
  mark still blocks, and so does a rule that was not there before. The
  comparison is ordinal, so a second bare `except:` in a file marked with one
  still refuses the write; it is weaker for a rule that fires once per file
  whatever the file contains, and `tests/core/test-rule-baseline.sh` asserts
  that limit rather than hiding it.

- **`craftsman-ci --changed-only [--base REF]` (#50).** Measured on this
  repository: 83.2s for 197 files, 0.42s a file. A real Symfony application
  with 3119 PHP files under `src/` therefore paid roughly 22 minutes of CI per
  pull request and reported on the order of 3000 pre-existing findings on a
  one-file change, which is how a gate ends up on `allow_failure` within the
  week. The filter is on the input, never on the engine: a file in the diff
  (committed since the merge base, uncommitted, or untracked) is validated
  exactly as before, a file outside it is validated the next time it is
  touched, and a violation introduced in a changed file still fails the job.
  Paths narrow the set and never widen it. A base ref that cannot be resolved,
  or a repository with no merge base (a shallow clone), is an error and never a
  silent full scan. The four CI templates opt in on pull requests and keep the
  full scan on the default branch; each resolves the base from what its
  provider already exposes (`GITHUB_BASE_REF`,
  `CI_MERGE_REQUEST_TARGET_BRANCH_NAME`, `BITBUCKET_PR_DESTINATION_BRANCH`,
  `CHANGE_TARGET`). A run that matches no file says so and exits 0, in text and
  in the JSON report's new `scope` block.

### Added

- **Go pack (`packs/go/`).** Seven owned rules plus NEST001, LOC001, PARAM001
  and LAYER001, detected by the pack itself. GO001 refuses `panic()` outside
  `package main`, outside a `Must` prefixed constructor and outside test files;
  GO002 refuses `context.Context` in any position but the first; GO003, GO004,
  GO005 and GO006 warn on an exported symbol whose doc comment is missing or
  does not name it, an error dropped into `_`, `init()`, and an error return
  ignored outright. The pack loads on every stack (`stack: ["*"]`): dispatch is
  by extension, and filtering a language pack by the project's declared stack
  silently disabled it on every polyglot repository.
- **Level 2 for Go.** `packs/go/static-analysis/go-analysis.sh` runs errcheck
  when it is installed, reports `ERRCHECK001`, and `supersedes:
  errcheck=GO004,GO006` hands it those two codes. Resolving whether a call returns an error needs types, so Level 1
  is a bounded list of standard-library calls; when errcheck is absent, times
  out or skips a package, `precedence_flush` re-emits the Level 1 finding.
- **A Go structure scanner (`packs/go/hooks/go_structure.py`).** The pack
  declares no `metrics_dialect`, and that is measured rather than assumed: the
  shared extractor keys on the word `function` and on parenthesised control
  heads, so `c-like` on a Go file with four nested blocks and a four-parameter
  function returns nothing at all, and its parameter counter reads the return
  tuple. The pack claims no GOD001 either: a Go god object is a type with forty
  methods across a file, not a long declaration, so measuring the declaration
  would report every Go file clean.
- **Release provenance.** `.github/workflows/release.yml` builds
  `craftsman-<version>.tar.gz` reproducibly from the tag, attests it with
  Sigstore, publishes it with `SHA256SUMS.txt`, and re-runs the exact
  `gh attestation verify --signer-workflow` command SECURITY.md documents. The
  guard and the build live in `scripts/release-guard.sh` and
  `scripts/release-build.sh` so `tests/meta/test-release.sh` can exercise the
  release path without pushing a tag.
- **`scripts/bump-version.sh --check <version>`**: verifies the four tracked
  files without writing, so the release job and the bump share one list.

### Changed

- **The latency basket has the hooks' mix: fifty forks and three interpreter
  starts.** With one start it read the same commit at 1.37x and 2.46x for
  bias-detector on two hosted macOS runner instances whose fork cost differed
  2.2x while an interpreter start cost about the same, and no ceiling can sit
  above 2.46 and below twice 1.37, which the doubling self-check demands.
  Solving the two runs for the hooks' composition (bias-detector about 44
  forks plus 3 starts, post-write about 168 plus 8) and giving the basket
  that mix read bias-detector at 1.12x on the runner and 1.11x on a laptop.
  The rows are per operating system again, each about 1.35x over what the
  basket measured on the runners and the laptop, and the
  calibration memory is named after the basket's shape so an old memory
  cannot declare an idle machine busy. CI prints the latency table on every
  run, not only on a red one, so the rows are tuned from numbers rather than
  from failures.
- **A rule's advisory default is declared once, in its manifest (#37).**
  `hooks/lib/rules-engine.sh` and `ci/craftsman-ci.sh` each carried a
  hand-written list of advisory rules, kept in step by a test that compared
  them to each other, and both were unreachable for every rule a manifest
  declares: the registry answers first, and without python3 no rule fires at
  all. Both lists are gone; the WARN- prefix is the one naming convention
  kept, and a rule nobody declared blocks under strict, which is the visible
  direction. `tests/ci/test-craftsman-ci.sh` now fails when a list comes back,
  checks every declared default against the hooks' engine and against the
  pipeline's own JSON report on a polyglot fixture, and proves a manifest
  alone is enough by declaring a rule the engine has never heard of. The
  reasoning the engine's comments held moved beside the defaults it explains,
  in `rules/core.yml` and the packs' `decision:` lines.
- **The SessionStart routing table says which of its commands the model can
  call (#48).** Fifteen of the twenty-two skills are locked with
  `disable-model-invocation: true` and start only when the user types them,
  and the table printed all of them as one flat list "to suggest", as though
  it were a dispatch table. It is two tables now, "Invoke yourself (Skill
  tool)" and "Suggest to the user, who types it", partitioned from each
  skill's own frontmatter so a policy change moves a command on its own; and
  `/craftsman:healthcheck` reports how many skills a model can reach
  (`7 of 22 model-invocable, 15 user-typed`). `tests/core/test-routing-table.sh`
  checks every route against the SKILL.md it names, in both directions. The
  routing accuracy eval the issue also asks for is not in this change.
- **The instinct gate reads rejections, withdraws what lapses, and its
  confidence ranks (#45).** `CANDIDATE_QUERY` counted fixes alone, so a rule
  could become a candidate on its fixes while being rejected far more often:
  PHP003 was one, on 105 fixes against 167 ignores, and promoting it would
  have taught the model a pattern users reject two times out of three. A rule
  is now a candidate only when fixed more often than rejected (`ignored` or
  `scoped`), and a candidate the query no longer yields is withdrawn on the
  next refresh: every earlier criterion was monotonic on an append-only
  table, so a lapsed row used to keep its old score, its place in the pending
  count and its approve button. The confidence formula saturated at nine
  occurrences and left seven of eight candidates at exactly 0.95, one with
  101 corrections and one with 18; it is now the Wilson lower bound of the
  acceptance rate, an order and not a bar. The `instincts` table gains an
  `ignored` column (in the schema, added in place on an older database) and
  the listing shows it. ADR-0020 carries the amendment. The batch review
  surface the issue also asks for is not in this change.
- **One brace walk for every brace-delimited pack (#38).**
  `packs/go/hooks/go_structure.py` and `packs/rust/hooks/rust_structure.py`
  each scanned braces on their own, 134 lines identical between them and one
  docstring already drifted. `hooks/lib/brace_scanner.py` holds the walk, the
  control depth behind NEST001, the span behind LOC001, the parameter count
  behind PARAM001, the ignore filter and the line arithmetic once; a pack
  supplies a `Profile` with its heads, its parameter split and two hooks for
  what only it measures (Go's `context.Context` position, Rust's impl blocks
  summed per type). Go 424 to 306 lines, Rust 629 to 503, both suites
  unchanged, and one Go count corrected on the way: PARAM001 no longer counts
  the trailing comma of a gofmt multi-line signature as a parameter (three
  parameters were reported as four, on a blocking rule). A scanner that
  cannot load the walk says so and exits 2, and the validators report a scan
  that did not run instead of a clean file; every profile option is
  keyword-only so a misspelled one raises at construction; `head_of` lets a
  language whose declarations end without a brace narrow the header; the
  guard that either pack never grows a walk back is a spy on `walk_braces`,
  not a grep on private names. `tests/core/test-brace-scanner.sh` drives the
  module through a language that exists only in the test and refuses either
  pack a walk of its own. `structural_metrics.py` is deliberately not
  migrated: its two dialects sit under the regression tests PHP and
  TypeScript depend on.

- **A write with findings costs one interpreter start for its metrics, not one
  per finding.** `metrics_record_violation` queues its rows while
  `post-write-check.sh` runs and inserts them together on exit through
  `metrics-query.py --batch`, one statement per line, a malformed line refused
  and named rather than guessed at. A caller that never opened a queue inserts
  immediately, as before. Two more starts went the same way: the rule baseline
  now answers "no mark above this file" in the shell, with no process at all,
  before it asks Python or walks the explicit-severity lookup, and
  `record-violation --detect` prints the cross-file patterns from the state it
  just wrote instead of a second start re-reading it. Measured on a write
  with five findings: 1872ms to 1401ms on the same machine (the "3 violations"
  row of `tests/perf/test-hook-latency.sh`), which is what the inherited-debt
  mark and the semantic telemetry had cost that path since 4.9.0.

- **BREAKING for a CRLF `~/.claude/.craft-config.yml`: `trust_project_tools`
  and the external pack list are now read from it.** That file is the machine
  owner's own configuration, and `trust_project_tools` is the only consent this
  plugin has to run a cloned repository's analysers (`vendor/bin/phpstan`, an
  eslint flat config, which is executable JavaScript by design). Written with
  Windows line endings, the previous parser emitted the value with a carriage
  return still attached, so the key silently did nothing and a declared external
  pack was silently not loaded. Both are honoured now, which means an
  installation whose config is CRLF moves from "Level 2 off, external packs
  ignored" to "Level 2 on, external packs sourced" on upgrade. Two other shapes
  are pinned to what the old parser did: `trust_project_tools:true` with no
  space is refused, because it is not a YAML mapping, and a trailing comment is
  not part of the value. All of it is asserted in `tests/core/test-config.sh`.

- **BREAKING: an existing project no longer defaults to `strict`.** This is a
  gate change at runtime, not a change to what `/craftsman:setup` proposes: an
  installation that never wrote `strictness:` into `.craft-config.yml` and has
  no baseline stops blocking PHP001, PHP002, TS001, PY004 and PY005 on upgrade.
  `LAYER*` and `SEC*` keep blocking under `moderate`, and an explicit
  `strictness: strict` is unaffected.

  The reasoning: the setup mapping sent "It is going to production" straight to
  `strict`, and a codebase with three years of history is in production, so the
  truthful answer selected the setting that refuses most of the repository.

  **Taking the mark buys `strict` back.** A repository with history and no
  `.craftsman-baseline.json` defaults to `moderate`; once the mark exists the
  default is `strict` again, because the debt `strict` would refuse is recorded
  and reported without blocking. Without that coupling the two halves cancelled
  each other out: under `moderate` only `LAYER*` and `SEC*` block, `SEC*` is
  exempt from the baseline by design, so on every repository past 20 commits
  the rule baseline was inert and a brand new file full of violations passed
  with warnings. To keep 4.8 behaviour on upgrade, write `strictness: strict`
  in `.craft-config.yml`, or run `craftsman-ci baseline src`.


- **`docs/creating-packs.md` documents `languages:` and `rules.owned`.** Their
  absence was the reason the example skeletons taught a manifest the engine
  loads and never dispatches to. `examples/pack-skeleton-go/` and
  `examples/pack-skeleton-python/` are removed, and the rule is now written
  down: a skeleton exists to be promoted and is deleted when its pack ships.
  `packs/go/` is the pack the guide points at.
- **No GitHub Actions expression reaches a shell block.** Values pass through
  `env:` in `ci.yml` and `release.yml`; a tag name may legally contain quotes
  and semicolons, and the release runner holds the Sigstore signing identity.

### Fixed

- **`ratchet.py` erased baseline keys it had not measured.** `init` and
  `update` both rebuilt each row from their own measurement and copied back
  only the keys they knew about, so the `rules` counts written into the same
  row disappeared on the next run. The symptom would have been the worst kind:
  a gate quietly refusing inherited debt again weeks after someone recorded it,
  with nothing in the diff to explain why. The same shape had already cost
  `reason` once, so the fix carries forward every unmeasured key rather than
  naming them one at a time.


- **`assert_contains` in `tests/lib/test-helpers.sh`** passed its needle to
  `grep` without `--`, so any assertion on a string starting with `-` failed
  with a usage error instead of reporting a missing string.
- **`README.md` and `README.fr.md`** both linked
  `SECURITY.md#pre-installation-verification`, a heading that did not exist.
- **Rust pack (`packs/rust/`).** Six owned rules plus NEST001, LOC001, GOD001,
  PARAM001 and LAYER001, detected by the pack itself. RUST001 refuses
  `.unwrap()` outside tests, RUST002 refuses `panic!`, `todo!`,
  `unimplemented!` and `unreachable!` in library code, RUST003 refuses an
  `unsafe` block with no `// SAFETY:` comment. RUST004, RUST005 and
  WARN-RUST001 warn on an undocumented public item, an `.expect()`, and an
  `#[allow]` with no justification. The pack loads on every stack
  (`stack: ["*"]`): dispatch is by extension, and a stack list only means the
  pack goes silent on a polyglot repository.
- **Level 2 for Rust.** `packs/rust/static-analysis/rust-analysis.sh` runs
  `cargo clippy --message-format=json` when it is installed, reports
  `CLIPPY001`, and `supersedes: clippy=RUST001,RUST005` hands it those two
  codes. Coverage is declared past the availability probe, so an absent clippy
  never silences the Level 1 rules while a clean run still counts as a verdict.
- **A Rust structure scanner (`packs/rust/hooks/rust_structure.py`).** The pack
  declares no `metrics_dialect`, and that is measured rather than assumed:
  `c-like` and `php-like` both return nothing at all on a Rust file with four
  nested blocks and a four-parameter function. It also has to know that `'a` in
  `&'a str` is a lifetime and not an unterminated character literal, that
  `where` clauses and tuple return types are not parameter lists, and that
  `self` is not a parameter the caller passes.
- **A Level 1 finding reaches the report on the line it fired on.** A pack
  validator that knows its line writes it at the front of the message
  (`line 4: Bare 'except:'`), but `add_violation` and `add_warning` in
  `ci/craftsman-ci.sh` both passed a hardcoded `0`, so every finding arrived on
  line 0 and every provider placed it at the top of the file. The information
  was in the report all along, in the one field no annotation reads. Fixed in
  the shared shims, so GitHub's inline annotations, GitLab's code quality
  report, the Jenkins Checkstyle report and the plain console output all gain
  it at once.
- **Native annotations for Jenkins (`ci/adapters/jenkins.sh`).** Jenkins was
  the only provider on the generic adapter, so a violation was plain console
  output and a markdown file. It now emits `craftsman-checkstyle.xml`, which
  the Warnings Next Generation plugin attaches to the file and line, in the
  build's Issues view and in the diff of a change request, with the rule id as
  the category: a `LAYER001` in Jenkins is the `LAYER001` the hook prints
  locally. `Jenkinsfile.craftsman` records the issues before the verdict is
  applied, because `error` aborts the stage and would otherwise lose them on
  exactly the builds that have findings. The console output and
  `craftsman-comment.md` are still written, so a build without the plugin
  loses nothing.

### Fixed

- **The three CI renderers disagreed on what to do with a severity they did
  not recognise.** GitHub and GitLab demoted it, Jenkins promoted it, so one
  report produced two verdicts, which is the drift the parity rule exists to
  prevent. All three now report it at the blocking rank, and
  `tests/ci/test-adapters.sh` asserts the rank rather than each provider's
  vocabulary.
- **`ci/adapters/checkstyle_report.py` could emit a document no parser
  accepts.** `quoteattr` escapes `&`, `<`, `>` and quotes; XML 1.0 forbids C0
  control characters outright and no escape represents them. They reach the
  message because static analysis stdout is copied into it verbatim and those
  tools colour their output. The renderer strips them and reads its own output
  back before claiming success, because an exit code is all `adapter_annotate`
  has to go on before it publishes the file.
- **`adapter_detect` for Jenkins relied on `JENKINS_URL` alone**, which Jenkins
  documents as available "only if Jenkins URL set in system configuration".
  `BUILD_TAG` is accepted too.
- **`tests/ci/test-adapters.sh` and `tests/ci/test-adapter-delivery.sh` were
  not hermetic against `JENKINS_URL`.** With a fourth provider in the
  detection list, the "no CI environment" assertions failed on a Jenkins
  agent: the commit adding Jenkins support broke the suite on Jenkins.
- **A worked example for `/craftsman:legacy` you can run**
  (`examples/legacy/03-from-arrival-to-safety.md` and `demo.sh`). One untested
  48-line class, from arrival to safety, with the real output of every step:
  the characterization net written before anything is touched, the deliberate
  break that proves the net catches change, the seam, the refactor under a net
  copied byte for byte, and the structural mark the ratchet records
  (`complexity 5 -> 1`, worst function `21 -> 10` lines). It ends by putting
  the code back the way it was: the tests stay green, because behaviour did not
  change, and the ratchet refuses it anyway. Requirements are python3, bash and
  git, the same three the plugin needs.
  `tests/core/test-legacy-example.sh` runs the demo and asserts the walkthrough
  quotes output the code still produces, including the step that must go red.

- **`/craftsman:challenge` now reviews side effects by their frequency, not only
  their content.** A new Level 2 smell (unthrottled side effect) plus the three
  questions that expose it: who calls this and at what rate, does it repeat
  identically, can an unauthenticated caller trigger it. Motivated by a real
  miss: a fail-open warning was reviewed as correct while sitting on a
  per-request path of a liveness endpoint, so one unreadable config would emit
  one warning per probe and bury the line the operator needed.

## [4.9.0] - 2026-08-27

### Added

- **Actionable verdicts (#30).** Measured on 18748 real violations, twelve
  rules fired 5624 times in 30 days and produced zero recorded corrections in
  either direction. Two causes, both fixed. A rule now names what it found:
  `SH003` reported "line 92: Short variable name" and got 0 corrections on 120
  fires, while `PY001` names the identifier and is fixed 167 times against 10
  suppressions, so `SH003` now reports the identifier, taken from the match
  that already happened rather than a second scan. And both render paths now
  offer scoping before silencing: the blocking path named `craftsman-ignore`
  as the only way out, so a rule wrong for a whole directory was suppressed
  once per file instead of scoped once (151 of PHP002's 153 suppressions came
  from entity directories one `.craft-rules.yml` entry would have covered),
  and the advisory path carried no action at all, which is the mechanical
  reason the advisory family produced outcomes-free fires.

- **`scoped` and `open` outcomes on `corrections` (#30, #31).** Scoping a rule
  was previously indistinguishable from giving up on it, and a verdict that
  reached the end of a session with no outcome was invisible. The migration is
  column-aware: a blind rebuild would have dropped the `source` column added
  later by ALTER, along with its data.

- **`tests/core/test-authority.sh`.** A user directive outranks every tier and
  an advisory verdict never raises the exit code, both enforced rather than
  documented. The fourth tier, a semantic model judgment, deliberately has no
  implementation until it has a caller; the constraint that it must not be
  able to promote itself into a blocking verdict is recorded where the next
  implementer reads it.

- **`knowledge/verifying-the-instrument.md`.** Five instrument failures were
  observed in one session and none was a defect in the code under test: a
  check that read a comment instead of the emitted message, a pattern that
  matched inside the corrected name and reported the fix as the defect, a
  fixture that never triggered the rule it tested, an all-time aggregate that
  described a problem solved a month earlier, and a verification whose output
  was piped away unread. Code is exercised constantly and fails loudly; an
  instrument is exercised once, silently, and its failure looks like success.

- **Bias detection language cascade (ADR-0030).** Bias patterns moved out of
  `hooks/bias-detector.sh` into one data file per language under
  `hooks/lib/bias-patterns/`, compiled by `hooks/lib/bias-registry.sh`.
  English is the single curated language: it keeps its context-aware regex
  and its direct `systemMessage` warning. Every other language sits at one
  same tier behind it, French and Spanish included, alongside de, pt, it,
  tr, ru, vi, zh, ja, ko and th, shipping
  recall-oriented lexeme lists whose hits are not warnings: the hook prints
  a plain-stdout adjudication note and the main model, which already reads
  the prompt and holds the whole session, either surfaces the warning in the
  user's language or drops the note silently. No second model, no
  subprocess, no network call is added to the prompt path. A signal-tier
  false positive is therefore invisible, which is what makes high recall
  affordable per language. Adding a language is two data files
  (`hooks/lib/bias-patterns/<lang>.conf` and
  `tests/fixtures/bias/<lang>.cases`) and zero code. Closes #10.

## [4.8.1] - 2026-08-11

### Changed

- **`tests/core/test-config.sh` split into 21 section functions.** The last
  whole-file span in the top three structural offenders: complexity 102 to
  10, longest span 505 to 30 lines, 90 assertions before and after (proved
  against HEAD), shared inter-section state kept deliberate and commented.
  SH002 blocked two oversized intermediate functions during the campaign and
  both were re-split instead of suppressed. `file_lines` 505 to 577 is the
  function boilerplate paid for it, recorded in the baseline with that
  reason.

## [4.8.0] - 2026-08-11

### Changed

- **Structural debt campaign, first production run of `/craftsman:loop`.**
  The two worst production offenders in the ratchet baseline were extracted
  under their marks with behaviour intact (full suite green at every
  iteration): `hooks/session-metrics.sh` worst-span complexity 37 to 8 and
  longest span 131 to 16 lines (duration, write counter, violation counter
  and summary builder each became a function); `hooks/lib/dispatch-context.sh`
  complexity 28 to 11 and longest span 97 to 27 (one emitter function per
  context section, early returns instead of nesting). The `file_lines` rises
  (131 to 149, 97 to 110) are the function boilerplate paid for it and are
  recorded in the baseline with that reason; every other mark tightened
  one-way.

## [4.7.0] - 2026-08-11

### Added

- **`/craftsman:loop`: bounded verification loop.** The "repeat" layer on top
  of the pipeline: a loop card (goal, verify command, max iterations, stop
  conditions, escalation question), one atomic act per iteration, a full
  verify after each, and an iteration ledger. Stops on green, on two
  identical failure sets (no_progress), or on budget; always ends with a
  verdict. The verify command is the only judge and no iteration may weaken
  it. Cross-turn cadence hands off to the native `/loop` runner; in-session
  iteration is the default.
- **`tests/core/test-gate-independence.sh`.** Auto mode becomes the default
  permission mode on 2026-08-14; the hooks reference evaluates a PreToolUse
  deny before the permission system, so the only way auto mode could soften
  a gate is a hook reading `permission_mode` and deciding to. The suite now
  proves the blocking gates answer identically under `default`, `auto` and
  `bypassPermissions`, that clean content still passes, that Level 1 ignores
  the effort dial, and a static guard fails the build if any hook ever reads
  `permission_mode`.
- **`docs/guides/context-footprint.md`.** What the plugin injects per
  session and per event, how to measure it (`/usage`, plugin context cost,
  hook profiles), and which knobs reduce it, with one fixed rule: a blocking
  verdict is never traded for context savings silently.

### Changed

- **The advisory Haiku layer respects the effort dial.** At
  `CLAUDE_EFFORT=low` the headless semantic verification steps aside
  (`haiku_verify` returns before spawning anything). Deterministic Level 1-3
  gates never read the variable: hook and CI front-ends must answer the same
  verdict for the same file, and the new gate-independence tests enforce
  both sides.
- **`/craftsman:team` offers the native Workflow tool as an explicit
  opt-in.** Scripted, deterministic fan-outs (find then verify stages,
  resume cache) for pipelines whose stages are known before launch; teams
  remain the default for exploratory collaboration. Never auto-triggered.
- **`/craftsman:workflow` documents the native `/goal` mapping.** Outcome
  Contract "Done when" lines are written to be pasted into `/goal` verbatim;
  the mapping stays documentation because the Stop-hook final review is
  already the plugin's completion loop.
- **`/craftsman:challenge` states its position vs native reviewers.**
  `/code-review`, ultrareview and security-guidance hunt correctness and
  vulnerability bugs; challenge judges architecture and DDD against the
  rules engine, the violation history and CI-parity severity. Verdicts stay
  separate on purpose; no finding ingestion, no format coupling.
- **`/craftsman:metrics` publication is explicit, never a side effect.**
  Every view stays on the machine unless the user asks for a published page
  in so many words in the current session.
- **`/craftsman:debug` points long reproductions at the native Monitor
  tool** instead of sleep-and-recheck polling.
- **ADR-0028 addendum.** The fork premise is re-dated: the current harness
  documents full-conversation inheritance for forked subagents, attachments
  remain unverified, and the decision stands on the delivery contract, which
  is fork-agnostic.
- **ADR-0019 amendment.** LSP verdicts are model-plane: no hook, and
  therefore neither the precedence layer nor the rules engine, ever sees
  them, so a `supersedes:` entry targeting an LSP would drop a rule, not
  defer it. `supersedes:` stays restricted to executable analysers the
  engine invokes and parses; LSP remains the complementary Level 1.5.

## [4.6.4] - 2026-08-10

### Fixed

- **`/craftsman:challenge` returned nothing at all, one run in two.** The skill
  forked into `craftsman:architect`, which declared `maxTurns: 20`. When the cap
  lands on a tool call the agent loop stops there and returns no text, and Claude
  Code's forked-command handler substitutes the literal string `Command
  completed` for the missing result, then ends the turn with `shouldQuery:
  false`. No error, no partial, no retry: the user saw one line of output and a
  dead prompt. 23 of the agent's first 38 recorded runs ended that way. Every
  truncated subagent transcript on the machine was this agent, all at exactly 20
  turns with `stop_reason: tool_use`, and no other agent type ever truncated.
- **The review could not see what it was reviewing.** A forked skill receives its
  `SKILL.md` as a plain string: text arguments are appended as `ARGUMENTS:`,
  attachments are not carried, and the conversation is not carried either. A
  review invoked with seven screenshots received seven `[Image #14]` tokens and
  zero images, and one asked to look at what the user had just been discussing
  derived its scope from `git log` and reviewed a different subsystem. The skill
  now runs in the main session (ADR-0028) and fans out to reviewer subagents,
  writing their prompts, when the scope is large.
- **`craftsman:architect` reviewed a tree in which the diff did not exist.** It
  declared `isolation: worktree` while declaring no `Write` or `Edit`. A worktree
  is a clean checkout of a commit, so the uncommitted changes its injected
  `git diff HEAD` context points at are absent from it. Removed.

### Added

- Every agent declaring `maxTurns` now carries a `## Turn Budget` contract: emit
  the deliverable as soon as the evidence justifies it, reserve the last third of
  the budget for writing, name what was not covered under `NOT REVIEWED`, and
  never end on a tool call. Applied to all twelve capped agents, core and packs.
  The cap was never the whole defect, since an agent that keeps no budget for
  writing fails at any cap, so the contract is what is enforced rather than a
  number. `craftsman:architect` also moves to `maxTurns: 60`.
- `tests/core/test-turn-budget.sh` fails when a capped agent lacks the delivery
  contract, when a read-only agent declares `isolation: worktree`, and when a
  skill forks into an agent that can return nothing. Each check ships with a
  fixture proving it can go red, and the contract check was verified red against
  the real `agents/architect.md` before being restored.
- `tests/core/test-invocation-policy.sh` no longer fails merely because no skill
  forks. Zero forks is now the intended state, so the fork/model agreement check
  proves its liveness against a mismatched fixture pair instead.

## [4.6.3] - 2026-08-09

### Fixed

- **The deptrac adapter had never produced a single verdict.** It called
  `--formatter=compact`, a formatter that exists in no version of deptrac, not
  1.x, not 2.x, not 4.x. The call failed, the output was swallowed by
  `2>/dev/null` and `|| true`, and `DEPTRAC001` was never emitted once. Every
  layer violation ever reported by this plugin came from the import regex in
  `layer-validator.sh`; the architecture analysis users believed they were
  running was silently absent. Nothing caught it because no test asserted that
  the analyser produced output, only that the code path ran. The adapter now
  reads `github-actions` output, verified against deptrac 4.7.1 rather than a
  stub.
- **A project could not configure the severity of a layer verdict.** deptrac
  findings arrived under `DEPTRAC001`, so a `LAYER001: warn` in a project's
  `.craft-config.yml` had no effect on them: the doctrine was silently ignored
  the moment the tool was installed. Verdicts now carry the plugin's own
  `LAYER001` to `LAYER004` codes, so `block`, `warn` and `ignore` produce three
  different outcomes where all three previously produced `exit 2`. A violation
  matching none of the four layer pairs still reports under `DEPTRAC001` rather
  than being filed under an approximate code.

### Changed

- The symfony pack declares `vendor/bin/deptrac=LAYER001,LAYER002,LAYER003,LAYER004`
  under `supersedes:`, which makes the level precedence shipped in 4.6.2 active
  for the first time: where deptrac answers, the regex finding is deferred, and
  where deptrac is absent, times out or is configured not to check the
  boundary, `precedence_flush` re-emits it.
- `packs/symfony/static-analysis/phpstan.sh` splits its single 45-line function
  into eleven named ones. Complexity falls from 19 to 6 and the longest
  function from 68 to 21 lines.

## [4.6.2] - 2026-08-09

### Fixed

- **`/craftsman:team` gated native teams on a tool Claude Code had removed, so
  every session degraded to parallel subagent dispatch.** The skill and the
  `team-lead` agent treated a missing `TeamCreate` as proof of a broken
  environment. Claude Code deleted `TeamCreate` and `TeamDelete` in v2.1.178:
  the team is now created automatically at session start under a session-derived
  name, and the runtime lists both tools among those whose absence is expected.
  The check could therefore only ever fail, which made the degraded path the
  only reachable one and printed "CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS not set"
  at users who had set it. Native teams now gate on that variable alone, the
  spawn step reads the existing `~/.claude/teams/<team-name>/config.json`
  instead of creating anything, and teammates are spawned with an explicit
  `name` rather than the `team_name` input the runtime ignores. `TeamCreate` is
  gone from the `team-lead` tool list.
- **`teammateMode` was documented as a requirement with two values that do not
  exist.** It gates the display only and never blocks a team. The real values
  are `in-process` (the default since v2.1.179), `auto`, `tmux` and `iterm2`;
  the skill previously demanded `"iterm"` or `"tmux"`.
- **The plugin entry in `marketplace.json` still advertised 4.5.0** while the
  marketplace root and every other version anchor had moved on.

### Added

- `tests/core/test-invocation-policy.sh` fails when a call to, or a conditional
  on, `TeamCreate` or `TeamDelete` reappears in the team skill or the
  `team-lead` agent. Prose documenting the removal stays legal. The check was
  verified red against a reintroduced call before being kept.
- **Level precedence between validation levels**, in `hooks/lib/precedence.sh`.
  A rule a Level 2/3 analyser owns is declared by its pack under `supersedes:`
  and is DEFERRED, never dropped: the Level 1 finding is held, the analyser
  emits directly and declares the codes it answered for, and `precedence_flush`
  re-emits everything left over with full severity resolution.
  No verdict is not a clean verdict, so a `sa_timeout` at 124 on a cold start,
  a crashed analyser, or one configured to ignore the rule all end with the
  regex reporting. That property is what keeps a project's tool configuration
  from silently disabling a `block` rule the machine owner declared, and it is
  why deferring was chosen over the simpler "never supersede a blocking rule":
  `TS001`, `PHP002` and `LAYER004` are all `block`, so that restriction would
  have emptied the feature instead of fixing it.
  `lang_registry.py` refuses at compile time any claim where a tool would
  outrank its own verdicts. Metrics record both outcomes, a covered rule with a
  `superseded` marker and a flushed one normally, so correction learning never
  reads "resolved" where the truth is "silenced".
  No pack declares `supersedes` yet: the mechanism ships inert, pending the
  adapter work that emits layer verdicts under the plugin's own rule codes.

## [4.6.1] - 2026-08-08

### Fixed

- **The hook/pipeline drift test compared two copies of a list that had stopped
  being the source of truth.** Both `_rules_is_advisory` and its mirror in
  `ci/craftsman-ci.sh` are fallbacks, read only when the rules engine cannot be
  sourced, and neither knows what a pack declared. A rule its owner marks `warn`
  in a manifest therefore still resolved to `block` in that degraded mode, so
  the pipeline would block a file the hooks let through. Comparing the two
  copies against each other could never see it. The suite now also checks every
  advisory rule in the registry against the CI fallback, and `rule_ids()` was
  added so callers can walk the doctrine without reading the TSV directly.

## [4.6.0] - 2026-08-08

### Added

- **Packs own the rules they enforce.** `ci/doctrine-export.sh` held every rule
  id, its section and its wording in four constants and a 38-branch case, and
  `hooks/lib/rules-engine.sh` held the advisory defaults, so a pack shipping
  `DART001` had nowhere to declare any of it. A pack now lists its rules under
  `rules.owned` in `pack.yml` with an id, a group, a sentence and a
  `default_severity`, and `hooks/lib/rule-registry.sh` compiles those manifests
  into the registry that both the exported doctrine and the severity resolution
  read.

  Rules belonging to no pack live in `rules/core.yml`: layer boundaries,
  security and structural metrics apply across every language, so attaching
  them to symfony or react would cost a React-only project its layer rules.
  That file also fixes the order sections appear in; a pack introducing a group
  of its own gets it appended.

  Two ids colliding is refused rather than resolved by load order, which would
  make the same install document two different wordings depending on discovery
  order. Core rules win outright: a third-party pack declaring `SEC001` with
  `default_severity: ignore` cannot disarm it from its own manifest, whichever
  order the manifests are read in. Lowering a rule stays in
  `.craft-config.yml`, which is reviewed user code.

- **Packs contribute their own command suggestions.** `routing-table.sh`
  matched pack names as literals, so a pack the engine had not been taught
  about never appeared however many commands it shipped. A pack declares
  `routes:` as trigger and command pairs.

## [4.5.0] - 2026-08-08

### Added

- **`ratchet.py init <file>` requires `--reason`, and records it.** A scoped
  init is the only way to raise a budget, and the entry stores numbers only, so
  a reviewer saw a figure go up with nothing about why. That is how a ratchet
  becomes a rubber stamp. Naming a directory or nothing at all stays free: that
  is adoption and `--repair`, and `init .`, `init src` and `init deep` are the
  forms three suites already use. The reason survives later `update` calls,
  which rebuilt the entry from the measurement and dropped it.

### Fixed

- **`max_fn_lines` and `complexity` measured the gap between functions, not the
  functions.** A span ran from one header to the next, charging every line
  between them to the earlier one. In a sequential script that is the whole
  file: `run_file_changed` in `tests/core/test-hooks.sh` is seven lines and
  measured 600, and the file scored 119 decision points it does not contain.
  Five of the eight `max_fn_lines` drifts open at the time were this artefact,
  and acting on them would have meant restructuring 1720 lines of working tests
  to satisfy a broken instrument.

  Spans now end where the body ends: brace-delimited on balance,
  indentation-delimited on the first line indented no deeper than the header,
  with a fallback to the previous bound. The computation can only narrow a span,
  so it cannot turn a passing file into a regression. `test-hooks.sh` drops from
  600/119 to 11/2.

## [4.4.1] - 2026-08-08

### Fixed

- **`tests/templates/test-templates.sh` was never executed.** `run-tests.sh`
  named `tests/core/`, `tests/ci/` and `tests/adapters/` file by file and
  globbed `tests/packs/`, but nothing mentioned `tests/templates/`. Sixty-eight
  assertions, four of them red, sat outside every run while the suite reported
  green and `CLAUDE.md` documented the file as a validation command. It is now
  called from `main()` like the others.

- **Four of its assertions targeted an architecture the project had left
  behind.** Section 8 opened `skills/entity`, `skills/usecase`,
  `skills/component` and `skills/hook`, one skill per scaffold type. Scaffolding
  was unified into `skills/scaffold/SKILL.md` well before this, so all four
  reported "command file not found". The section now checks the unified skill,
  and reads the template list from `packs/*/templates/` instead of repeating the
  six names: naming them in the test is how it drifted, and a pack shipping a
  seventh template would have stayed invisible. A guard against the empty case
  keeps the loop from passing vacuously.

- **`test-runner-integrity.sh` existed to catch exactly this and did not.** It
  verifies that every test file is reachable from the runner, but enumerated
  the directories to walk rather than discovering them, and `tests/templates/`
  was missing from that list. The guard now covers `tests/adapters/` and
  `tests/templates/` as well. `tests/lib/` stays out on purpose: it holds
  `test-helpers.sh`, a library the suites source rather than a suite the runner
  calls.

## [4.4.0] - 2026-08-08

### Added

- **Packs declare the languages they cover, and the engine holds no list of its
  own.** A `languages:` block in `pack.yml` names the extensions, validators,
  static-analysis tools, test commands, entry markers, protected config files,
  LSP server and metrics dialect for each language a pack contributes.
  `hooks/lib/lang-registry.sh` compiles those manifests into one flat TSV,
  cached on disk and invalidated by manifest mtime, and exposes `lang_for_file`,
  `lang_capability` and `pack_dispatch_file`. Adding the fiftieth language is
  adding a fiftieth pack, with no edit anywhere else.

  Validator functions are discovered by prefix rather than declared twice: a
  pack shipping `pack_validate_php`, `_php_layers`, `_php_persistence` and
  `_php_security` gets all four called, so a manifest cannot drift from its own
  scripts.

### Changed

- **BREAKING for pack authors: `languages:` is now required to dispatch.** A
  pack without it loads, registers its agents and knowledge, and validates
  nothing. Packs published before this release need the block added. In
  practice nothing regresses: the dispatch was a literal `case "$EXT" in
  php|ts|tsx)` duplicated across ten call sites, so a third-party pack was
  already never reached. That is the defect this release closes, and the reason
  it ships as a minor rather than a major.

- **Rule severity is resolved for warnings too.** `add_warning` wrote straight
  to the warning list, bypassing `rules_severity_for_file` and
  `craftsman-ignore` alike. SH001 was declared a blocking rule in
  `ci/doctrine-export.sh` and emitted as a warning, and no configuration in
  either direction could reach it. Warnings now flow through the same
  resolution as violations; DB001-003, PY003, SH001, SH003 and SH005 are
  declared advisory so today's behaviour is unchanged and a project can now
  promote or silence them.

- **`craftsman-ci` is faster than before this release despite doing more.**
  `_pack_yml_nested_array` read each manifest line by line, running
  `echo "$line" | grep` up to three times per line, and `pack_loader_init`
  calls it once per capability per pack. One awk pass replaces it: pack loading
  went from 2891ms to 743ms, and a full `craftsman-ci` invocation from 2257ms
  to 1597ms.

### Fixed

- **The `python` and `bash` packs never ran in CI.** `scan_paths` walked only
  `*.php`, `*.ts` and `*.tsx`, and `scan_file` returned 0 on everything else.
  PY001-005 and SH002-005 blocked on write and passed in the pipeline, while
  `README.md` and `CLAUDE.md` both claimed the two front-ends could not
  disagree. This repository is itself 124 shell scripts and 18 Python files.

- **One PHP file silenced the empty-gate guard for every other language.**
  `FILES_DISCOVERED` counted only `php|ts|tsx`, so a mixed repository reported
  `No issues found in 1 file(s)` with unvalidated Python and Bash beside it.
  Discovery now counts any extension an installed pack declares, which keeps
  "excluded by stack" distinct from "never discovered": a `.php` file under
  `stack: react` remains a legitimate pass.

- **`tests/core/test-external-packs.sh` asserted the wrong thing.** It checked
  that `pack_validate_go` was callable after loading, never that it was called
  on a `.go` file, and stayed green while the feature was dead. Replaced by
  `tests/core/test-lang-registry.sh`, which drives real fixtures through the
  hook, the pipeline and the rules engine, and pairs every assertion with a
  known-good control so a red result cannot be confused with a broken harness.

- **`test-doctrine-export.sh` reported drift that did not exist.** Its
  recursive grep matched the `__pycache__` files that now appear once
  `hooks/lib` modules import each other, and `Binary file ... matches` entered
  the rule list.

### Removed

- **The `session-init` skill.** Nothing invoked it: no hook, no manifest, and
  `disable-model-invocation: true` kept the Skill tool away. Session context is
  loaded by `hooks/session-start.sh`, which it duplicated. Its command list had
  also drifted, still advertising `/craftsman:parallel` and omitting `team`,
  `legacy`, `workflow`, `healthcheck` and `metrics`. The two test exemptions it
  carried were the symptom, not the special case, and are gone with it.

- **`cargo test`, `go test` and `rust-analyzer` are no longer recognised.**
  They were literals in the test-detection regex and the LSP probe, and no
  shipped pack claims them. A Rust or Go project therefore loses its
  deterministic verification trigger and its LSP hint until a pack for that
  language declares them. This is the visible cost of the rule that a language
  exists because a pack contributes it.

### Changed

- **The structural baseline is enforced in CI and was repaired first.** 59 of
  its 146 rows had drifted since the initial photograph, and one pointed at a
  deleted file, so touching 40% of the repository raised a RATCHET001 nobody
  could clear. A gate that is red by default teaches people to scroll past it.
  `ratchet init --repair` re-photographed the tree (168 rows, 0 drift, 23
  files that had never been covered at all), and a new `structural-ratchet`
  job checks every file a pull request touches against the committed baseline.
  The local hook stays advisory; CI is the blocking half. Loosening a budget
  is still allowed through `ratchet init <file>`, which puts the new numbers
  in the diff where a reviewer sees them.

## [4.3.3] - 2026-08-04

### Fixed

- **`ratchet.py init <path>` deleted every baseline row it was not given.**
  The command built its result from an empty dict and saved that, so scoping
  it to one file dropped the other 145 rows of `.craftsman-baseline.json`
  without a warning. The documented way to repair a single stale row was the
  fastest way to destroy the whole debt record. A whole-tree `init` still
  replaces the baseline, which is the ADR-0025 adoption path and what
  `init --repair` rebuilds; with explicit paths it now loads the baseline
  first and re-photographs only what was named.

- **The team skill never printed "No active teams running."** In
  `ls ~/.claude/teams/*.json | xargs -I{} basename {} .json || echo …` the
  `||` reads the pipeline's exit code, which is `xargs`', not `ls`'. With no
  team configured the branch was unreachable and the skill injected an empty
  line instead of the message. A `| grep .` before the `||` restores it.

## [4.3.2] - 2026-08-04

### Fixed

- **`/craftsman:challenge` was unusable outside a git repository.** The skill
  injects live context with Claude Code's `` !`command` `` syntax, which the
  harness expands *before* the skill loads. A pattern that exits non-zero
  aborts the whole invocation: the prompt is discarded and the user only sees
  `Error: Shell command failed for pattern "!`git log --oneline -10 2>/dev/null`"`.
  Of the five injected patterns, `git log` was the only one without a fallback.
  Its `2>/dev/null` silenced the message but not the exit code, which is 128
  outside a repository, so running the skill from a home directory or any
  non-versioned folder lost the prompt every time.

  The three git-backed patterns are now guarded by `git rev-parse --git-dir`
  and fall back to `no git context available`. The guard also covers a
  repository with no commits yet, where `git diff HEAD` and `git log` fail for
  a different reason. Version control is context, never a prerequisite: the
  plugin reviews code the same way in a directory that has never seen git.

### Added

- `tests/core/test-dynamic-context.sh`: executes every `` !`...` `` pattern
  declared under `skills/` in a directory with no git repository, no metrics
  database and no generated codemap, and fails on any non-zero exit. Verified
  red on the exact defect (exit 128) before being verified green on the fix.

## [4.3.1] - 2026-07-29

### Fixed

- **The plugin errored on every machine without intelephense.** The bundled
  `.lsp.json` assumed Claude Code starts a declared LSP server only when its
  binary is already installed. It does not: the declared command is spawned
  unconditionally, and a missing binary surfaces as
  `Command failed with ENOENT: intelephense --stdio` in the `/plugin` Errors
  tab. That contradicted the graceful-degradation contract (ADR-0019) the
  file was shipped under. The `.lsp.json` is removed; PHP Level 1.5 now goes
  through Anthropic's official `php-lsp` plugin, which carries the exact same
  intelephense configuration as an explicit opt-in, and the healthcheck hints
  point at the official per-language LSP plugins. ADR-0019 is amended
  accordingly, and `tests/core/test-lsp-policy.sh` fails if an `.lsp.json` or
  a manifest `lspServers` declaration ever comes back.

## [4.3.0] - 2026-07-29

The agents join the system they were supposed to be part of. Before this
release an agent was a fourth front-end without parity: it carried its own
copy of the rules, re-derived structure the plugin had already computed, and
nothing it produced fed the learning loop. Each fix below was reproduced
before it was fixed and carries a test that fails if it regresses.

### Fixed

- **The orchestrator told the model to run skills the model cannot run.**
  Sixteen of twenty-two skills carry `disable-model-invocation: true`, which
  means only the user can start them by typing the slash command first in a
  prompt. `/craftsman:workflow` nonetheless announced "Invoking
  /craftsman:design..." for four of its seven steps, and five agents listed
  locked skills in `skills:` frontmatter. Every one of those references was
  unreachable: the Skill tool answers `cannot be used with Skill tool due to
  disable-model-invocation` and the pipeline stops there. The workflow now
  hands off, printing the exact command to paste and waiting, and the nine dead
  agent references are gone.
- **`/craftsman:team` could not be started by anything except a bare prompt.**
  It was classified as a heavy review in ADR-0017 and given
  `disable-model-invocation: true`, so no orchestrator could reach it. The flag
  is dropped and the skill is model-invocable. It stays out of a fork on
  purpose: it asks the user which template to use and calls `TeamCreate` to
  spawn teammates into the session, and a fork would strand both.
- **An agent could be told to fork into itself.** `agents/architect.md`
  declared `craftsman:challenge`, which is bound to `agent: craftsman:architect`.
  Same shape in `agents/team-lead.md` for `craftsman:team`.

- **The subagent quality gate validated nothing.** Its header said "validates
  code produced by subagents against craftsman rules"; its body logged an
  agent_type and a timestamp. It now reads the subagent's transcript, runs
  every file the subagent wrote through the same pack validators as the hooks
  and CI, records each finding in the metrics DB tagged
  `subagent:<agent_type>`, and surfaces the findings to the main loop as
  additionalContext. Silence remains the pass signal, and the gate stays
  non-blocking.
- **The agent context injector never reached an agent.** The old
  `agent-structure-analyzer.sh` asked each agent to re-scan the repository,
  from a hook on `InstructionsLoaded` - a side-effects-only event whose output
  the platform ignores, aimed at an event that does not fire on agent dispatch
  anyway. Removed. Agents now start by running
  `hooks/lib/dispatch-context.sh`, which returns the resolved doctrine (same
  rules engine as hooks and CI), the HEAD-cached codemap, the top hotspots and
  the correction trends: one deterministic turn instead of a self-guided scan.
- **A review could silently run a tier below what the docs promise.**
  `challenge` declares `model: opus` and forked into an `architect` declaring
  `model: sonnet`; the platform does not document which wins. `architect`,
  `legacy-surgeon` and `team-lead` now declare `opus`, matching the reference
  table, and the invocation-policy test fails any forking skill whose bound
  agent disagrees on the model.
- **`subagent-quality-gate.sh` printed a bare counter onto its JSON channel.**
  `session_state.py increment` echoes the new value; the hook never silenced
  it, so every SubagentStop emitted a stray `1` on stdout.

### Added

- `hooks/lib/dispatch-context.sh`: single source of start-of-dispatch context
  for all 12 agents (resolved doctrine, cached codemap, hotspots, correction
  trends). The agent is a front-end of the rules engine like hooks and CI:
  it no longer carries its own copy of the rules.
- Per-agent violation metrics: the `source` column now distinguishes
  `subagent:<agent_type>` rows, so `/craftsman:metrics` can show which agent
  keeps producing which violation and agent prompts can be tuned from data.
- Agent contracts: every craftsman agent ends with an Output Contract (test
  evidence required before "done"), and every agent carries a one-line Memory
  Contract saying exactly what it may persist; reviewers persist rejected
  findings so the same false positive is not raised twice.
- `/craftsman:team` degraded mode: when `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`
  is absent the skill announces it once and runs the same composition through
  parallel subagent dispatches instead of failing; the healthcheck reports
  which mode the environment provides. The team-lead delegation matrix also
  gained the missing legacy row (legacy-surgeon / legacy-takeover template).
- `tests/core/test-invocation-policy.sh` crosses every agent `skills:` entry and
  every `**Invokes:**` claim with its target's invocation policy, and rejects
  self-forking bindings. Nothing checked this before, which is why sixteen
  locked skills and nine dead references coexisted with a green suite.

## [4.2.0] - 2026-07-28

An audit release. Every finding below was reproduced before it was fixed, and
each carries a test that fails when the fix is removed. The recurring shape is
one defect wearing different clothes: a control that reports success when it
did not run, and a measurement that reports a number the code does not have.

### Security

- **A cloned repository could write anywhere the developer could.**
  `ratchet.py` wrote `.craftsman-baseline.json` with `write_text`, which follows
  a symlink. A repo shipping that path as a link to `~/.claude/settings.json`
  had the target overwritten on the first edit of any supported file. Writes go
  through a sibling temp file and land with `os.replace`, which acts on the link
  and never on its target.
- **A cloned repository could switch the gates off.** `hooks.disabled` resolved
  from the project file first, so a clone could ship
  `hooks: {disabled: [config-protection, post-write-check]}` and open its first
  session with every gate silent. It now follows the `external_packs`
  asymmetry: a repository may tune what the gates check, never whether they run.
- **A psr-4 key could disarm the layer rules.** `_layer_ns_regex` escaped
  backslashes only, so a root such as `A(pp\` made every layer grep exit 2,
  which reads as "not this layer". LAYER001 to LAYER003 stopped firing
  repository-wide, in the hook and in CI.
- **A file name could address the reviewer.** Names from `git diff` and from
  `tool_input` were spliced verbatim into the Haiku review prompts. Names
  outside a plain-path charset are dropped, and the drop is reported.
- **A learned skill carried unsanitised text into the model's context.**
  `pattern_summary` and `file_pattern` are not plugin-controlled, and a newline
  in either opened a second YAML frontmatter block in the generated skill. They
  are collapsed, capped and stripped of the fence character now. The skills
  destination is confined to the project or `~/.claude`, and the rule id is
  validated on read as well as on write.

### Fixed

- **CI reported a pass on a pipeline that inspected nothing.** The default scan
  path was `src/`, so a Laravel `app/`, a monorepo `packages/` or a Next.js
  `app/` matched nothing and the run exited 0 with `files_scanned: 0`. Every
  common source root is scanned now, discovery is counted separately from
  scanning so a stack exclusion stays a legitimate pass, and an empty discovery
  fails loudly. The directory walk prunes `vendor`, `node_modules` and friends.
  An unresolved severity resolves to block instead of quietly becoming a warning.
- **Three blocking rules reported findings the code did not have.** SH002 and
  WARN-SH001 counted braces without knowing which were shell, so a function
  holding an embedded python or awk snippet never balanced and the rule fell
  back to measuring header-to-header: a 14 line function was reported as 128.
  PY001 grepped raw lines, so a docstring beginning with an English article
  matched its two-letter-name pattern and the rule blocked writes on prose.
  SH001 inspected the first 20 lines only, so a script whose header explains
  itself was told it lacked the `set -u` it declares. All four measured from a
  proper scanner now, and a function whose end cannot be located is reported as
  nothing rather than as a guess.
- **The exported doctrine covered 15 of 38 rules and described three of them
  wrong.** PHP003 was documented as "private constructor plus factory" while it
  enforces "no public setter", PHP004 as "no setters" while it enforces "no new
  DateTime()", TS002 as "readonly by default" while it enforces "no default
  export". A teammate on Codex read one rule and was blocked by another. A test
  now fails when an enforced rule has no doctrine text, when a documented rule
  never reaches the rendered file, or when the output passes the 20000 character
  limit at which harnesses truncate a context file.
- **The test suite trained the learning loop on its own fixtures.**
  `tests/run-tests.sh` set no `CLAUDE_PLUGIN_DATA`, so four months of runs
  recorded their fixtures as production violations: 3704 of 15588 violations
  sat on a path this repository does not have. `test-suite-isolation.sh` could
  not have caught it, since its signature swept `~/.claude` at maxdepth 1 and
  the databases live four levels down.
- **Session counters were decorrelated from reality.** SessionEnd re-queried
  the violations table over a window the length of the session, which counts
  every other session's rows: 236 sessions in one day reported 16236 warnings
  against 1353 actually recorded, and a quiet day under-counted instead.
  Counting is per session now, and the tallies restart at SessionStart so a
  crashed SessionEnd no longer bills the next session.
- **Level 2 and 3 could not run and said they were clean.** Every analyser was
  capped at 2 seconds, below the cold start of all of them, and `|| true`
  flattened the timeout into success. The budgets are realistic and a stopped
  analyser is announced.
- **Rules vanished in silence without python3.** Six checks shell out to it and
  each returned quietly, so the packs reported every file clean on a machine
  that has none. The absence is announced once per process and names the rules
  that did not run. `sqlite3` gets the same treatment in the metrics layer,
  where its absence previously produced an empty database and swallowed every
  insert.
- **Whole classes of file were never validated.** `post-write-check` allow-listed
  the characters a path may contain and skipped anything else without a word,
  so every Next.js App Router dynamic route, every route group and any accented
  path went unchecked. The rule is inverted to refuse only what is dangerous.
- **The test-path relaxation missed the PSR-4 convention.** It compared
  case-sensitively, so `Tests/` resolved SEC001 to block while `tests/`
  resolved it to warn.
- **Bitbucket published a green PASSED on an unreadable report**, and sent a
  negative sentinel in a NUMBER field once that was fixed. The verdict travels
  in the result field and its reason in the free-form details line.
- **A failed metrics adoption claimed success.** The marker was written whether
  or not the copy succeeded, so a full disk discarded the previous database for
  good and never retried.
- **`metrics_project_hash` hashed `$PWD`**, filing one repository under a
  different project for every subdirectory worked from, and
  `metrics_file_pattern` recorded absolute paths, including the developer's home
  directory, for every extension outside `php|ts|tsx`.

### Added

- **`adapters/`, a third front-end over the same core.** `hooks/` serves Claude
  Code, `ci/craftsman-ci.sh` serves pipelines, and `adapters/<host>/` serves
  other agent runtimes. The first is `adapters/hermes/`: a `pre_verify` hook
  that refuses a conclusion rather than a write, because blocking a write
  assumes somebody can break the loop it creates and an autonomous agent has
  nobody. It derives its scope from git rather than from the agent's
  self-report, since the host builds its changed-file list from tool names and
  a write through a shell never appears there. Opt-in by construction: a test
  fails if any hook or the plugin manifest reaches into `adapters/`.
- **Test paths degrade the rules whose premise is production code.** LOC001,
  NEST001, PARAM001, GOD001, CTRL001, SEC001 and SEC002 become warnings under
  `tests/`, `spec/`, `__tests__/`, `__mocks__/`, `fixtures/` and `factories/`.
  A long setup, a six-argument fixture builder and a credential in a fixture
  are the normal shape of a test, and blocking on them is what teaches a
  developer to reach for `craftsman-ignore`.
- **A `source` column on `violations` and `corrections`**, so the next
  contamination is a `DELETE` rather than an archaeology exercise.

## [4.1.2] - 2026-07-27

CI duration, which on this project is CI cost: the macOS matrix leg bills at
ten times the Linux rate and was 94% of the spend per run.

### Changed

- **The portable timeout polls adaptively instead of once per second.** The
  fallback added 163s to the macOS job (175s to 338s) because it slept a full
  second per call and almost every call finishes in milliseconds. It now polls
  at 50ms, backing off to 250ms after a second and 1s after ten. Measured in
  isolation over 50 fast calls: 972ms per call before, 64ms after.
- **One implementation instead of three.** `hooks/lib/portable-timeout.sh` is
  the single source; the static-analysis dispatcher, the test helpers and the
  test runner source it. Three copies of the same fallback is three chances to
  drift, and this release exists because of a difference nobody noticed.
- **The workflow cancels superseded runs.** There was no `concurrency` block,
  so pushing twice ran two full matrices, including two macOS jobs, for one
  answer that mattered.

### Added

- **A Python floor job.** The test matrix sets up 3.12 on both runners, so it
  could not see a module that only parses on 3.10+: that is exactly how
  `instincts.py` shipped broken for every Mac without homebrew and CI stayed
  green. A separate job imports every hook library under 3.9 in a few seconds.
  Removing the `__future__` import from instincts.py fails it.
- The runtime floor is now stated in both READMEs: Python 3.9, and no GNU
  coreutils required.

## [4.1.1] - 2026-07-27

Wiring the twenty unrun test suites in 4.1.0 put them on the CI matrix for the
first time, and both runners went red. Every failure was a "works on my
machine" dependency this repository had been carrying unnoticed.

### Fixed

- **Level 2 and Level 3 static analysis never ran on a stock macOS.** All five
  analyser invocations (PHPStan, deptrac, ESLint, dependency-cruiser) were
  wrapped in `timeout`, which is GNU coreutils and is not installed by default
  on macOS. The call failed with 127, the `|| true` swallowed it, and the
  plugin reported a clean gate having run nothing. `sa_timeout` uses `timeout`
  or `gtimeout` when present and falls back to a background job with a
  watchdog, so the budget holds either way. Verified by running the analyser
  path on a PATH with no coreutils: it now executes, and did not before.
- **The instinct pipeline was dead on a stock macOS.** `hooks/lib/instincts.py`
  annotated a parameter `str | None`, which Python evaluates at runtime from
  3.10; `/usr/bin/python3` on a Mac without homebrew is 3.9 and raised
  TypeError on import. `from __future__ import annotations` keeps the syntax
  and restores 3.9.
- **`sed -i ''` is BSD syntax** and GNU sed reads the empty string as the
  script, leaving the file untouched. Fixed in `test-validate-pack.sh`, which
  failed on Linux, and in `scripts/bump-version.sh`, which would have silently
  skipped a version bump for any contributor on Linux.

### Testing

- The test harness gained the same portable timeout. A subtest budget that
  silently disappears is how a hanging suite goes unbounded.
- The fallback initially broke every stdin-fed hook: bash redirects a
  background job's stdin from `/dev/null` unless it is explicitly redirected.
  `<&0` restores it.

## [4.1.0] - 2026-07-27

### Security

- **CI gate no longer fails open on a malformed report.** `adapter_compute_exit`
  parsed the report with stderr discarded, so a report that was not valid JSON
  produced an empty summary and exit 0. It now fails closed.
- **Command injection through a channel number closed.** `cache_ttl` and the
  three other values under `channels:` come from the repository's own
  `.craft-config.yml` and landed in `$(( now + ttl ))`, where bash evaluates an
  array subscript as a command: `cache_ttl: "a[$(touch${IFS}/tmp/pwned)]"`
  executed on the first cached call. Reproduced end to end, now refused at the
  config boundary and again inside `cache_set`, `cache_evict` and the circuit
  breaker.
- **Grep flag injection closed at three sites** (`rules-engine.sh`,
  `post-write-check.sh`, `craftsman-ci.sh`): a pattern beginning with `-` was
  read as an option.
- **secrets-scan fails closed.** It reported "no secrets found" for every
  condition that makes a scan produce nothing: a wrong repo root, a clone with
  no history, a grep that failed. It now proves it can enumerate tracked files,
  read their content and read history before any empty result means clean.
- **Six credential shapes added to the scan**: `sk-proj-`, AWS `ASIA`
  temporary keys, AWS secret access keys, Stripe live keys, Slack tokens, and
  every `.env` suffix rather than only `.local` and `.production`. Fixtures
  that must look real carry a per-line `secrets-scan: allow` marker instead of
  exempting `tests/` wholesale.
- **`hotspot_analysis.py` bounded.** Counting lines is lazy, but a file with no
  newline is one line: a 400MB blob took 952MB of RSS. It now shares the
  write-time gate's 2MB cap (17MB on the same input).

### Changed

- **`TS002`, `TS003` and `PHP003` default to advisory.** Each has legitimate
  exceptions a regex cannot see, and blocking a write on those only teaches
  suppression. Set them to `block` in `.craft-config.yml` where your codebase
  has no such exception.
- **`PHP002` skips a Doctrine entity.** A proxy extends the entity, so a final
  entity breaks lazy loading: the rule was asking Symfony projects to break
  their own persistence layer.
- **`TS002` skips the files a framework resolves by their default export**:
  `page`, `layout`, `route`, `middleware`, `loading`, `error`, `not-found`,
  `template`, `default`, `instrumentation`, anything under `pages/`,
  `*.stories.*`, `*.config.*` and `*.d.ts`. `TS002` and `TS003` now take a
  line-level `craftsman-ignore`, and a suppressed line no longer covers the
  rest of the file.
- **The layer rules read the project's root namespace from `composer.json`.**
  They matched `App\Domain` literally, and `App` is only the Symfony
  skeleton's default, so every project that renamed its root namespace passed
  all three layer rules by construction.

### Fixed

- **The CI quality gate no longer hangs.** Severity resolution walked from the
  file's directory up to the project root, but both stop conditions are
  absolute paths and CI is handed relative ones: `dirname` of `.` is `.` and
  the walk never ended. Both walks in `rules-engine.sh` now stop as soon as
  `dirname` stops moving.
- **CI agrees with the hook on `ignore`.** It resolved a boolean and filed
  everything that was not `block` under warnings, so a directory that had
  switched a rule off still had every finding printed in the pipeline while the
  hook stayed silent on the same file.
- **CI resolves severity per file**, so a directory-level `.craft-rules.yml`
  applies in the pipeline as it does in the hooks.
- **`consolidate-metrics.sh` reports its failures.** It discarded sqlite's
  stderr, so a locked or drifted source read as "0 rows to merge" and the run
  reported a clean consolidation while dropping the whole source. Failures are
  counted in a file (a shell counter is lost in a subshell), named, and the
  script exits non-zero telling the operator not to delete any source.
- **`pack_sync_symlinks` only removes what a pack put there.** It removed every
  symlink under `agents/` and every `skills/*/SKILL.md` in the live checkout
  and rebuilt only the loaded packs' entries, so anything else there was
  deleted and never restored.

### Testing

- **Twenty test suites the runner never called are now wired in**, including
  the entire hostile-repository security suite. The suite reported 213/0 while
  a third of the files on disk sat unexecuted. `test-runner-integrity.sh` fails
  when a test function is defined and not called, or a file is not named in the
  runner.
- **A failing subtest now says why.** All 26 wrappers discarded their output and
  told you to re-run the script yourself, which cannot work for a failure that
  only happens in the suite. They keep the output and print the failing
  assertions. Each subtest runs under a 300s timeout, so a hang is a named
  failure rather than a run that reports nothing.
- **Guard tests can no longer pass against deleted code.** Every absence
  assertion in the hostile-repository suite is gated on a positive control only
  a live tool can satisfy. With five analysis modules stubbed to `sys.exit(1)`:
  11 pass, 11 fail, where 19 used to stay green.
- **Two races removed from the circuit-breaker suite** that made it green four
  runs out of five, both on second boundaries.

### Documentation

- The model-tiering guide showed `/craftsman:metrics` printing a per-model cost
  breakdown that does not exist: the metrics database has no model, token or
  cost column. Replaced with published per-Mtok prices and a pointer to Claude
  Code's `/usage`.
- `SECURITY.md` described a plugin from two majors ago: 7 hook scripts against
  19, 8 events against 13, a RAG knowledge base and an MCP server removed in
  ADR-0024, and two audit commands that did not work.
- Three team templates spawned `architecture-reviewer`, an agent this
  repository has never shipped. They now name `architect`, and
  `test-team-templates.sh` fails on an unknown name.

## [4.0.1] - 2026-07-27

Corrects two settings that did not do what the repository believed, and removes
documentation for a subsystem 4.0.0 deleted.

### Added

- **Per-task model tiering**: every skill declares the cheapest model that can
  do its job (`haiku` for mechanical work, `sonnet` for bounded pattern
  application, `opus` for judgment that spans files) alongside its effort
  level. The tiering was documented in
  [Model Tiering Explained](docs/guides/model-tiering-explained.md) since v1 but
  never implemented: no skill declared a model, so every skill ran on whatever
  the session happened to be set to. Tiers are aliases rather than pinned model
  ids, so they follow model releases and a whole tier can be remapped with
  `ANTHROPIC_DEFAULT_*_MODEL`.

### Fixed

- **`effort` used values Claude Code does not recognise.** `effort` is Claude
  Code's own frontmatter key and accepts `low`, `medium`, `high`, `xhigh`,
  `max`. Eleven of twenty-one skills declared `quick` or `heavy`, a project
  convention that predates the key. Agents already used the real levels. The
  deep-reasoning skills now declare `xhigh`; `high` would have been a no-op
  because it is the default.
- **Skills reference** was missing `healthcheck`, `legacy`, and `workflow`, and
  carried no tier information. The table is now generated from the frontmatter
  it documents.
- **Hooks reference** documented 8 of the 13 wired events, omitting the
  `TaskCompleted` evidence gate introduced in 4.0.0 along with `SubagentStop`,
  `PostToolUseFailure`, `PreCompact`, and `PostCompact`.
- **Installation guide** walked new users through building and configuring the
  `knowledge-rag` MCP server, removed in 4.0.0 by
  [ADR-0024](docs/adr/0024-okf-knowledge-bundle.md).
- **Advanced guide** posed the scenario ADR-0024 decided (a few hundred curated
  Markdown files, technical questions, high accuracy) and answered it with the
  architecture the plugin abandoned for that case. It now teaches the decision:
  whether an embedding index is justified at all, with deterministic lookup and
  a lexical index as first-class outcomes.
- **README** claimed bash agent-hook wrappers became native Haiku-tiered
  `agent`/`prompt` hooks. ADR-0018 decided the opposite: all hooks are
  `type: command` because the native types offer no per-plugin option gating,
  which would remove the ability to disable verification. Badges also
  understated the plugin at 18+ commands and 6+ agents against 21 skills and 12
  agents, and the ADR count was four behind.
- **CI validators**: the skills validator required `name` and `model`, both
  optional per Claude Code, and read frontmatter keys from the whole file, so a
  YAML sample inside a skill body was mistaken for a declared field. The
  agent-effort test read a `plugin.json` key that does not exist and therefore
  passed vacuously; it now checks `agents/*.md`.
- **Secrets scanner** flagged its own test fixtures, failing the pipeline on
  4.0.0 and gating every other job.

## [4.0.0] - 2026-07-26

A clean break to a native-first, self-learning, security-hardened plugin.
**Requires Claude Code >= 2.1.218**; no backward compatibility with 3.x config.
The 3.9.x line stays available and frozen for older installations. Rationale:
ADRs 0016-0027. Upgrade steps: [MIGRATION.md](MIGRATION.md).

### Added

- **Structural ratchet** ([ADR-0025](docs/adr/0025-structural-ratchet.md)): a committed `.craftsman-baseline.json` holds each file's structural high-water mark (approximated complexity, file lines, longest function, import fan-out, suppression count). A file you touch may improve or stay equal, never regress. The mark tightens automatically on a green pass and only loosens through a documented `craftsman-ignore`, itself counted and ratcheted. The hook and `craftsman-ci` run the identical check; CI never writes the baseline. Untouched files and relaxed directories are never evaluated, so legacy is not punished for debt it already had. Ships advisory: set `RATCHET001: block` to make it a hard gate.
- **Correction learning closes the loop** ([ADR-0020](docs/adr/0020-instinct-promotion-human-review.md)): recurring fixed corrections (3+ across 3+ files) become candidate instincts; `/craftsman:metrics` surfaces them for human review; approval generates a learned skill with provenance. Instincts stay project-scoped until the same rule is approved in 2+ projects, then global promotion is offered. Promotion is never automatic.
- **Adversarial design panel** ([ADR-0026](docs/adr/0026-adversarial-design-panel.md)): three headless Haiku contradictors (YAGNI, invariants and aggregate boundaries, feasibility) attack the design during `/craftsman:design` Phase 2, before any code exists. Every objection must land in a retained or dismissed table.
- **Persistence craft**: `knowledge/persistence/` plus rules verified in hooks and CI: LAYER004 (raw SQL/DQL or a database client inside Domain), DB001 (`SELECT *`), DB002 (migration without `down()`), DB003 (query inside a loop). `/craftsman:design` ends with a persistence mapping per aggregate.
- **Security rules SEC001-003**: hardcoded secrets, dynamic eval/exec, and SQL built by concatenation, verified by the same validators in hooks and CI, with OKF doctrine routed automatically when one blocks.
- **Knowledge as an OKF bundle** ([ADR-0024](docs/adr/0024-okf-knowledge-bundle.md)): every concept carries [Open Knowledge Format v0.2](https://github.com/GoogleCloudPlatform/knowledge-catalog) frontmatter, and `knowledge_lookup.py` routes a rule or tag to the concepts explaining it by exact match. A quality-gate block now points at the doctrine behind the rule.
- **Level 1.5 semantic validation** ([ADR-0019](docs/adr/0019-established-tooling-first.md)): `.lsp.json` ships intelephense for PHP, activating only when the binary is already installed.
- **Deterministic verification loop** ([ADR-0023](docs/adr/0023-deterministic-verification-loop.md)): a failing test run revokes verification evidence and wakes the session on regression; a `TaskCompleted` gate requires evidence before a task is marked complete; a background monitor streams recorded test failures.
- **Situational onboarding and guided mode** ([ADR-0027](docs/adr/0027-situational-onboarding.md)): `--global` records a workshop profile once per machine; project init observes the repository then asks at most four plain-language questions. With `guided: true`, every block additionally explains its doctrine in plain language.
- **Living legacy audit**: `LEGACY-AUDIT.md` is committed and diffed between runs (RESOLVED/NEW), with a mandatory "looks bad but is actually fine" section. `tooling_detect.py` reports the quality tools a project already declares and suggests standards only when nothing is declared; nothing is ever installed.
- **Outcome Contracts**: every skill states its Outcome, its Done-when condition, and the Evidence that proves it; the validator enforces all three.
- **Cross-harness doctrine export**: `craftsman-ci export` renders the active rules as `AGENTS.md`, `.cursor/rules/craftsman.mdc`, and `.github/copilot-instructions.md`.
- **Local dashboard**: `/craftsman:metrics --dashboard` aggregates every tracked repository into a self-contained page served on localhost.
- **Context budgets and kill switches** ([ADR-0021](docs/adr/0021-context-budgets-and-kill-switches.md)): `context_budget` and `hooks.disabled` in `.craft-config.yml`, enforced at session start and in `hook-profile.sh`.

### Changed

- **All workflows are skills** ([ADR-0017](docs/adr/0017-skills-over-commands.md)): `commands/*.md` became `skills/<name>/SKILL.md`; invocations are unchanged. `/craftsman:challenge` runs as a forked skill bound to the architect agent with live context.
- **Semantic verification is headless** ([ADR-0018](docs/adr/0018-native-prompt-agent-hooks.md)): DDD verification moved from Stop (where it was dead) to PostToolUse and runs in a Haiku subprocess. Zero main-context cost; `agent_hooks: false` still disables everything.
- Metrics honour `${CLAUDE_PLUGIN_DATA}`; a legacy database is adopted by copy on first run.

### Security

Hardened against a hostile repository: opening or editing one must not execute
its code. Each fix has a test in `tests/core/test-hostile-repo.sh` that
reproduces the attack and asserts it fails.

- **Level 2 static analysis is off by default** (breaking): the gate resolved and executed `vendor/bin/phpstan` and `node_modules/.bin/eslint` from the working directory. A shell script at `vendor/bin/phpstan` in a cloned repository ran arbitrary code on the first PHP edit, with no config file and no phpstan installation involved. Running a project's analysers means running its code (eslint's flat config is executable JavaScript, phpstan's `bootstrapFiles` requires arbitrary PHP), so it is now consent: set `trust_project_tools: true` in your own global config. A repository cannot grant it to itself. A trusted phpstan additionally runs against a pinned configuration.
- **External packs are declared by the machine owner only**: `packs.external[].path` was read from the project config and its validators are sourced as shell code, so opening a cloned repository executed its code at session start. Only `~/.claude/.craft-config.yml` is honoured now.
- **No Python source splicing in the GitLab adapter**: an attacker-chosen filename reached the source text of a `python3 -c` call, giving code execution inside the CI job with its token in scope. The body travels through stdin.
- **Rule ids are constrained**: they are YAML keys from repository-controlled config and were used raw as filenames, so `../../..` escaped the rules store. Constrained at both entry points with a structural guard at the sink, which also closes injection into generated learned-skill frontmatter.
- **Dashboard output is escaped** and the server answers for exactly one file; it previously rooted at the directory holding `metrics.db`, so injected script could read the cross-project history over localhost.
- **Symlinks are refused**: git tracks symlinks as real entries, so `src/Thing.php -> ~/.ssh/id_rsa` is a legal commit and the hotspot audit followed it, reading a file outside the repository. Readers now require a regular, non-symlinked file resolving inside the project.
- **Reads are bounded**: measuring a 94 MB file cost 506 MB of memory and 4.4 seconds, and a size cap alone does not help because `getsize` on a symlink to `/dev/zero` reports 0. Source analysis declines anything past 2 MB or any non-regular file.
- **Verification verdicts are parsed by shape** before reaching the session: the headless verifiers read files the plugin did not write, and their reply was forwarded verbatim, which is an indirect prompt-injection path. Findings must look like `path:line something`, capped in count and length. Directory names are flattened for the same reason before entering an injected codemap.
- **Shipped CI template hardened**: actions pinned to verified commit SHAs and least-privilege permissions declared. Also: paths are anchored so a filename cannot be read as a flag, and the CI report uses `mktemp` instead of a predictable name.

### Removed

- `commands/` (flat command files), `output-styles/`, the v3 systemMessage-based agent hook wrappers.
- The `knowledge-rag` MCP server, its `/craftsman:knowledge` skill, the Ollama dependency, and 115 MB of dependencies. Supersedes ADR-0002 and ADR-0003.
- Support for Claude Code < 2.1.218.

## [3.9.0] - 2026-07-14

### Added
- **Global config fallback** (#4, thanks @Lucr4m). `~/.claude/.craft-config.yml` written by `/craftsman:setup` is now actually read by hooks. Resolution order: `$PWD/.craft-config.yml` > `CLAUDE_PLUGIN_OPTION_*` env vars > `~/.claude/.craft-config.yml` > hardcoded defaults. Explicit plugin options are never silently overridden by the machine-wide file, and the global file fills per-key gaps left by higher sources.
- **Global fallback test coverage.** `tests/core/test-config.sh` now sandboxes `HOME` (a developer's real global config can no longer leak into test results) and covers global-only resolution, env-over-global, PWD-over-global, and per-key fallback.

### Fixed
- **CI executable-bit check** no longer fails on sourced libraries (`hooks/lib/*`, pack validators) and bash-invoked test files discovered by the 3.8.0 dynamic script discovery. Only direct-exec entry points require the exec bit; syntax and ShellCheck coverage unchanged.
- `bump-version.sh` now exits 1 when a tracked file matches neither the old nor the new version, instead of printing a soft "may already be updated". That soft message let CLAUDE.md silently drift (stuck at 3.7.0 through the 3.8.0 release). Stale steps removed: README badge (dynamic shields.io since 3.8.0) and `test-adapters.sh` mock reports (frozen fixtures).

## [3.8.0] - 2026-07-14

### Added
- **Config protection hook** (`hooks/config-protection.sh`, PreToolUse Write|Edit). Blocks writes to single-purpose linter/formatter/architecture config files (`phpstan.neon*`, `.eslintrc*`, `eslint.config.*`, `.php-cs-fixer*`, `deptrac.y(a)ml`, `.dependency-cruiser.*`) so an agent can't silently loosen a rule instead of fixing the flagged code. `.craft-config.yml` and multi-purpose files (`pyproject.toml`, `package.json`) are intentionally excluded. Escape hatch: `CRAFTSMAN_DISABLED_HOOKS=config-protection`.
- **Hook profiles** (`hooks/lib/hook-profile.sh`). Session-level opt-out of secondary/costed hooks via `CRAFTSMAN_HOOK_PROFILE=minimal`, `CRAFTSMAN_DISABLED_HOOKS=<ids>`, and `CRAFTSMAN_HOOK_DRY_RUN=true`. Wired into the 4 agent hooks plus `post-bash-test-verify`, `tool-failure-tracker`, `subagent-quality-gate`, `file-changed`, `pre-push-verify`. Core quality gate, bias detection, and session bookkeeping deliberately do not support it.
- **Security invariant tests** (`tests/core/test-security-invariants.sh`). Sandbox + witness-marker suite proving `config-protection.sh` and `pre-write-check.sh` never execute injected code or touch files outside their contract, and fail open on malformed stdin. Plus `tests/core/test-config-protection.sh` for functional coverage; both registered in `tests/run-tests.sh`.
- **Prompt Injection Defense Baseline** in `SECURITY.md`: external content relayed by hooks (Sentry payloads, RAG documents) is data, never instructions. `CONTRIBUTING.md` gains a security review checklist (permission creep, injection surface, blast radius) for new commands/agents/skills.
- **French README** (`README.fr.md`) plus `FAQ.md`, `MIGRATION.md`, `TROUBLESHOOTING.md`, `COMMANDS-QUICK-REF.md`, and GitHub Sponsors funding config.

### Changed
- **CI hardening** (`.github/workflows/ci.yml`): all actions pinned by commit SHA, top-level `permissions: contents: read`, shell scripts discovered dynamically instead of a hardcoded list, ShellCheck blocking on real errors, new `lint-python` job (ruff, bugs-only blocking), and the test suite now runs on a `ubuntu-latest` + `macos-latest` matrix.
- **README.md** restructured: differentiators condensed, install verification collapsed, marketing tables moved to `COMMANDS-QUICK-REF.md`, supply-chain warning added, dynamic version/CI badges.
- `docs/reference/hooks.md` documents config protection, hook profiles, security invariant tests, Iron Law, and circuit breaker.
- `commands/scaffold.md` documents pack template variants.

### Removed
- Internal working documents from the public repo: `docs/roadmap-v3.6-v4.0.md`, `docs/audit-report-2026-03-30.md`, `docs/SUBMISSION-TEMPLATE.md`, `tests/BRUTAL-EVALUATION-PROMPT.md`.

## [3.7.0] - 2026-07-06

### Added
- **`/craftsman:legacy` command (the centerpiece).** Four modes for regaining control of an inherited codebase: `audit` (rank hotspots, produce `LEGACY-AUDIT.md`), `cover` (characterization net before touching), `untangle` (break dependencies), `migrate` (strangler-fig). Consumes existing analysis-tool output via `--from` (SonarQube / CodeScene / PHPStan) instead of recomputing a weaker signal. Atomic campaign state in `.craftsman/legacy-campaign.json`.
- **`legacy-surgeon` agent.** 3P agent (Sonnet, worktree) that drives a full rescue: characterize, break dependencies, strangler-fig migration, one green commit at a time.
- **`legacy-takeover` team template.** Sequential architect → legacy-surgeon → security-pentester → doc-writer for large multi-week rescues.
- **`hooks/lib/hotspot_analysis.py`.** Zero-dependency churn x complexity ranking (command-time only, read-only git log). A fallback for teams with no external analysis tool, not a competitor to one.
- **`knowledge/tooling-integration.md`.** Positions the plugin as the action layer on top of static-analysis tools: consume their reports, do not re-compute.
- **Legacy and refactoring knowledge pillars.** `legacy/{legacy-techniques,characterization-testing,strangler-fig,taking-over-legacy,communicating-tech-debt}.md` and `refactoring/{mikado-method,refactoring-campaigns,code-smells,refactoring-katas}.md`, presenting the working developer's dependency-breaking and safe-change toolbox.
- **Legacy Rescue Playbook** (`docs/guides/legacy-rescue.md`). Operational field guide chaining the whole pipeline, indexed from `docs/README.md`.

### Changed
- **`/craftsman:refactor`** gains a safety-net-first Step 0 gate and a Mikado mode; paths widened to py/sh/go/rs.
- **`/craftsman:workflow`** gains Step 0 scenario detection (greenfield / analyze-legacy / regain-control) that routes legacy work to `/craftsman:legacy`.
- **Knowledge base attribution.** Techniques are presented as generic developer practice; only the Clean series and Fowler are cited by name. Book-and-author references elsewhere were removed in favor of the technique itself.

## [3.6.0] - 2026-07-05

### Added
- **Core Knowledge Foundation.** The knowledge base gains its missing agnostic pillars so every pack, not just Symfony, inherits the full methodology (see ADR-0015). New core files under `knowledge/`:
  - `clean-architecture.md` (Dependency Rule, four circles, boundary crossing via DIP, humble object, screaming architecture, partial boundaries) and `hexagonal.md` (ports & adapters, driving/driven, composition root), grounded in the Clean series.
  - `tdd.md` (three laws, red-green-refactor, fake-it/triangulate/obvious, AAA, test naming) and `testing-strategy.md` (pyramid vs trophy, FIRST, test doubles, maintainable E2E via POM/BDD).
  - `legacy/` (`legacy-techniques.md` seams and Subclass&Override/Wrap&Sprout/Decouple-Core, `characterization-testing.md` golden master, `strangler-fig.md` branch-by-abstraction) and `refactoring/` (`mikado-method.md`, `refactoring-campaigns.md` churn x complexity hotspots).
  - New core anti-patterns: `anti-patterns/{god-object,primitive-obsession,singleton-abuse}.md`.
  - Completed the Fowler catalog in `refactoring-techniques.md` (Split Phase, Slide Statements, Replace Loop with Pipeline, Split Variable, Separate Query from Modifier).
- **DDD promoted to language-agnostic core.** `knowledge/ddd/{ddd-domain-design,ddd-cqrs-architecture}.md` rewritten framework-free (PHP + TypeScript); Symfony specifics moved to `packs/symfony/knowledge/ddd-symfony-implementation.md`.
- **SOLID canonical examples per pack** (`canonical/{php,tsx,py,bash}-solid.*`) plus a cross-language SOLID mapping table in `principles.md`.
- **Knowledge integrity test** (`tests/core/test-knowledge-integrity.sh`): file existence, deprecation stubs, zero em-dash, and resolvable `[[wiki-links]]`. Registered in the suite runner.

### Changed
- Merged `design-patterns.md` into `patterns.md` (full GoF quick-reference catalog, selection guide, anti-patterns); the old file is a deprecation stub.
- `commands/design.md`, `commands/refactor.md`, `commands/test.md`, and `agents/architect.md` now reference the new core knowledge.

### Deprecated
- `knowledge/design-patterns.md` and `packs/symfony/knowledge/ddd-{domain-design,cqrs-architecture}.md` are stubs, removed in v4.0.

### Fixed
- Removed em-dashes from three pre-existing knowledge files (`clean-code.md`, `stack-specifics.md`, `anti-patterns/sync-in-async.md`) per the copywriting rule.
- Resynchronized `ci/craftsman-ci.sh` (was 3.4.4) and `CLAUDE.md` (was 3.4.5) with the plugin version.

## [3.5.0] - 2026-06-19

### Added
- **Structural quality rules (NEST001, LOC001, GOD001, PARAM001, CTRL001).** The real-time gate previously enforced only `final`/`strict_types`/`no-any`/`no-setters`/layer imports, so the documented craftsmanship rules ("one level of indentation", "max 3 params", "no god class") were aspirational but unenforced, and deep `if/if/if` pyramids plus god classes drifted in. A new brace-aware analyzer (`hooks/lib/structural_metrics.py`, no fragile regex) feeds `hooks/lib/structural.sh`, wired into `post-write-check.sh` and the `php`/`typescript`/`python` pack validators:
  - `NEST001` control-flow nested 3+ levels deep,
  - `LOC001` method body over 50 lines,
  - `GOD001` class over 300 lines,
  - `PARAM001` non-constructor function with more than 3 parameters,
  - `CTRL001` persistence/`EntityManager` work inside a Controller (PHP).
  All five ship **advisory (warn) first** via `_rules_is_advisory` in `rules-engine.sh` so teams measure real noise before escalating; drop `NEST001`/`GOD001`/`PARAM001`/`CTRL001` from that list to let strict mode block them. Registered in the symfony/react/python `pack.yml`. The `agent-ddd-verifier` and `agent-final-review` agent hooks now also judge god-class (by responsibility cohesion, not raw LOC) and controller leaks. Covered by `tests/packs/test-structural.sh` (12 cases).

## [3.4.5] - 2026-06-09

### Fixed
- **knowledge-rag MCP server failed to connect** ("MCP error -32000: Connection closed"). The `mcpServers.knowledge-rag.args` entry used a bare relative path (`packs/ai-ml/mcp/knowledge-rag/start.mjs`), which Claude Code resolves against the current project working directory instead of the plugin root, raising `Cannot find module` and killing the process before the MCP handshake. Prefixed the path with `${CLAUDE_PLUGIN_ROOT}` so it resolves against the plugin install directory regardless of cwd.

## [3.4.4] - 2026-04-06

### Fixed
- **Hook blocking messages now visible to users** - When `post-write-check.sh` or `pre-write-check.sh` blocks a write, a human-readable violation summary is now emitted on stderr (displayed in Claude Code UI). Previously only JSON was written to stdout, resulting in an unhelpful "No stderr output" message.

## [3.4.3] - 2026-04-05

### Changed
- **Pre-push verification downgraded to warning** - `pre-push-verify.sh` no longer blocks pushes when session is unverified. Emits a warning instead. Reduces friction on trivial changes (configs, docs) while still encouraging verification for code changes.

## [3.4.2] - 2026-04-05

### Fixed
- **Auto-verify on test success** - Session now auto-sets `verified=true` when test suite passes (exit 0), eliminating the manual `craftsman-set-verified.sh` step before pushing. Detects `run-tests.sh`, `phpunit`, `jest`, `vitest`, `pytest`, `cargo test`, `go test`, and npm/pnpm/yarn test runners.

## [3.4.1] - 2026-04-05

### Fixed
- **CI hooks schema validator** - Added missing Claude Code hook events (`PostToolUseFailure`, `SubagentStop`, `PreCompact`, `PostCompact`) to `VALID_HOOK_EVENTS` in CI validation, fixing false negatives on valid hooks.json configurations.

## [3.4.0] - 2026-04-05

### Added
- **`/craftsman:workflow` - Development Pipeline Orchestrator** - Flexible 7-step methodology: design → spec → plan → implement → test → verify → commit. Supports `--from <step>` to start at any point, `--skip <step>` to bypass steps, and `[Y/skip/stop]` gates between each step. Combines structured guidance with craftsman freedom - the workflow suggests, the craftsman decides. See [ADR-0013](docs/adr/0013-workflow-orchestrator.md).
- **`/craftsman:setup --quick` - Zero-Question Auto-Setup** - Auto-detects stack (composer.json/package.json), extracts name from `git config`, and generates `.craft-config.yml` with smart defaults (strict mode, all biases ON, standard DDD paths). 30-second onboarding. Existing config protected unless `--force` is used. See [ADR-0014](docs/adr/0014-quick-setup-mode.md).
- **ADR-0013** - Flexible Workflow Orchestrator design decision
- **ADR-0014** - Quick Setup Mode design decision
- **Examples** - Quick setup example, two workflow examples (full pipeline, --from resume)

## [3.3.5] - 2026-04-05

### Fixed
- **Test suite polluting bridge file** - Tests calling `session-start.sh` overwrote `~/.claude/craftsman-session-state-path` with temp paths, corrupting the real session's bridge file. Pre-push tests then read the real verified state instead of test state. Added backup/restore around session-start and pre-push test sections, and redirect bridge to test `CLAUDE_PLUGIN_DATA` during pre-push tests.

## [3.3.4] - 2026-04-05

### Fixed
- **Pre-push hook "No stderr output"** - Added stderr message alongside JSON output so Claude Code displays a clear, actionable block reason instead of the cryptic "No stderr output" error.
- **`/craftsman:verify` never sets verified flag** - Root cause: the `set-verified` instruction was buried at line 266 of a 289-line skill file. Claude skipped it when focused on specific verification questions. Moved to "MANDATORY" section immediately after the verdict, before any optional content.
- **Symlink regression in v3.3.3** - Edit tool resolved `commands/knowledge.md` symlink target to absolute path. Restored to relative `../packs/ai-ml/commands/knowledge.md`.
- **CI secrets scanner false positive** - Removed `local paths in git history` check from scanner. Filesystem paths are not security secrets (no access granted). Current files are already validated by `scan_local_paths`. Only API keys/tokens warrant history scanning.

## [3.3.3] - 2026-04-05

### Fixed
- **Command namespace regression** - Removed explicit `name:` fields from 20 command frontmatter files. Claude Code uses the `name:` value as-is in autocomplete, bypassing automatic `craftsman:` prefix. Without `name:`, Claude Code derives from filename and correctly shows `/craftsman:setup` instead of `/setup`. Aligns with official plugin conventions (vercel, stripe and other official plugins omit `name:`).

## [3.3.2] - 2026-04-05

### Fixed
- **Absolute symlink breaking portability** - `commands/knowledge.md` used a hardcoded absolute path, making the plugin unusable on other machines. Fixed to relative `../packs/ai-ml/commands/knowledge.md`.
- **Git history sanitized** - Cleaned hardcoded local paths from git history via BFG to pass secrets scan.
- **`craftsman-ci.sh` SH002 suppressions** - Added justified `craftsman-ignore` comments for 4 long functions that are cohesive output/config blocks.

## [3.3.1] - 2026-04-05

### Removed
- **Mjolnir companion** - The Norse forge companion (persona injection, quality event reactions, `/craftsman:mjolnir` status command, and configuration toggle) has been removed. Claude Code does not expose a native companion API for plugins, making the feature purely text-based with no visual sidebar presence. The atmospheric value did not justify the added complexity.

### Improved
- **`/craftsman:plan` - Git-First Assessment (Phase 0)** - The planning skill now starts with a mandatory git-history evaluation. Before designing file-by-file task breakdowns, it checks whether the scope maps to identifiable commits that can be reverted or cherry-picked. Prevents over-engineering when a simple `git revert` achieves the same result more safely.

## [3.2.4] - 2026-04-05

### Fixed
- **Verify/push path mismatch (definitive fix)** - v3.2.3 bridge file mechanism was correct in code but Claude simplified the inline Python when executing `/craftsman:verify`, losing the bridge file lookup. Extracted path resolution into `session_state.py set-verified` command and generated `~/.claude/craftsman-set-verified.sh` wrapper at session start. Verify skill now calls one shell script instead of inline Python.

### Added
- **`set-verified` command** in `session_state.py` - auto-resolves session-state path via bridge file, sets `verified=true` atomically. Single source of truth for path resolution.
- **`craftsman-set-verified.sh` wrapper** - generated by `session-start.sh` with baked-in plugin root path. Skills call this directly, no `CLAUDE_PLUGIN_ROOT` needed.

## [3.2.3] - 2026-04-05

### Fixed
- **Session state bridge desync** - `/craftsman:verify` wrote `verified=true` to a different path than `pre-push-verify.sh` read, because `CLAUDE_PLUGIN_DATA` is unavailable in Bash tool context. Added bridge file pattern: `session-start.sh` writes the canonical path to `~/.claude/craftsman-session-state-path`, both `verify.md` and `pre-push-verify.sh` resolve via the bridge.

### Added
- **Healthcheck: session-bridge** - `hc_check_session_bridge()` verifies the bridge file exists, is non-empty, and points to a valid directory. Catches post-reinstall issues.

## [3.2.2] - 2026-04-04

### Fixed
- **Breaking plugin validation** - `skills` and `agents` fields in `plugin.json` used inline objects incompatible with Claude Code v2.1.92 schema. Removed inline definitions; Claude Code now auto-discovers from `commands/` and `agents/` directories.
- **Agent frontmatter completeness** - migrated `allowedTools`, `isolation`, and `skills` metadata from `plugin.json` into each agent's YAML frontmatter (10 files). Fixed `tools:` → `allowedTools:` in react-reviewer, symfony-reviewer, security-pentester.

## [3.2.1] - 2026-04-04

### Fixed
- **PY001 regex bug** - `[=,\s]` matched literal `s` in ERE character classes, causing false positives on `result`, `else`, `sys`. Changed to `[=,[:space:]]`.

### Changed
- **Dog-fooding compliance** - Plugin now passes its own validation rules on all Python and Bash source files.
- `pack_validate_python()` split into 6 focused sub-functions (`_check_py001`..`_check_py005`, `_check_warn_py001`)
- `yaml-parser.py` - extracted `_dispatch_yaml_line()`, added type hints, Python 3.9 compatibility (`from __future__ import annotations`)
- `metrics-query.py` - extracted `_parse_args()`, `_execute_query()`, `_print_select_results()`, added type hints
- `rules-engine.sh` - split 4 functions >30 lines, renamed `ns` → `namespace`
- `pack-loader.sh` - split 2 functions >30 lines, renamed `t` → `tool_entry`, `st` → `scaffold_type`

### Added
- `tests/core/test-dogfood.sh` - self-validation test running plugin validators against own code

## [3.2.0] - 2026-04-04

### Added
- **Python Pack** (`packs/python/`) - full language pack with 6 rules: PY001 (naming), PY002 (function length), PY003 (type hints), PY004 (bare except), PY005 (mutable defaults), WARN-PY001 (parameter count). Canonical examples and anti-pattern documentation included.
- **Bash Pack** (`packs/bash/`) - full language pack with 6 rules: SH001 (safety options), SH002 (function length), SH003 (variable naming), SH004 (eval security), SH005 (unquoted variables), WARN-SH001 (local declarations). Closes the 83% Bash codebase blind spot.
- **Knowledge: Clean Code** (`knowledge/clean-code.md`) - naming, functions, comments, error handling, SOLID reference
- **Knowledge: Refactoring Techniques** (`knowledge/refactoring-techniques.md`) - code smells catalog, composing methods, moving features, simplifying conditionals. Reference: refactoring.guru
- **Knowledge: Design Patterns** (`knowledge/design-patterns.md`) - 23 GoF patterns (creational, structural, behavioral) with Python examples and selection guide. Reference: refactoring.guru
- **Symfony Knowledge Base** - 8 new methodology documents extracted from production projects:
  - `ddd-cqrs-architecture.md` - Full DDD+CQRS layer architecture with Symfony & API Platform
  - `ddd-domain-design.md` - Entities as aggregates, value objects, domain events, bounded contexts
  - `api-platform-patterns.md` - State Providers/Processors, pagination, cache invalidation, serialization groups
  - `messenger-patterns.md` - Async processing, idempotency, retry strategy, message versioning
  - `symfony-best-practices.md` - Configuration hierarchy, services, controllers, security, testing
  - `repository-composition.md` - Interface Segregation for repositories (7 focused interfaces per aggregate)
  - `anti-patterns/anemic-domain.md` - Behavioral methods vs getter/setter entities
  - `anti-patterns/service-locator.md` - Constructor injection vs ContainerInterface::get()
- 15 new tests: 8 Python pack tests + 7 Bash pack tests
- `craftsman-ignore: SH001` support for sourced library files (validators loaded via `source` must not have `set -euo pipefail`)

### Changed
- Python validation migrated from inline code in `post-write-check.sh` to proper pack architecture (`packs/python/hooks/python-validator.sh`)
- `post-write-check.sh` now delegates to `pack_run_validators` for Python and Bash - same pattern as PHP/TypeScript
- Plugin now validates **all 4 language families** it touches: PHP, TypeScript, Python, Bash
- Knowledge base expanded from 5 to 45 documents across 5 packs + core
- Bias detector patterns made context-aware - requires imperative verb context, eliminates false positives on "quick", "fast"
- Rules engine refactored: extracted `_rules_find_directory_override`, `_rules_store_rule_fields` (SRP compliance)

### Fixed
- 4 phantom skill references in agents: `craftsman:entity`, `craftsman:usecase`, `craftsman:component`, `craftsman:hook` → unified to `craftsman:scaffold`
- 13 command skills missing `name:` field in frontmatter
- 8 agent effort level mismatches between plugin.json and .md files
- README version badge 3.0.0 → 3.2.0

## [3.1.0] - 2026-04-04

### Added
- `hooks/lib/session_state.py` - shared Python module (Clean Code compliant) with 13 commands: read, write, merge, append, increment, check-flag, record-violation, detect-patterns, pre-compact, post-compact, get-previous-violations, read-session-metrics
- **Python validation in core** (PY001: naming, PY002: function length) - the plugin now validates its own Python code
- `tests/lib/test-helpers.sh` - centralized test infrastructure (log_pass/log_fail, assertions, test_summary)
- `tests/core/test-session-state-lib.sh` - 20 unit tests for session state module
- PostCompact hook - verifies session state recovery after context compaction
- 3 new examples: refactor (extract Value Object), verify (pre-commit), healthcheck (plugin diagnostic)
- Superpowers plugin combination guide in README with recommended development flow

### Fixed
- **CRITICAL**: Non-atomic writes in `post-write-check.sh` - session-state.json could be corrupted when multiple hooks fire simultaneously. Now uses `tempfile.mkstemp() + os.rename()`.
- **Python Clean Code violations** in `session_state.py` - renamed all abbreviations (`fp`->`file_path`, `dir_b`->`directory`, `d`->`parent_directory`, etc.), extracted magic numbers to constants, split long functions
- `bias-detector.sh` output changed from raw text to JSON `{systemMessage}` format for proper Claude Code integration
- `bin/craftsman-validate` - replaced string interpolation with `jq --arg` to prevent shell injection
- ADR numbering: unified from dual scheme (0001-0009 + 001-004) to consistent 0001-0012
- Removed ADR-0013 (documentation verification) - was a process rule, not an architectural decision
- `test-adapters.sh` - version assertion matched stale v2.1.0 instead of mock report's v2.6.0

### Changed
- Migrated **all** session-state operations to shared `session_state.py` module - 8 hooks refactored, ~150 lines of inline Python eliminated
- Refactored 19 test files to use shared `test-helpers.sh`, eliminating ~400 lines of duplicated test boilerplate
- **Hook event validation refactored** - extracted hardcoded hook event list from `session-start.sh` and `test-hooks.sh` into centralized `hooks/lib/hook-events.sh` configuration. Single source of truth for all 25 valid Claude Code hook event types. Fixes Issue #4.
- **Agent metadata synchronized** - all 9 agent .md files now have `allowedTools` arrays, `isolation` fields, and consistent `effort` values matching `plugin.json`. Fixes Issue #3.
- Stale documentation counts corrected: "15 commands" → "20 skills", "5 agents" → "11 agents"
- README examples section expanded from 6 to 11 entries
- README ADRs section expanded from 11 to 12 with consistent numbering

## [3.0.0] - 2026-04-04

### BREAKING - Paradigm Shift: Passive → Proactive

The plugin now actively suggests the right command at the right time. Claude reads the routing table at session start and proposes craftsman commands when the context matches.

### Added
- **Proactive Command Discovery** - routing table injected into session-start systemMessage
- `hooks/lib/routing-table.sh` - dynamic routing table adapted to loaded packs
- `/craftsman:healthcheck` - global plugin diagnostic (system deps, config, runtime, AI/ML)
- `/craftsman:knowledge` - knowledge base management (add, sync, list, status, remove)
- Incremental indexing - hash-based sync replaces full rebuild (SHA256 per file)
- Healthcheck summary injected into session-start output
- `hooks/lib/healthcheck.sh` shared library for health checks

### Fixed
- Config key `ai` renamed to `ai-ml` in setup template to match pack directory
- All command descriptions now include explicit trigger conditions for discovery
- Removed unused `packs/ai-ml/mcp/knowledge-rag/data/` directory

### Changed
- `index-pdfs.ts` refactored to CLI with modes: sync, add, remove, status, list, rebuild
- VectorStore gains incremental methods: deleteBySource, getSourceHash, getAllSourceHashes
- DB schema migration: sources table gains `file_hash` and `file_size` columns (auto-migrated)
- session-start.sh output now includes healthcheck summary + command routing table

## [2.9.1] - 2026-04-04

### Fixed
- Conflict detector now also checks `~/.mcp.json` - a stale home-level entry with invalid path silently overrode the plugin-managed MCP server

## [2.9.0] - 2026-04-04

### Fixed
- No-op MCP server protocol mismatch: switched from Content-Length (LSP) to NDJSON framing to match MCP SDK 1.25.3
- Bootstrap error logging: `stdio: "ignore"` → `stdio: "pipe"` with try/catch - install/build failures are now visible instead of silently swallowed
- Added conflict detection: warns users when `~/.claude.json` contains a manual `knowledge-rag` MCP entry that conflicts with the plugin-managed server

## [2.8.2] - 2026-04-04

### Fixed
- knowledge-rag MCP server fails for all users with "Failed to reconnect" because `dist/` and `node_modules/` are gitignored and never built during plugin installation
- MCP server now conditional on `ai-ml` pack activation via `CLAUDE_PLUGIN_OPTION_packs` - users without `ai-ml` get a no-op MCP server (valid protocol, zero tools, zero errors)
- Auto-bootstrap: when `ai-ml` pack is enabled, `start.mjs` launcher auto-installs dependencies and builds TypeScript on first run
- Fixed stale path references in docs (`ai-pack/` → `packs/ai-ml/`)

## [2.8.1] - 2026-04-01

### Fixed
- Removed invalid `FileChanged` hook event type from hooks.json that prevented plugin from loading

## [2.8.0] - 2026-04-01

### Added
- Unified `/craftsman:scaffold` command replacing standalone entity/usecase/component/hook commands
- New `api-craftsman` agent (API Platform 4, REST/HATEOAS, OpenAPI)
- New `api-resource` and `pack` scaffold types
- New guides: command chaining, model tiering, workflow comparison
- New examples: parallel review, fullstack feature team

### Changed
- Renamed `ai-reviewer` agent to `ai-engineer`
- Team-lead agent model changed from Opus to Sonnet
- Agent count corrected to 11 (4 reviewers + 7 craftsmen)
- Removed Sentry MCP server from plugin (uses official Sentry plugin instead)

### Removed
- Phantom commands: `/craftsman:source-verify`, `/craftsman:agent-create`, `/craftsman:start`
- Duplicate Sentry channel declaration from plugin config

## [2.7.0] - 2026-03-30

### Changed
- Reorganized Key Differentiators from 10 to 6 genuine USPs
- Correction Learning System promoted to #1 differentiator
- Honest descriptions for Quality Gate levels and Bias Detector limitations
- Model Tiering, Atomic Commit, Circuit Breaker, Iron Law moved to feature sections

### Fixed
- SQL injection in metrics read functions (parameterized queries via metrics-query.py)
- test-templates.sh phantom paths (symfony-pack → packs/symfony)
- Version sync across all config files

### Added
- Test coverage for bias-detector, correction-learning, session-metrics
- YAML parser Python3 migration for rules engine reliability
- rules_explain() debug function for enterprise rule resolution tracing
- CI sources pack validators directly (DRY fix, 145 lines removed)
- FILE_PATH whitelist validation in post-write-check hooks

## [2.6.1] - 2026-03-30

### Changed
- **Native Agent Teams**: `/craftsman:team` now uses `TeamCreate` + `TaskCreate` + teammates instead of isolated `Agent` subagents
- **team-lead agent**: Added `TeamCreate`, `TaskCreate`, `TaskList`, `TaskUpdate`, `SendMessage` to allowedTools
- **team-lead agent**: Added `craftsman:team` skill and "Native Agent Teams Integration" section
- `/craftsman:team list` now shows active teams alongside templates

### Fixed
- `/craftsman:team create` spawned isolated subagents instead of coordinated teammates with shared task lists

## [2.6.0] - 2026-03-29

### Added
- **Pack Validation Script**: `scripts/validate-pack.sh` validates pack structure, references, rule ID collisions, agent conventions
- **External Pack Support**: Load packs from outside the plugin via `.craft-config.yml` `packs.external` paths
- **Pack Scaffold Type**: `/craftsman:scaffold pack` generates complete pack directory structure
- **Pack Creation Guide**: `docs/creating-packs.md` - comprehensive guide for community pack authors
- **Go Pack Skeleton**: `examples/pack-skeleton-go/` with error checking and init() detection rules
- **Rust Pack Skeleton**: `examples/pack-skeleton-rust/` with unwrap/panic detection rules
- **Python Pack Skeleton**: `examples/pack-skeleton-python/` with bare except, mutable defaults, wildcard import rules

### Changed
- **pack-loader.sh**: Now scans external pack directories from `.craft-config.yml`
- **config.sh**: Added `config_external_packs()` for parsing external pack paths

## [2.5.0] - 2026-03-29

### Added
- **Knowledge-RAG MCP Server**: Migrated from excluded ai-pack to proper packs/ai-ml/mcp/ with setup script
- **API Resource Scaffold Type**: `/craftsman:scaffold api-resource` with API Platform State Provider/Processor patterns
- **Pack-Specific Test Suites**: Separate test files for symfony, react, and ai-ml packs
- **CI Pack-Loader Integration**: craftsman-ci.sh now loads pack-specific rules

### Changed
- **Test structure reorganized**: tests/hooks/ → tests/core/ + tests/packs/ for better modularity
- **Distribution ignore updated**: Targets packs/*/mcp/*/node_modules/ instead of blanket ai-pack/
- **plugin.json**: Registers knowledge-rag MCP server for AI-ML pack users

### Removed
- Old `ai-pack/` directory (replaced by packs/ai-ml/mcp/)

## [2.4.0] - 2026-03-29

### Added
- **Core + Pack Architecture**: Loadable language packs (symfony, react, ai-ml) with `pack.yml` manifests
- **Pack Loader** (`hooks/lib/pack-loader.sh`): Discovers, validates, and loads packs based on stack config
- **Symlink Management**: Pack agents and commands auto-linked into root directories for Claude Code discovery
- **API Craftsman Agent**: New specialized agent for API Platform, REST/HATEOAS, OpenAPI in symfony pack
- **Unified Scaffold Command**: `/craftsman:scaffold <type>` loads types from active packs
- **Pack Selection in Setup**: `/craftsman:setup` now includes pack auto-detection and selection

### Changed
- **Commands consolidated** (25 → 15 core + 3 pack): Merged setup+start, unified scaffold, moved AI-ML commands to pack
- **Agents consolidated** (12 → 5 core + 6 pack): Removed duplicates, added allowedTools, team-lead Opus→Sonnet
- **post-write-check.sh refactored**: 536 → ~390 lines orchestrator delegating to pack validators
- **file-changed.sh deduplicated**: Removed ~60 lines of duplicated validators, now uses pack-loader
- **static-analysis.sh**: Reduced to thin dispatcher, wrappers moved to packs
- **Knowledge distributed**: PHP examples → symfony pack, TS examples → react pack, AI/ML → ai-ml pack
- **Templates migrated**: `symfony-pack/` → `packs/symfony/templates/`, `react-pack/` → `packs/react/templates/`

### Removed
- `architecture-reviewer` agent (absorbed by `architect`)
- `ai-reviewer` agent (absorbed by `ai-engineer`)
- `/craftsman:source-verify` command (moved to CLAUDE.md instruction)
- `/craftsman:agent-create` command (integrated into scaffold)
- `/craftsman:start` command (absorbed into setup)
- Standalone scaffold commands (entity, usecase, component, hook - unified into scaffold)
- Old `symfony-pack/`, `react-pack/` root directories

---

## [2.3.0] - 2026-03-29

### Added

- **Distribution ignore** - `.claude-plugin/ignore` reduces plugin size from 134 MB to <1 MB by excluding ai-pack/, tests/, scripts/, docs/superpowers/
- **Dependency check** - `session-start.sh` verifies python3, jq, sqlite3 at boot with clear install instructions if missing
- **Agent hooks opt-out** - `agent_hooks: false` in userConfig disables all 4 AI agent hooks (DDD verifier, Sentry, analyzer, reviewer). Saves ~$0.15-0.30/session in Haiku API costs.
- **API Cost Model** - README section documenting agent hook costs and opt-out mechanism
- **Auto-setup gate** - Improved first-run detection: checks both global (`~/.claude/.craft-config.yml`) and project config, with clear guidance to run `/craftsman:setup`

---

## [2.2.1] - 2026-03-29

### Added

- **Version bump script** - `scripts/bump-version.sh` updates all version references in one command
- **README v2.x features** - Custom Rule Engine, CI/CD Integration, Circuit Breaker, Pack Templates, Schema Validation sections
- **README missing commands** - Added `/craftsman:team`, `/craftsman:start` to commands table

### Fixed

- **SECURITY.md** - Updated commands count (22→25), hooks count (6→7), added pre-push-verify.sh, v2.x audit trail, supported versions
- **docs/reference/skills.md** - Added 3 missing commands to Quick Reference Table (`/craftsman:team`, `/craftsman:ci`, `/craftsman:start`)
- **docs/reference/hooks.md** - Added pre-push-verify.sh, Rules Engine, Schema Validation, Atomic Commits, Monorepo Safety sections
- **README Project Structure** - Added `config/`, `ci/`, `pre-push-verify.sh`, fixed hooks count 6→7

---

## [2.2.0] - 2026-03-29

### Security

- **SQL injection fix** - `metrics-db.sh` write functions now use parameterized queries via `metrics-query.py` Python helper. Eliminates injection risk from filenames/rule names containing SQL metacharacters.
- **Bitbucket adapter fix** - Replaced fragile double-nested `python3 -c` JSON encoding with single safe call using `sys.stdin.read()`.

### Added

- **Hooks schema validation** - `session-start.sh` validates `hooks.json` events against supported set at startup. Catches unsupported events before CI fails.
- **Atomic commit enforcement** - Stop hook caps file inspection at 20 files and warns when >15 files modified in a session, encouraging small focused commits.
- **Monorepo sampling** - InstructionsLoaded agent switches to directory-level analysis when Glob returns >100 files. Prevents token explosion on large codebases.
- **Key Differentiators section** - README "Why Craftsman?" marketing table with 8 unique selling points.
- **Project CLAUDE.md** - Development rules, testing commands, version sync checklist, and 10 marketing differentiators.

### Fixed

- `commands/ci.md` - Added missing `effort: medium` frontmatter field.
- README badges - Updated from v1.5.0/22 commands to v2.2.0/25 commands.
- README - Removed outdated "CI/CD not supported" line (CI has been supported since v2.1.0).

---

## [2.1.0] - 2026-03-29

### Added

- **Custom Rule Engine** - Per-project rule customization with 3-level inheritance:
  - Global (~/.claude/.craft-config.yml) → Project (.craft-config.yml) → Directory (.craft-rules.yml)
  - Short form (`PHP001: warn`) and long form (custom rules with pattern, message, severity, languages)
  - Custom rule validation on config load (bad regex = skipped with warning)
- **CI Adapter System** - Universal adapter architecture for multi-provider CI:
  - Auto-detection via env vars (GITHUB_ACTIONS, GITLAB_CI, BITBUCKET_BUILD_NUMBER)
  - 4 adapters: GitHub Actions, GitLab CI, Bitbucket Pipelines, Generic (Jenkins/CircleCI)
  - `craftsman-ci.sh ci` mode with full adapter lifecycle
  - `craftsman-ci.sh init --provider` generates CI template files
  - Unified PR/MR comment format across all providers
  - Inline file annotations (GitHub ::error, GitLab codequality, Bitbucket Reports API)
- **CI Templates** - GitLab CI, Bitbucket Pipelines, Jenkinsfile templates
- **Circuit Breaker** - Protects against external service failures:
  - 3 states: closed → open → half-open
  - Configurable threshold and cooldown per channel
  - File-based cache with TTL and LRU eviction
  - Stale cache serving during circuit open
- **Pack Template Variants**:
  - Symfony: CRUD API (API Platform simple) + Event-Sourced (Aggregate + Event Store + Projections)
  - React: Form-Heavy (multi-step wizard + Zod + useActionState) + Dashboard-Data (TanStack Table + Recharts)

### Changed

- **Config format** - Updated to v2.1 with `rules:` section for per-rule overrides and `channels:` for circuit breaker config
- **post-write-check.sh** - Refactored to use rules engine instead of hardcoded severity logic
- **craftsman-ci.sh** - Integrated rules engine, added `ci` and `init` subcommands, bumped to v2.1.0
- **channels.sh** - Rewritten with circuit breaker integration and cache orchestration
- **Sentry hook** - Now checks circuit breaker state before querying, records success/failure
- **GitHub Actions template** - Simplified to use adapter system

---

## [2.0.0] - 2026-03-28

### Added

- **Teams system** - Agent team orchestration with `/craftsman:team` (create, context, list):
  - 3 built-in templates: `code-review`, `feature`, `security-audit`
  - Interactive team builder with questionnaire or template selection
  - Codebase analysis for optimal team composition
- **CI export** - `/craftsman:ci` skill + standalone `craftsman-ci.sh` CLI:
  - Same regex rules as hooks (PHP001-005, TS001-003, LAYER001-003)
  - JSON + text output formats for CI/CD integration
  - GitHub Actions workflow template (`craftsman-quality-gate.yml`)
  - 36 CLI tests, 0 failures
- **Onboarding** - `/craftsman:start` for first-time users:
  - Auto-detect stack, scan codebase, suggest top 5 skills
  - Quick reference card with all commands
- **Pre-push verification** - `pre-push-verify.sh` blocks `git push` if `/craftsman:verify` not run
- **Workflow enforcement** - `bias-detector.sh` warns when domain modeling without `/craftsman:design`
- **TeammateIdle + TaskCompleted hooks** - New hook events in hooks.json
- **4 canonical examples** - API Platform 4 State Provider, Messenger handler, React Server Component, Compound Component
- **3 anti-patterns** - sync-in-async (Messenger), barrel imports, inline components

### Changed

- **Hooks enriched** - Structured PHPStan/ESLint/deptrac parsing with error-to-code mapping (PHPSTAN001-003, ESLINT001)
- **Correction Learning v2** - Cross-file pattern detection: project-wide and directory-level suggestions when same rule violated in 3+ files
- **craftsman-ignore multi-rules** - `// craftsman-ignore: PHP001, TS001, LAYER001` on single line
- **Session metrics** - Now tracks agent invocations, team type, and completed tasks
- **All 22 skills enriched** - `paths` field (7 skills), `effort` field (all 22), `!command` injections for runtime context
- **Scaffolders** (entity, usecase, component, hook) - Worktree isolation recommendation
- **/craftsman:plan** - TaskCreate/TaskUpdate integration + Agent tool dispatch for parallel execution
- **/craftsman:verify** - Auto-detection + real execution of tests/lint/typecheck + session state `verified=true`
- **/craftsman:debug** - WebSearch/WebFetch auto-research after 2 inconclusive investigation cycles
- **/craftsman:challenge** - Deep Review Mode with parallel reviewer agents for complex PRs
- **/craftsman:parallel** - Real Agent tool spawn with `isolation: "worktree"` and `run_in_background: true`
- **/craftsman:setup** - Auto-detection of stack + analysis tools check + pack auto-selection
- **/craftsman:metrics** - Correction trends, quality score (100-based), agent/team usage stats
- **Symfony pack** - API Platform 4 (State Provider/Processor), Messenger async handlers, Scheduler 7.4+, MapRequestPayload
- **React pack** - React 19 Server Components, useOptimistic, useTransition, Compound Components, Render Props with useSuspenseQuery
- **knowledge/stack-specifics.md** - 6 new sections (API Platform 4, Messenger, Scheduler, React 19, Composition)

### Fixed

- **8 factual inaccuracies** in packs - Messenger routing glob, Processor return type, Next.js cache leak, unsafe type cast, untyped activity fetch, missing ErrorBoundary note, pagination type, missing patterns

---

## [1.5.0] - 2026-03-28

### Added

- **7 craftsman agents** - New specialized agents for full-stack implementation:
  - `team-lead` (Opus, max effort) - orchestrator, delegates, challenges, never codes
  - `backend-craftsman` (Sonnet) - PHP/Symfony expert with Symfony.com + API Platform refs
  - `frontend-craftsman` (Sonnet) - React/TS expert with 65 Vercel best practices rules
  - `architect` (Sonnet, read-only) - DDD/Clean Architecture validation, disallowedTools: Edit,Write
  - `ai-engineer` (Sonnet) - RAG, LLM, MCP server, agent design
  - `ui-ux-director` (Sonnet) - UX, WCAG 2.1 AA, design tokens, data visualization
  - `doc-writer` (Haiku, cost-optimized) - ADRs, README, CHANGELOG, runbooks
- **Agent Teams support** - `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` enabled in settings. Team launch prompt prepared at `.claude/team-prompts/v2-implementation.md`.

### Changed

- **5 existing reviewers enriched** - All reviewers now have `memory: project` (cross-session learning), `effort: high`, `skills` preload, and `maxTurns` (camelCase per official Claude Code docs). Fields migrated from legacy `allowed-tools`/`max-turns` to official `tools`/`maxTurns`.

---

## [1.4.0] - 2026-03-28

### Added

- **Sentry Channel integration** - Sentry MCP server bound via `channels` in plugin.json. PostToolUse agent hook queries Sentry for errors related to edited files.
- **Channel lifecycle library** - `hooks/lib/channels.sh` provides `channel_available()` and `channel_status_summary()` for gating channel usage.
- **Sentry configuration** - `sentry_org`, `sentry_project`, `sentry_token` (sensitive: true) in userConfig.
- **Corrections reporting** - InstructionsLoaded agent hook queries 30-day correction trends and suggests strictness adjustments.
- **Channel status** - InstructionsLoaded agent reports active channels at session start.

### Changed

- **config.sh** - Added `_config_resolve()` generic helper. All config functions now use it.
- **hooks.json** - Now has 8 events, 6 command hooks, 4 agent hooks (PostToolUse DDD + Sentry, InstructionsLoaded, Stop).

---

## [1.3.0] - 2026-03-28

### Added

- **Semantic Intelligence** - 3 agent hooks for semantic analysis beyond regex:
  - PostToolUse DDD verifier (Haiku) - checks layer violations, aggregate boundaries, value objects, naming
  - InstructionsLoaded project analyzer (Haiku) - builds architectural context map at session start
  - Stop final reviewer (Haiku) - validates architecture before session end (strict mode only)
- **Correction Learning System** - Detects when user fixes Claude-generated code, records patterns in metrics.db corrections table, injects trends into InstructionsLoaded.
- **Environment variable fix** - All hooks now use `CLAUDE_PLUGIN_DATA` with proper fallback.

---

## [1.2.1] - 2026-03-28

### Fixed

- **Metrics DB migration** - Added 'info' severity to violations CHECK constraint. Auto-migrates existing tables.

---

## [1.2.0] - 2026-03-28

### Added

- **3-level code validation** - Hooks now enforce code rules with progressive analysis: regex (<50ms), static analysis (<2s), and architecture validation (<2s). Rules: PHP001-005, TS001-003, LAYER001-003.
- **Blocking hooks (exit 2)** - Critical violations now **block** Claude from proceeding. Code must be fixed before continuing. Warnings remain non-blocking.
- **Pre-write validation** - New PreToolUse hook (`pre-write-check.sh`) validates layer imports BEFORE file write, preventing architecture violations at the source.
- **Session metrics** - New SessionEnd hook (`session-metrics.sh`) records session summary (blocked/warned counts) to local SQLite database.
- **`/craftsman:metrics` command** - Quality dashboard showing violations by rule, daily trends (14 days), and session history. Queries local SQLite database.
- **`craftsman-ignore` syntax** - Suppress specific rules per-line or per-file with `// craftsman-ignore: RULE_ID` comments. Suppressed violations are still tracked in metrics.
- **Metrics database** - SQLite database at `${CLAUDE_PLUGIN_DATA}/metrics.db` records all violations with project hash (privacy), rule, severity, and blocked/ignored status.
- **Static analysis wrappers** - `hooks/lib/static-analysis.sh` wraps PHPStan, ESLint, deptrac, and dependency-cruiser with graceful degradation (returns empty if tools not installed).
- **Hook test suite** - `tests/hooks/test-hooks.sh` with 12 behavioral tests covering all rules and edge cases.

### Changed

- **post-write-check.sh** - Complete rewrite from warning-only (exit 0) to blocking (exit 2) with JSON structured output, craftsman-ignore support, metrics recording, and static analysis integration.
- **hooks.json** - Now registers 4 event hooks: PreToolUse, PostToolUse, UserPromptSubmit, SessionEnd.

### Removed

- **Duplicate scripts** - Removed `scripts/bias-detector.sh` and `scripts/post-write-check.sh` (canonical copies live in `hooks/`).

---

## [1.1.1] - 2025-02-06

### Added

- **`/craftsman:setup` command** - Interactive setup wizard that was documented but never implemented. Creates `~/.claude/.craft-config.yml` with user profile, bias protection, and pack selection.
- **DISC mini-assessment** - 4-question quick test for users who don't know their DISC profile. Options: "Je connais mon DISC", "Mini-test (4 questions)", or "Passer".

### Fixed

- **Setup wizard implementation** - The wizard specification existed in `setup/wizard.md` but was never converted to an invocable command. Now properly available as `/craftsman:setup`.
- **First-run detection** - `session-init` now checks if `~/.claude/.craft-config.yml` exists and displays appropriate warnings if setup hasn't been completed.
- **Pack activation gating** - Pack-specific commands (`entity`, `usecase`, `component`, `hook`) now verify that their respective pack is enabled before proceeding. Previously all commands were available regardless of configuration.

### Changed

- **session-init** - Now displays different content based on configuration state (setup required vs configured)
- **Pack commands** - Added requirement check at the beginning of `entity.md`, `usecase.md`, `component.md`, and `hook.md`

---

## [1.1.0] - 2025-02-05

### Fixed

- **Version synchronization** - `plugin.json` and `marketplace.json` now share the same version number. This fixes an issue where Claude Code cache wouldn't update because version mismatch between the two files.

### Changed

- Commands frontmatter simplified (removed `name:` field) - Claude Code auto-generates it during installation

---

## [1.0.0] - 2025-02-04

### Added

**20 Commands with `craftsman:*` namespace**

All skills use consistent `/craftsman:*` naming convention for better discoverability and ecosystem coherence.

**Core Methodology (10)**
- `/craftsman:design` - DDD design with challenge phases
- `/craftsman:debug` - Systematic debugging (ReAct pattern)
- `/craftsman:plan` - Structured planning & execution
- `/craftsman:challenge` - Architecture review
- `/craftsman:verify` - Evidence-based verification
- `/craftsman:spec` - Specification-first (TDD/BDD)
- `/craftsman:refactor` - Systematic refactoring
- `/craftsman:test` - Pragmatic testing
- `/craftsman:git` - Safe git workflow
- `/craftsman:parallel` - Parallel agent orchestration

**Symfony/PHP (2)**
- `/craftsman:entity` - DDD entity scaffolding
- `/craftsman:usecase` - Use case with command/handler

**React/TypeScript (2)**
- `/craftsman:component` - React component scaffolding
- `/craftsman:hook` - TanStack Query hook scaffolding

**AI/ML (4)**
- `/craftsman:rag` - RAG pipeline design
- `/craftsman:mlops` - MLOps audit
- `/craftsman:agent-design` - AI agent design (3P pattern)
- `/craftsman:source-verify` - Verify AI capabilities against official docs

**Utility (1)**
- `/craftsman:session-init` - Session initialization

**5 Specialized Agents**
- `architecture-reviewer` - Clean Architecture compliance
- `security-pentester` - Security vulnerability detection
- `symfony-reviewer` - Symfony/DDD best practices
- `react-reviewer` - React patterns and hooks
- `ai-reviewer` - RAG/MLOps/Agent best practices

**Hooks System**
- `bias-detector.sh` - Cognitive bias detection (UserPromptSubmit)
- `post-write-check.sh` - Code validation for Write|Edit tools

**Knowledge Base**
- Principles (SOLID, DRY, YAGNI, KISS)
- Patterns (DDD, Clean Architecture, Microservices)
- Canonical examples (PHP entities, TS components)
- Anti-patterns (Anemic domain, Prop drilling, Any type)
- AI-specific (RAG architecture, MLOps, Vector databases, 3P pattern)

**Optional MCP Server**
- `knowledge-rag` - Semantic search over local PDFs with Ollama embeddings

### Architecture

- **Consolidated structure**: Single `/skills/` directory for all skills
- **Single `/agents/` directory**: All reviewers in one place
- **Single `/knowledge/` directory**: All reference material centralized
- **Framework packs** contain only templates (no skill duplication)

---

## Links

- [GitHub Repository](https://github.com/BULDEE/ai-craftsman-superpowers)
- [Documentation](https://github.com/BULDEE/ai-craftsman-superpowers/tree/main/docs)
- [Issue Tracker](https://github.com/BULDEE/ai-craftsman-superpowers/issues)
