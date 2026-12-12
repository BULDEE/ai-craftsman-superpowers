# Creating Packs for AI Craftsman Superpowers

This guide explains how to create a language or framework pack for the AI Craftsman Superpowers plugin.

## What is a Pack?

A pack extends the core craftsman methodology with language-specific rules, validators, agents, templates, and knowledge. The core provides DDD, Clean Architecture, and TDD methodology. Packs provide the concrete implementation patterns for your stack.

## Quick Start

```bash
/craftsman:scaffold pack my-pack-name
```

This generates the full pack directory structure. Edit `pack.yml` to configure it.

## Pack Structure

```
packs/<name>/
├── pack.yml                    # Pack manifest (required)
├── hooks/
│   └── <name>-validator.sh     # Regex validator for the pack-loader
├── static-analysis/
│   └── <tool>.sh               # Static analysis tool integration
├── commands/
│   └── scaffold-types/         # Scaffold templates
├── agents/
│   └── <name>-craftsman.md     # Pack-specific agents
├── knowledge/
│   └── canonical/              # Canonical code examples (Iron Law)
├── templates/                  # Code generation templates
└── tests/
    └── test-<name>.sh          # Pack test suite
```

## pack.yml Reference

```yaml
name: my-pack                          # Unique pack name (lowercase, no spaces)
version: "1.0.0"                       # Semver
description: "Short description"       # One-line description
compatibility:
  core: ">=2.6.0"                      # Minimum core version required
  stack: ["my-stack"]                  # Compatible stacks, or ["*"] for universal

languages:                             # REQUIRED for a language pack
  - id: my-lang                        # registry key
    extensions: [ml, mli]              # no leading dot
    entry_markers: [my-lang.toml]      # files that say "this project is my-lang"
    protected_configs: [".mylint.yml"] # files that exist only to configure a gate
    validators: ["hooks/my-validator.sh"]
    test_commands: ["my-lang test"]
    empty_run_markers:                 # OPTIONAL: a passing run that printed one of
      - '^0 tests run'                 # these (POSIX ERE, per line) tested nothing
    lsp: "my-lang-langserver"
    metrics_dialect: c-like            # OPTIONAL, and only c-like or php-like
    debt_function_lines: 30            # OPTIONAL: the longest function your own rule tolerates
    symbol_patterns:                   # OPTIONAL: a free function declaration, its name
      - '^fn[ \t]+([a-z_]+)'           # in the highest group (see On symbol_patterns)
    conventional_names:                # OPTIONAL: names every file may declare, never
      - 'main'                         # reported (see On conventional_names)
      - 'test_.*'
    domain_type_patterns:              # OPTIONAL: a type of the domain's own, named by
      - '^type (?P<type>[A-Z]\w*) = \w+ brand'  # the group `type` (see On domain_type_patterns)
    scalar_member_patterns:            # OPTIONAL: a member typed with a bare scalar, groups
      - '(?P<member>\w+): (?P<scalar>int|str)'  # `member` and `scalar` (see On scalar_member_patterns)
    fixers: ["MYPACK001=hooks/fix-mypack001.sh"] # OPTIONAL: tells the model how to fix a
                                       # write whose one blocking finding is the rule (see On fixers)
    quality_tooling:                   # OPTIONAL: <needle>|<label>|<report command>
      - 'mylint|MyLint|mylint --json'  # block sequences only (see On quality_tooling...)
    quality_suggestions:               # OPTIONAL: <label>|<install>
      - 'MyLint|my-lang get mylint'
    security_tooling:                  # OPTIONAL: <tool>|<command>|<catches>
      - 'myaudit|my-lang audit|known CVEs, history included'
    quality_configs:                   # OPTIONAL: <file>|<label>|<report command>
      - '.mylintrc|MyLint|mylint --json' # the file at the project root declares the tool

rules:
  owned:                               # id, wording and default severity
    - id: MYPACK001
      group: MyLang
      text: "what the rule asks for, in one line"
      default_severity: block          # block | warn: the ONLY place a default is declared
      decision: "why, when the default was adjudicated on measured data"
      technique: "Extract Method: name each block, move it into a function with that name."
      technique_source: knowledge/refactoring-techniques.md  # relative to the plugin root
  builtin: ["MYPACK001", "MYPACK002"]  # every rule this pack detects
  static_analysis: ["MYSA001"]         # SA rule IDs

hooks:
  validators: ["hooks/my-validator.sh"] # Validator scripts to source

static_analysis:
  tools: ["static-analysis/my-tool.sh"] # SA tool scripts

commands:
  scaffold_types: ["my-type"]          # Scaffold types this pack provides

agents: ["agents/my-agent.md"]         # Agent definitions

knowledge: ["knowledge/"]             # Knowledge directories to include

templates: ["templates/"]             # Template directories
```

### A rule's technique

A rule may carry the technique that fixes it. The first time the rule fires in
a session, the post-write hook message adds one line,
`Technique for <RULE>: <technique> (source: <path>)`. Later fires of that rule
in the same session carry the finding alone. Declare both keys or neither:

- `technique`: one line, written as a quoted string, with no tab. A block
  scalar (`|`, `>`) is not read by the parser used without PyYAML.
- `technique_source`: the knowledge file the technique comes from, relative to
  the plugin root (`knowledge/tdd.md`). An absolute path, or one that resolves
  outside the plugin root, is refused, so an external pack cannot cite its own
  knowledge folder yet.
- The technique and the source together hold at most 300 characters
  (`TECHNIQUE_CEILING` in `hooks/lib/rule_registry.py`).

The registry compiler refuses a declaration that breaks one of these: it names
the rule and the reason on stderr, keeps the rule without a technique, and
exits non-zero.

## Writing a Validator

Validators are bash scripts that define a `pack_validate_<lang>()` function. The pack-loader sources your script and calls this function for each file of the matching language.

### Available Helper Functions

Your validator receives these functions from the orchestrator:

| Function | Purpose |
|----------|---------|
| `add_violation "RULE_ID" "message"` | Report a blocking violation |
| `add_warning "RULE_ID" "message"` | Report a non-blocking warning |
| `line_has_ignore "$line" "ignore-tag"` | Check if a line has `craftsman-ignore: <tag>` |
| `metrics_record_violation ...` | Record in metrics DB (optional) |

### Naming Conventions for Rule IDs

Use a unique prefix to avoid collisions with other packs:

| Pack | Prefix | Example |
|------|--------|---------|
| symfony | PHP, LAYER, PHPSTAN, DEPTRAC | PHP001, LAYER001 |
| react | TS, ESLINT | TS001, ESLINT001 |
| go | GO | GO001 |
| rust | RUST | RUST001 |
| python | PY | PY001 |

Warnings use the `WARN-` prefix: `WARN-GO001`, `WARN-PY001`.

### Validator Template

```bash
#!/usr/bin/env bash
pack_validate_<lang>() {
    local file="$1"

    # MYPACK001: Description
    if grep -q "bad_pattern" "$file" 2>/dev/null; then
        add_violation "MYPACK001" "Descriptive error message"
    fi

    # WARN-MYPACK001: Soft rule
    if grep -q "questionable_pattern" "$file" 2>/dev/null; then
        add_warning "WARN-MYPACK001" "Consider improving this pattern"
    fi
}
```

### Rules

- **Never use `exit 1`** - validators must use `exit 0` (pass) or `exit 2` (block)
- Always redirect stderr: `2>/dev/null` on grep/sed calls
- Use `line_has_ignore` to respect `craftsman-ignore` comments
- Keep validators regex-only, no external tool calls: their cost is measured by `tests/perf/test-hook-latency.sh`, which fails when a hook crosses its ceiling
- Static analysis tools (eslint, phpstan, clippy) go in `static-analysis/`, not validators

## Writing Agents

Pack agents are Markdown files with YAML frontmatter:

```markdown
---
name: my-craftsman
description: Senior {language} craftsman for reviews and refactoring.
model: sonnet
tools: Read, Glob, Grep, Bash, Agent
---

# My Pack Craftsman

You are a senior {language} craftsman...
```

**Required:** always define `tools` to restrict agent permissions: it is the
frontmatter key Claude Code reads. An agent that declares `maxTurns` also needs
a `## Turn Budget` section, and `tests/core/test-turn-budget.sh` checks both on
the shipped agents.

## External Packs

Users can load packs from outside the plugin directory via `.craft-config.yml`:

```yaml
packs:
  external:
    - path: "~/.claude/packs/go"
    - path: "/absolute/path/to/my-pack"
```

## Validation

Before distributing, validate your pack:

```bash
bash scripts/validate-pack.sh packs/my-pack/

# Check for rule ID collisions with existing packs:
bash scripts/validate-pack.sh packs/my-pack/ --check-collisions packs/
```

## Testing

Every pack should have a test suite at `tests/test-<name>.sh` following this pattern:

```bash
#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACK_DIR="$(dirname "$SCRIPT_DIR")"
TESTS_PASSED=0; TESTS_FAILED=0

log_pass() { echo "  ✓ $1"; ((TESTS_PASSED++)); }
log_fail() { echo "  ✗ $1 - $2"; ((TESTS_FAILED++)); }

# Source your validator
source "$PACK_DIR/hooks/my-validator.sh"

# Provide mock helpers
VIOLATIONS=""
add_violation() { VIOLATIONS="${VIOLATIONS}$1:$2\n"; }
add_warning() { VIOLATIONS="${VIOLATIONS}WARN:$1:$2\n"; }
line_has_ignore() { return 1; }
metrics_record_violation() { true; }

# Write your tests...

echo "=== Results: $TESTS_PASSED passed, $TESTS_FAILED failed ==="
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
```

## The `languages:` block is not optional

The engine holds no list of languages. `hooks/lib/lang-registry.sh` compiles
every loaded `pack.yml` into the registry that the hooks and `craftsman-ci.sh`
both read, so a pack without a `languages:` entry declaring its extensions is
loaded, sourced, and never called: no file ever dispatches to its validator.
That is the single most common reason a new pack appears to do nothing.

`compatibility.stack` is a second gate, and for a language pack it should be
`["*"]`. Dispatch already happens by extension, so a stack list only means the
pack goes silent on a repository whose declared stack names another ecosystem:
a Symfony backend with a Go sidecar, a Python service with a Rust core. See
issue #35 for the measurement.


### On a brace-delimited language the two dialects cannot read

Go and Rust are brace-delimited and match neither dialect, so each ships a
scanner of its own over `hooks/lib/brace_scanner.py`: the brace walk, NEST001,
LOC001, PARAM001, the ignore filter and the line arithmetic exist once there,
and the pack supplies a `Profile`. Read `packs/go/hooks/go_structure.py` for
the shape; a third such language is a profile, not a scanner, and
`tests/core/test-brace-scanner.sh` proves it with a language that exists only
in the test. The contract, stated once:

- the pack blanks its own strings and comments before `walk_braces` (offsets
  preserved), and resolves the engine where the module actually is: under
  `CLAUDE_PLUGIN_ROOT` when the caller sets it (Claude Code's hooks, the
  exported gates, the Hermes write gate), then beside the pack for a pack
  inside the plugin tree. `craftsman-ci` no longer sets it (CR-422), so a
  pack outside the plugin tree, run by the pipeline, needs it from whoever
  starts the pipeline. A scanner that finds it nowhere must say so and exit
  2, and the validator must report a scan that did not run rather than a
  clean file;
- a header runs from the previous brace and is classified function, then
  container, then control; a language whose declarations end without a brace
  (expression-bodied functions, `;`-terminated trait items) narrows it with
  `head_of`;
- `on_function` receives the split parameter list; `on_close` fires for every
  frame and filters on `frame["kind"]` itself; thresholds are per profile;
- a `craftsman-ignore` for a brace-anchored finding sits on the line of the
  `{`, which is the line the finding names;
- every profile option is keyword-only, so a misspelled one is a `TypeError`
  at construction; `param_remedy` is the word PARAM001 uses ("pass an object"
  by default, "pass a struct" for Go and Rust).

### On `debt_function_lines`

The plugin evaluates its own technical debt with `scripts/debt_gate.py`, and
it asks each language what it tolerates instead of holding a list. Declare
the number your own rule states (a function-length rule that says 30 lines
declares 30) and production code in your language is judged against it: a
longer function is debt, and so is a `craftsman-ignore` marker with no
`(wrong: ...)`, `(right: ...)` or `(debt: ...)` verdict. Declare nothing when
no rule states a limit: the gate reports your language as NOT JUDGED and
counts it out of its coverage, which is more honest than a borrowed number.

### On `symbol_patterns`

`hooks/lib/reuse_map.py` builds the project's map of free-standing function
names from these patterns, and the write gate warns (REUSE001) when a write
declares a function whose name another tracked file already declares, case and
`_` or `-` ignored. A language that declares none is reported as not mapped.

Each pattern finds a declaration on one line. Two consumers read it, so it is
written in the dialect both read the same way: POSIX ERE as `grep -E` and
`git grep -E` read it, where the two characters `\t` stand for a tab (every
grep consumer substitutes a tab before matching, Python reads `\t` as is). It
MUST hold at least one capture group, and the name is the highest-numbered
group. It MUST NOT use `\s`, `\S`, `\b`, `\B`, `\w`, `\W`, `\d`, `\D` or `(?`:
write `[ \t]` and `[A-Za-z0-9_]` instead. The compiler refuses, by name, a
pattern that uses one of these, that Python does not compile, or that has no
group, and compiles no row for it. Match declarations only, never methods: an
interface and its implementations share method names by design.

### On `conventional_names`

The names your language or its test runner makes every file declare: a Go or
Rust `fn main`, Go's `init`, pytest's `test_` functions. Nobody duplicated
them, so REUSE001 never reports them. `hooks/lib/reuse_map.py` leaves a
conventional name out on both sides: a write that newly declares one is not
compared, and a file that already declares one is not in the map, so it never
stands as the existing copy for another language either.

Each entry is a Python regular expression matched whole (`re.fullmatch`)
against the raw declared name, case-sensitive, before case and `_` are
ignored. Write an exact name as itself (`main`) and a family as a pattern
(`test_.*`, `Test([^a-z].*)?`). Only Python reads these entries, so any
Python syntax is accepted, and the compiler refuses, by name, an entry Python
does not compile. Write each entry on its own line of a block sequence, in
single quotes: the reader used without PyYAML splits an inline list on commas.
Declare a name only with the convention that requires it, and say which in a
comment: the packs that have none (TypeScript, PHP) say why instead.

### On `domain_type_patterns`

What a type of the domain's own looks like in your language: a branded type,
a value object wrapping one primitive. `hooks/lib/domain_primitive.py` warns
(PRIM001) when a write adds, to a file under a `domain` directory, a member
typed with a bare scalar while that domain already declares one of these. The
domain is located under the repository root: it is the directory up to the
last segment named `domain`, case ignored, of the file's path RELATIVE to that
root (`src/catalog/domain`, `src/Billing/Domain`). A `domain` directory above
the root, or the root's own name, does not count, and a file in no repository
is not judged. Its types are every match in every file of the same language
that git tracks under it: an ignored file (`node_modules`) neither enables the
rule nor is named in the warning. A language that declares none is never
judged.

Each entry is a Python regular expression matched with `re.finditer` and
`re.MULTILINE` against the whole text of a file. Each match declares one type,
named by the named group `type`, and the span of the match is that type's own
declaration: a member found inside it (the primitive the type wraps, its smart
constructor or its factory) is never reported. Make the span cover the
constructor when the language puts it next to the type, as the TypeScript
pattern does by running to the closing brace of the last function returning
the brand (a validation helper before it and a second factory are inside) and
the PHP pattern does by running to the class's closing brace. Recognise one shape well rather than
many loosely: a type the pattern misses is a silent check, a type it invents
is a false warning. Only Python reads these entries, so any Python syntax is
accepted, and the compiler refuses, by name, an entry Python does not compile
or that has no group `type`. Write each entry on its own line of a block
sequence, in single quotes, with no tab, no single quote and no `#`.

### On `scalar_member_patterns`

What a property or a parameter typed with a bare scalar looks like on one
line: `readonly weightGrams: number`, `private readonly string $name`. Each
entry is a Python regular expression matched with `re.finditer` against one
line at a time, and each match is one member: the named group `member` holds
its name, the named group `scalar` its scalar type. A member is new when the
text the write replaced does not hold its name (an Edit's `old_string`, a
Write's `HEAD` version), and only a new member is reported. Match members
only, never a return type, a local variable, an array, a union or a generic
argument: each of those would be reported as a member. The compiler refuses,
by name, an entry Python does not compile or that lacks either group, and the
same block-sequence form applies.

Members are read on code only: each line is matched on the text blanked under
the grammar your language's `literal_syntax` names, so a comment or a string
literal declares no member. A language that declares no `literal_syntax` is
read raw. The parameters of an arrow function written on one line
(`(amount: number) => ...`, `fn(int $amount) => ...`) are not judged, and the
shipped patterns leave them out with a lookahead: they are not members of the
domain's model, they live and die inside one expression. A named function's
parameters still are.

### On quality_tooling, quality_suggestions, security_tooling and quality_configs

What the setup and legacy skills tell a project about its tools, read by
`hooks/lib/tooling_detect.py`. Each entry is one string of fields separated
by `|`, in this order:

- `quality_tooling`: `<needle>|<label>|<report command>`. The needle is looked
  for, case-insensitively, in the first of your `entry_markers` present at the
  project root. When it is found the tool is reported as declared, with the
  command that produces its report.
- `quality_suggestions`: `<label>|<install>`. Suggested only when no tool
  is declared, by a needle or by a config file. Nothing is ever installed.
- `security_tooling`: `<tool>|<command>|<catches>`. Suggested for every
  detected project, declared tools or not.
- `quality_configs`: `<file>|<label>|<report command>`. When `<file>` is a
  regular file at the project root, the tool is reported as declared, after
  the tools the needles found, in declaration order. This is the form for a
  tool a project declares by its own configuration file rather than in a
  manifest (the bash pack declares `.shellcheckrc` for ShellCheck). The file
  does not make the language present on its own: presence follows the rule
  below.

The compiler refuses, by name, an entry with the wrong number of fields or an
empty field, and still compiles your other rows. It also refuses a
`quality_configs` file that is not a bare file name: one holding `/`, or `.`
or `..`. A field cannot hold a `|`,
so a command that needs a pipe cannot be declared. Write each entry on its own
line of a block sequence, in single quotes: the reader used without PyYAML
splits an inline list on commas, and a `catches` text often holds one.

A language is reported only when it declares at least one of the four. With
`entry_markers`, it is present when one of them is a file at the root. Without
any (the bash pack), it is present when one of its `protected_configs` is a
file at the root, or when a file with one of its extensions sits at the root
or directly in a visible subdirectory, within the first 500 entries examined.
Such a language has no manifest to search, so it gets its suggestions
unless one of its `quality_configs` files is present at the root.

### On `fixers`

A fixer turns a refusal into a fix the model can apply. Each entry is
`<RULE>=<script>`, the script a path inside your pack (`hooks/fix-x.sh`).
`lang_registry.py` refuses, by name, an entry with no `=`, no rule, no script,
an absolute path or a `..` component. The symfony pack ships one:
`PHP001=hooks/fix-php001.sh`.

`hooks/pre-write-check.sh` runs a fixer only when all of these hold: the write
has exactly one finding, that finding blocks under the resolved severity, the
rule has a fixer for the file's language, and the call carries a whole
`content`. An Edit or a patch never reaches a fixer. The first entry for a
rule wins.

The contract:

1. The hook runs `bash <script>`, never sources it, with the write's whole
   content on stdin.
2. On exit 0 the fixer prints one line holding the sentence for the model,
   then the fixed content on the following lines. Any non-zero exit declines.
3. The fixed content is judged again, by your validators and the project's
   rules, as the would-be file. The fix is offered only when that judgement
   finds nothing at all, the original rule included. The write is still
   refused, recorded like any refusal, and the reason carries the sentence.
   The hook never allows the write and never rewrites its input (CR-419):
   that would skip the user's own permission prompt, and the Claude plugin
   directory refuses a hook that grants a permission or changes a tool's
   input. The fixed content itself goes nowhere.
4. Fail-closed: a fixer that is missing, declines, prints no sentence or no
   content, or leaves any finding offers nothing. The refusal names the
   original finding and every new one.

Decline rather than guess: the PHP001 fixer exits 1 unless the first line is
the `<?php` tag. Write the sentence as an instruction to the model that wrote
the file: it makes the fix in its next write, so the sentence says what to
change, never that something was changed.

### On `metrics_dialect`

Declaring it gives you NEST001, LOC001, GOD001 and PARAM001 for free, from
`hooks/lib/structural_metrics.py`. It accepts `c-like` and `php-like` and
nothing else, and both mean brace-delimited with `function` as the keyword and
parenthesised control heads.

Check before you declare, by running the extractor on a file of your language
and looking at what comes back. Go and Rust are brace-delimited and match
neither: they write `func` and `fn`, and `if x > 0 {`, so `c-like` returns
nothing at all on a file with four nested blocks and a four-parameter function,
and the parameter counter reads the last balanced group of a header, which in
Go is the return tuple and in Rust a `where` clause. A dialect that silently
measures nothing is worse than none, because the structural ratchet then guards
a signal that is absent. Declare none and emit the four rules from your own
detector: `packs/go/hooks/go_structure.py`,
`packs/rust/hooks/rust_structure.py` and `packs/python` all do this.

### On `supersedes`

The tool named in a `supersedes:` entry must not share its name with the pack's
own Level 2 adapter file. `lang_registry.py` drops such an entry, on the ground
that a tool may not outrank its own verdicts, and it drops it with a message on
stderr rather than a failure. Name the adapter after the pack
(`static-analysis/rust-analysis.sh`) and the entry after the tool (`clippy`).

## Examples

`packs/go/` and `packs/rust/` are the two minimal complete packs: a manifest,
two validators, a structure scanner, a Level 2 adapter, a canonical example and
a test file covering one refused and one accepted fixture per rule, plus one
assertion that drives `craftsman-ci.sh` end to end. Neither ships agents or
templates, which is what keeps them readable as a starting point.

Read them side by side for the one lesson the comparison carries: `packs/rust/`
claims GOD001 and `packs/go/` refuses it. Rust's god object is a type whose
`impl` blocks are brace-delimited, so their spans can be summed and measured.
Go's is a type whose methods are scattered across a file and whose struct
declaration is five lines however many responsibilities it carries, so the same
measurement would report every Go file clean. Declaring a rule you cannot
measure is worse than declaring none, because the structural ratchet then
guards a signal that is absent.

`packs/symfony/` is the most complete pack, with agents, templates and static
analysis wired in.

A skeleton under `examples/` is a starting point for a language with no shipped
pack. It exists to be promoted, and is deleted when its pack ships: keeping
both means maintaining a second manifest that nothing loads, which is how the
Go, Python and Rust skeletons all came to teach a `pack.yml` with no
`languages:` block months after the engine stopped dispatching without one.
There are none left today.
