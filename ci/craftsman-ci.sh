#!/usr/bin/env bash
# =============================================================================
# craftsman-ci - CI-compatible quality gate
# Standalone bash CLI that enforces the same rules as post-write-check.sh.
# Works WITHOUT Claude Code installed.
#
# Usage: craftsman-ci [--format json|text] [--config .craft-config.yml] [paths...]
#
# Exit codes:
#   0 = clean (no violations, no warnings)
#   1 = warnings only
#   2 = violations found
# =============================================================================
set -o pipefail

VERSION="4.29.0"

# =============================================================================
# Defaults
# =============================================================================
FORMAT="text"
CONFIG_FILE=""
SCAN_PATHS=()
CHANGED_ONLY=false
CHANGED_BASE=""
CHANGED_BASE_RESOLVED=""
CHANGED_BASE_SOURCE=""
CHANGED_NONE=false
STRICTNESS="strict"
STACK="fullstack"

# =============================================================================
# Subcommand routing (must come before general argument parsing)
# =============================================================================
# Resolved through the symlink chain, not just made absolute. `bin/craftsman-ci
# -> ../ci/craftsman-ci.sh` is the ordinary way to put this on a PATH, and the
# unresolved dirname pointed the helper lookups at bin/, where nothing lives:
# the baseline command then wrote nothing and still exited 0.
SCRIPT_SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SCRIPT_SOURCE" ]]; do
    SCRIPT_TARGET="$(readlink "$SCRIPT_SOURCE")"
    case "$SCRIPT_TARGET" in
        /*) SCRIPT_SOURCE="$SCRIPT_TARGET" ;;
        *)  SCRIPT_SOURCE="$(cd "$(dirname "$SCRIPT_SOURCE")" && pwd)/$SCRIPT_TARGET" ;;
    esac
done
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_SOURCE")" && pwd)"
PLUGIN_ROOT="$(dirname "$SCRIPT_DIR")"
# Every temporary file this script makes is removed through the one EXIT trap
# hooks/lib/exit-actions.sh owns, so the rules store's removal and the
# script's own never replace each other (CR-414).
source "$PLUGIN_ROOT/hooks/lib/exit-actions.sh"
# Its temporary files come from mktemp in TMPDIR, the plugin data directory or
# /tmp, never from a name built from the process id (CR-415).
source "$PLUGIN_ROOT/hooks/lib/private-temp.sh"

# =============================================================================
# The engine is not optional
# =============================================================================
# These four libraries ARE the gate: the severity of every finding, the
# validators that produce them, and the level arbitration between them all live
# there. Sourcing them under `if [[ -f ]]` meant a checkout missing one of them
# scanned nothing and exited 0, which is the one verdict a quality gate must
# never give by accident. ADR-0029 already says it for a timeout: no verdict is
# not a clean verdict. A missing library is the same case, so it exits 2 and
# names the file.
_CI_REQUIRED_LIBS=(config.sh rules-engine.sh pack-loader.sh precedence.sh)

_ci_source_engine() {
    local lib
    for lib in "${_CI_REQUIRED_LIBS[@]}"; do
        if [[ ! -f "$PLUGIN_ROOT/hooks/lib/$lib" ]]; then
            echo "craftsman-ci: $PLUGIN_ROOT/hooks/lib/$lib is missing." >&2
            echo "craftsman-ci: the gate cannot judge anything without it, so it reports no verdict. Reinstall the plugin." >&2
            exit 2
        fi
        # shellcheck source=/dev/null
        if ! source "$PLUGIN_ROOT/hooks/lib/$lib"; then
            echo "craftsman-ci: hooks/lib/$lib failed to load; refusing to report a verdict." >&2
            exit 2
        fi
    done
}

if [[ "${1:-}" == "ci" ]]; then
    shift
    # Parse ci-specific args
    CI_PROVIDER=""
    CI_CONFIG=""
    CI_SCAN_PATHS=()
    CI_PASSTHROUGH=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --provider)
                [[ $# -ge 2 ]] || { echo "craftsman-ci: --provider needs a name." >&2; exit 2; }
                CI_PROVIDER="$2"; shift 2 ;;
            --config)
                [[ $# -ge 2 ]] || { echo "craftsman-ci: --config needs a file." >&2; exit 2; }
                CI_CONFIG="$2"; shift 2 ;;
            --changed-only) CI_PASSTHROUGH+=("$1"); shift ;;
            --base)
                [[ $# -ge 2 ]] || { echo "craftsman-ci: --base needs a ref." >&2; exit 2; }
                CI_PASSTHROUGH+=("$1" "$2"); shift 2 ;;
            *)          CI_SCAN_PATHS+=("$1"); shift ;;
        esac
    done

    # A Claude directory install leaves the provider adapters out (CR-419):
    # the pipeline runs this mode from a checkout of the repository.
    if [[ ! -f "${SCRIPT_DIR}/adapters/adapter.sh" ]]; then
        echo "craftsman-ci: the pipeline mode needs ci/adapters/, which this install does not carry. Run it from a checkout of the BULDEE/ai-craftsman-superpowers repository on GitHub, as its ci/templates/ do." >&2
        exit 2
    fi
    source "${SCRIPT_DIR}/adapters/adapter.sh"
    # adapter_load sources the provider file but runs in a subshell when
    # captured via $(...), so we call it twice: once to get the name, then
    # source the provider file directly in the current shell.
    CI_PROVIDER=$(adapter_load "${CI_PROVIDER:-}")
    adapter_load "${CI_PROVIDER}" >/dev/null
    echo "craftsman-ci v${VERSION} - CI mode (${CI_PROVIDER})" >&2

    # Build args for adapter_run
    CI_RUN_ARGS=()
    [[ -n "$CI_CONFIG" ]] && CI_RUN_ARGS+=(--config "$CI_CONFIG")
    CI_RUN_ARGS+=("${CI_PASSTHROUGH[@]+"${CI_PASSTHROUGH[@]}"}")
    CI_RUN_ARGS+=("${CI_SCAN_PATHS[@]+"${CI_SCAN_PATHS[@]}"}")

    # mktemp, not PID: a predictable name in shared /tmp lets a co-tenant on a
    # CI runner pre-create or race the file that decides the gate result, and
    # the fallback to one wrote the report through a planted link (#227).
    if ! local_report=$(private_temp_make craftsman-report); then
        echo "craftsman-ci: no writable directory for the report (tried TMPDIR, the plugin data directory and /tmp), so this is not a pass." >&2
        exit 2
    fi
    # The adapters write the run's stderr beside the report, as <report>.log.
    _ci_drop_local_report() { rm -f "$local_report" "${local_report}.log"; }
    exit_actions_add _ci_drop_local_report
    adapter_run "$local_report" "${CI_RUN_ARGS[@]+"${CI_RUN_ARGS[@]}"}"

    adapter_annotate "$local_report"
    adapter_comment "$local_report"
    adapter_exit "$local_report"
    exit_code=$?
    rm -f "$local_report"
    exit "$exit_code"
fi

if [[ "${1:-}" == "export" ]]; then
    shift
    EXPORT_TARGET="agents-md"
    EXPORT_INTO=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --target) EXPORT_TARGET="${2:-agents-md}"; shift 2 ;;
            # codex-agents only: where the role files go. The default is the
            # project's .codex/agents/ (documented); on codex-cli 0.154.0 only
            # ~/.codex/agents/ was observed offered to spawn_agent, and this is
            # how the roles reach it without a copy step.
            --into) EXPORT_INTO="${2:-}"; shift 2 ;;
            *) shift ;;
        esac
    done
    export EXPORT_INTO
    # The doctrine is rendered FROM the rules engine, so it must be resolved
    # first: without it every rule falls back to its default severity and the
    # exported files would contradict what the gate actually enforces. Rule
    # ids, wording and grouping come from the registry the pack loader builds:
    # without it the Rules section renders empty, which reads as "nothing is
    # enforced".
    _ci_source_engine
    rules_init "$PWD" "$(rules_global_dir)" 2>/dev/null || true
    pack_loader_init 2>/dev/null || true
    source "${SCRIPT_DIR}/doctrine-export.sh"
    doctrine_export "$EXPORT_TARGET"
    exit $?
fi

# `baseline`: photograph the rule violations this repository already carries, so
# the gate stops refusing the first edit to a file for debt nobody in this
# session wrote. The structural ratchet does the same for complexity and size;
# this is the other half, and the two share one file.
#
# It is a scan plus a fold, deliberately: the counts have to come from the same
# validators and the same severity resolution the hooks use, or the mark would
# describe a state the gate never sees.
if [[ "${1:-}" == "baseline" ]]; then
    shift
    BASELINE_PATHS=()
    BASELINE_REMARK=false
    BASELINE_REASON=""
    BASELINE_KEEP_REPORT=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --re-baseline) BASELINE_REMARK=true; shift ;;
            # Where to keep the scan's JSON report: setup measures the
            # practices from it rather than scanning a second time (CR-438).
            --report)
                [[ $# -ge 2 ]] || { echo "craftsman-ci: --report needs a file." >&2; exit 2; }
                BASELINE_KEEP_REPORT="$2"; shift 2 ;;
            --reason) BASELINE_REASON="${2:-}"; shift 2 ;;
            *) BASELINE_PATHS+=("$1"); shift ;;
        esac
    done
    [[ ${#BASELINE_PATHS[@]} -eq 0 ]] && BASELINE_PATHS=(".")

    # A second run is refused. The command supplies the canonical reason itself
    # ("the state this repository arrived in"), which is true once and false
    # every time after: wired into CI, or simply run twice, it would adopt the
    # current state as inherited and pardon every violation written since the
    # first run, under a reason that says otherwise. The mark is taken by a
    # human, once, and re-taken only on purpose.
    # Resolved from the working directory, not by entering the first target.
    # `craftsman-ci baseline nope .` made the `cd` fail, left the variable
    # empty, and walked straight past the guard: exit 0, the success banner,
    # and every violation written since the first mark adopted as inherited.
    # A guard whose precondition can silently fail is not a guard.
    BASELINE_FILE="$(python3 -c \
        "import sys; sys.path.insert(0, '${PLUGIN_ROOT}/hooks/lib'); import ratchet; print(ratchet.project_root() / ratchet.BASELINE_NAME)" 2>/dev/null)"
    if [[ -z "$BASELINE_FILE" ]]; then
        echo "craftsman-ci: could not resolve the project root, refusing to write a baseline" >&2
        exit 1
    fi
    if [[ -f "$BASELINE_FILE" && "$BASELINE_REMARK" != true ]]; then
        echo "craftsman-ci: $BASELINE_FILE already exists." >&2
        echo "The mark is taken once. To re-take it on purpose, say why:" >&2
        echo "  craftsman-ci baseline ${BASELINE_PATHS[*]} --re-baseline --reason \"...\"" >&2
        exit 1
    fi
    if [[ "$BASELINE_REMARK" == true && -z "$BASELINE_REASON" ]]; then
        echo "craftsman-ci: --re-baseline requires --reason \"why\"" >&2
        exit 1
    fi

    # A file argument is refused. `ratchet.py init` guards a re-photograph
    # behind an explicit --reason, and this subcommand supplies the canonical
    # one itself: pointed at a single file it turns the one-way ratchet of
    # ADR-0025 into a two-way door, and records a reason ("the state this
    # repository arrived in") that is false the second time. Directories are
    # the unit of a baseline; a single file is the unit of a deliberate
    # re-mark, and that stays `ratchet.py init <file> --reason "..."`.
    for _baseline_target in "${BASELINE_PATHS[@]}"; do
        if [[ -f "$_baseline_target" ]]; then
            echo "craftsman-ci: baseline takes directories, not files." >&2
            echo "To re-mark one file on purpose, say why:" >&2
            echo "  python3 hooks/lib/ratchet.py init ${_baseline_target} --reason \"...\"" >&2
            exit 1
        fi
    done

    BASELINE_REPORT=$(private_temp_make craftsman-baseline) || exit 1
    _ci_drop_baseline_report() { rm -f "$BASELINE_REPORT"; }
    exit_actions_add _ci_drop_baseline_report

    echo "Scanning to record what is already there..."
    bash "$0" --format json "${BASELINE_PATHS[@]}" > "$BASELINE_REPORT" 2>/dev/null || true

    if [[ ! -s "$BASELINE_REPORT" ]]; then
        echo "craftsman-ci: the scan produced no report, refusing to write an empty baseline" >&2
        exit 1
    fi
    # Kept before the mark is taken, so a report that cannot be kept leaves
    # the repository as it was.
    if [[ -n "$BASELINE_KEEP_REPORT" ]] && ! cp "$BASELINE_REPORT" "$BASELINE_KEEP_REPORT"; then
        echo "craftsman-ci: could not keep the report at $BASELINE_KEEP_REPORT, no baseline was written" >&2
        exit 1
    fi

    # Structural marks first, rule counts folded in after.
    #
    # This order was the first fix: `ratchet.py init` rewrote each row from its
    # own measurement and overwrote a `rules` key written before it, so the
    # first version printed both success lines and produced a baseline with no
    # rules in it at all. Found by running it, not by reading it.
    #
    # It is no longer the fix. `_photograph_into` now carries forward every key
    # it did not measure, which is the real repair, because the same loss
    # happened on every later `init` and `update`, long after this command had
    # returned. Verified: swapping these two lines back no longer breaks
    # anything. The order stays because it states the intent, and because a
    # command should not depend on a guarantee living in another file.
    # PLUGIN_ROOT, not ${SCRIPT_DIR}/..: SCRIPT_DIR is the directory of the
    # symlink when this script is reached through one, so `bin/craftsman-ci ->
    # ci/craftsman-ci.sh` looked for the helpers under bin/ and wrote no
    # baseline at all, silently.
    BASELINE_WHY="initial baseline: the state this repository arrived in"
    RECORD_ARGS=()
    if [[ "$BASELINE_REMARK" == true ]]; then
        BASELINE_WHY="re-baseline: $BASELINE_REASON"
        # Only a re-mark the user asked for admits a rule that was not recorded
        # at the first mark. Without it, `record` lets an existing entry go down
        # and never up.
        RECORD_ARGS=(--re-baseline)
    fi
    python3 "${PLUGIN_ROOT}/hooks/lib/ratchet.py" init "${BASELINE_PATHS[@]}" \
        --reason "$BASELINE_WHY" 2>/dev/null || true
    python3 "${PLUGIN_ROOT}/hooks/lib/rule_baseline.py" record "$BASELINE_REPORT" \
        "${RECORD_ARGS[@]+"${RECORD_ARGS[@]}"}" || exit 1
    echo ""
    echo "Done. A violation already recorded here is reported but no longer blocks."
    echo "A new one, or one more of the same rule in the same file, still does."
    exit 0
fi

# `install-hooks`: the same gate from a terminal, as git pre-commit and
# pre-push hooks (CR-347). Needs no engine of its own: the hooks call back here.
if [[ "${1:-}" == "install-hooks" ]]; then
    shift
    source "${SCRIPT_DIR}/git-hooks.sh"
    git_hooks_install "$PLUGIN_ROOT/ci" "${1:-}"
    exit $?
fi

if [[ "${1:-}" == "init" ]]; then
    shift
    INIT_PROVIDER="github"
    if [[ "${1:-}" == "--provider" ]]; then
        INIT_PROVIDER="${2:-github}"
    fi

    TEMPLATE_DIR="${SCRIPT_DIR}/templates"
    # A Claude directory install leaves the templates out with the adapters
    # they call (CR-422).
    if [[ ! -d "$TEMPLATE_DIR" ]]; then
        echo "craftsman-ci: this install does not carry the pipeline templates. Take them from ci/templates/ in the BULDEE/ai-craftsman-superpowers repository on GitHub." >&2
        exit 2
    fi
    case "$INIT_PROVIDER" in
        github)
            mkdir -p .github/workflows
            cp "$TEMPLATE_DIR/craftsman-quality-gate.yml" .github/workflows/craftsman-quality-gate.yml
            echo "Created .github/workflows/craftsman-quality-gate.yml"
            ;;
        gitlab)
            cp "$TEMPLATE_DIR/.gitlab-ci.craftsman.yml" .gitlab-ci.craftsman.yml
            echo "Created .gitlab-ci.craftsman.yml"
            echo "Include in your .gitlab-ci.yml: include: '.gitlab-ci.craftsman.yml'"
            ;;
        bitbucket)
            if [[ -f "bitbucket-pipelines.yml" ]]; then
                echo "bitbucket-pipelines.yml already exists. Merge manually from:"
                echo "  $TEMPLATE_DIR/bitbucket-pipelines.craftsman.yml"
            else
                cp "$TEMPLATE_DIR/bitbucket-pipelines.craftsman.yml" bitbucket-pipelines.yml
                echo "Created bitbucket-pipelines.yml"
            fi
            ;;
        jenkins)
            cp "$TEMPLATE_DIR/Jenkinsfile.craftsman" Jenkinsfile.craftsman
            echo "Created Jenkinsfile.craftsman"
            ;;
        *)
            echo "Unknown provider: $INIT_PROVIDER. Use: github, gitlab, bitbucket, jenkins" >&2
            exit 2
            ;;
    esac
    exit 0
fi

# =============================================================================
# Argument parsing
# =============================================================================
while [[ $# -gt 0 ]]; do
    case "$1" in
        --format)
            [[ $# -ge 2 ]] || { echo "craftsman-ci: --format needs a value." >&2; exit 2; }
            FORMAT="$2"
            shift 2
            ;;
        --config)
            [[ $# -ge 2 ]] || { echo "craftsman-ci: --config needs a file." >&2; exit 2; }
            CONFIG_FILE="$2"
            shift 2
            ;;
        --changed-only)
            CHANGED_ONLY=true
            shift
            ;;
        --base)
            [[ $# -ge 2 ]] || { echo "craftsman-ci: --base needs a ref." >&2; exit 2; }
            CHANGED_BASE="$2"
            shift 2
            ;;
        --help|-h)
            cat <<EOF
craftsman-ci v${VERSION} - Craftsman Quality Gate

Usage:
  craftsman-ci [--format json|text] [--config FILE] [--changed-only [--base REF]] [paths...]
  craftsman-ci ci [--provider github|gitlab|bitbucket|jenkins|generic] [--config FILE] [--changed-only [--base REF]] [paths...]
  craftsman-ci init [--provider github|gitlab|bitbucket|jenkins]
  craftsman-ci baseline [--report FILE] [paths...]
  craftsman-ci export [--target agents-md|cursor|copilot|all]
  craftsman-ci install-hooks [--force]

Subcommands:
  ci        Run full CI adapter lifecycle (scan, annotate, comment, exit)
  init      Generate CI template for the specified provider
  baseline  Record what this repository already carries, so inherited debt reports without blocking
  export    Render the active rules as agent instruction files (AGENTS.md and friends)
  install-hooks  Gate commits and pushes made outside Claude Code (git pre-commit, pre-push)

Options:
  --format json|text    Output format (default: text)
  --config FILE         Path to .craft-config.yml (default: auto-detect)
  --changed-only        Validate only the files that differ from the base ref
                        (committed since the merge base, uncommitted, untracked).
                        Paths, when given, narrow that set; they never widen it.
  --base REF            The ref --changed-only diffs against (default: the CI
                        provider's target branch, else origin/main)
  --provider PROVIDER   CI provider (ci: auto-detect, init: github)
  paths...              Paths to scan (default: src/)

Exit codes:
  0  Clean - no violations, no warnings
  1  Warnings only
  2  Violations found
EOF
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
        *)
            SCAN_PATHS+=("$1")
            shift
            ;;
    esac
done

# =============================================================================
# Shared library loading (single source of truth with hooks)
# =============================================================================
PLUGIN_ROOT="$(dirname "$SCRIPT_DIR")"

# Provide defaults for Claude Code-specific env vars (standalone mode). The
# plugin root is not one of them (CR-422): every library sourced below finds
# the folder it reads beside itself when no host names a root
# (hooks/lib/plugin-dirs.sh), and a variable that hands the root alone to
# every child is what the Claude directory refuses.
export CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA:-${HOME}/.claude/plugins/data/craftsman}"

# Source shared libraries if available (plugin context)
SA_AVAILABLE=false

_ci_source_engine

# Level 2 and 3 are genuinely optional: they run the project's own analysers,
# and a project with none installed is still fully judged at Level 1.
if [[ -f "$PLUGIN_ROOT/hooks/lib/static-analysis.sh" ]]; then
    source "$PLUGIN_ROOT/hooks/lib/static-analysis.sh"
    SA_AVAILABLE=true
fi

# Level precedence is the same arbitration in both front-ends, and _ci_source_engine
# loaded it above. Resolving it in one front-end only would put the pipeline and
# the editor in disagreement on a project whose analysers are installed: green
# locally, red in CI, on a rule neither of them decided differently.

# Init packs (discovers and sources pack validators + SA tools)
if [[ -d "$PLUGIN_ROOT/packs" ]]; then
    pack_loader_init 2>/dev/null || true
fi

# Default scan paths. "src/" alone was not a default, it was an assumption: a
# Laravel app/, a monorepo packages/, a Next.js app/ matched nothing, and the
# pipeline then reported clean having opened no file at all. Every common
# source root that actually exists is scanned; main() refuses to pass on an
# empty scan, so a layout not listed here fails loudly instead of silently.
if [[ ${#SCAN_PATHS[@]} -eq 0 ]]; then
    DEFAULT_SCAN_USED=true
    for _candidate in src app lib libs packages apps; do
        [[ -d "$_candidate" ]] && SCAN_PATHS+=("$_candidate/")
    done
    [[ ${#SCAN_PATHS[@]} -eq 0 ]] && SCAN_PATHS=(".")
fi

# =============================================================================
# Config resolution (mirrors lib/config.sh but self-contained)
# =============================================================================
_parse_yml_value() {
    local key="$1"
    local file="$2"
    grep -E "^${key}:" "$file" 2>/dev/null | head -1 | awk '{print $2}' | tr -d '"' | tr -d "'"
}

# stderr is suppressed on rules_init for the same reason it is on pack_loader_init
# and sa_analyze_file: the adapters redirect this command's stderr into
# the JSON report file, so a single warning makes the report unparseable.
# rules-engine warns on any malformed custom rule, and .craft-config.yml
# is supplied by the repository under audit - so leaving stderr on let a
# pull request corrupt its own report and take the gate green with it.
#
# The rules engine is the only authority here. A self-contained parser used
# to stand in when it could not be sourced; that state now exits 2
# (_ci_source_engine), and a second table for strictness is exactly the
# duplication #37 removed from the severity path.
_ci_init_rules() {
    local global_dir
    global_dir=$(rules_global_dir)
    rules_init "$PWD" "$global_dir" 2>/dev/null

    # If --config was passed explicitly, feed it to the rules engine
    # (rules_init only looks for .craft-config.yml by convention name)
    if [[ -n "$CONFIG_FILE" && -f "$CONFIG_FILE" ]]; then
        _rules_parse_config "$CONFIG_FILE" "project"
    fi
    STRICTNESS="$_RULES_STRICTNESS"
}

# Stack: rules engine doesn't manage stack, so parse it ourselves
_ci_stack_from_config() {
    local config_path=""
    if [[ -n "$CONFIG_FILE" ]]; then
        config_path="$CONFIG_FILE"
    elif [[ -f "$PWD/.craft-config.yml" ]]; then
        config_path="$PWD/.craft-config.yml"
    fi
    [[ -n "$config_path" && -f "$config_path" ]] || return 0
    local yml_stack
    yml_stack=$(_parse_yml_value "stack" "$config_path")
    [[ -n "$yml_stack" ]] && STACK="$yml_stack"
    return 0
}

# Env var overrides, in the spelling Claude Code exports first
# (CLAUDE_PLUGIN_OPTION_<KEY>, uppercased), then the plugin's own
_ci_env_overrides() {
    _ci_opt="${CLAUDE_PLUGIN_OPTION_STRICTNESS:-${CLAUDE_PLUGIN_OPTION_strictness:-}}"; [[ -n "$_ci_opt" ]] && STRICTNESS="$_ci_opt"
    _ci_opt="${CLAUDE_PLUGIN_OPTION_STACK:-${CLAUDE_PLUGIN_OPTION_stack:-}}"; [[ -n "$_ci_opt" ]] && STACK="$_ci_opt"
    return 0
}

_resolve_config() {
    _ci_init_rules
    _ci_stack_from_config
    _ci_env_overrides
}
# block|warn|ignore for this rule on this file, the same three values the hook
# resolves. It used to be a boolean, which collapsed "ignore" into "warn": a
# directory that had switched a rule off still had every finding printed in the
# pipeline while the hook stayed silent on the same file.
_severity_for() {
    local rule="$1" file="${2:-}"
    # rules_severity_for_file, not rules_severity: the hooks honour a
    # directory-level .craft-rules.yml and CI did not, so a directory a
    # team had deliberately relaxed still failed the pipeline. That is the
    # drift this pipeline exists to not have.
    if [[ -n "$file" ]]; then
        # Absolute, because the walk up to the project root is what makes a
        # directory override apply. CI is handed paths relative to the
        # working directory, and a relative walk stops at "." without ever
        # reaching the root that holds the override.
        local abs_file="$file"
        [[ "$abs_file" != /* ]] && abs_file="$PWD/$file"
        rules_severity_for_file "$abs_file" "$rule"
    else
        rules_severity "$rule"
    fi
    return 0
}

# =============================================================================
# Violation storage
# Store violations in parallel arrays to avoid delimiter collisions.
# =============================================================================
V_FILES=()
V_LINES=()
V_RULES=()
V_MESSAGES=()
V_SEVERITIES=()

W_FILES=()
W_LINES=()
W_RULES=()
W_MESSAGES=()
W_SEVERITIES=()

# The language each finding's file resolved to, parallel to the arrays above,
# and the language of every scanned file: the practices measure (CR-438)
# divides by the scan's own count, never by a second walk that would drift.
V_LANGUAGES=()
W_LANGUAGES=()
SCANNED_LANGUAGES=()
_CI_CURRENT_LANGUAGE=""

FILES_SCANNED=0
FILES_DISCOVERED=0
FIND_PREDICATE=()

# Same funnel and same arbitration as the hook's add_violation: a finding a
# higher level claims is HELD here too, and scan_file flushes it once the
# analysers have had their say on that file.
#
# precedence.sh is required (_ci_source_engine): a run without it would report
# every Level 1 rule an analyser already answered for, which is a different
# verdict from the hook's on the same file.
# A file-level `craftsman-ignore: RULE` is honoured here too.
# `file_has_ignore` was defined in this file and never called: the hook
# suppressed the finding at the keyboard while the pipeline failed the
# build on it, which is the one disagreement these two front-ends are not
# allowed to have. The file is passed explicitly rather than read from
# _CI_CURRENT_FILE, because a flushed precedence finding arrives after the
# scan of its file has moved on.
_ci_silenced_by_marker() { # <file> <rule>
    _rule_marker_honoured "$2" && [[ -f "$1" ]] \
        && grep -qE "craftsman-ignore:[[:space:]]*[^#]*\b${2}\b" "$1" 2>/dev/null
}

# An empty answer means the resolver failed, not that the finding is minor.
# Testing only for "block" turned any rules-engine failure into a pipeline
# of warnings and a green build. Unknown resolves to block.
_ci_known_severity() { # <severity> <rule>: prints block or warn
    case "$1" in
        block|warn) printf '%s' "$1" ;;
        *)
            echo "craftsman-ci: severity unresolved for ${2}, treating as block" >&2
            printf 'block'
            ;;
    esac
}

# The same engine decision the hook applies. Written here at the same time
# as there, because the first version had it in the hook only: a file then
# passed at the keyboard and failed in the pipeline, which is the drift the
# parity tests exist to catch and did not, because neither knew to look.
# The same absolute form _severity_for resolves against. Passing the raw
# path here made the two halves of one decision walk different trees: the
# severity came from a walk up to the project root, and the baseline
# question was asked about a path resolved against the working directory.
# They coincide while the project root IS the working directory, which is
# a coincidence and not a guarantee.
_ci_held_by_baseline() { # <file> <rule> <severity>
    local abs_file="$1"
    [[ "$abs_file" != /* ]] && abs_file="$PWD/$1"
    type rules_baseline_holds >/dev/null 2>&1 && rules_baseline_holds "$abs_file" "$2" "$3"
}

_ci_record_finding() { # <severity> <file> <line> <rule> <message>
    if [[ "$1" == "block" ]]; then
        V_FILES+=("$2"); V_LINES+=("$3"); V_RULES+=("$4"); V_MESSAGES+=("$5"); V_SEVERITIES+=("error")
        V_LANGUAGES+=("$_CI_CURRENT_LANGUAGE")
    else
        W_FILES+=("$2"); W_LINES+=("$3"); W_RULES+=("$4"); W_MESSAGES+=("$5"); W_SEVERITIES+=("warning")
        W_LANGUAGES+=("$_CI_CURRENT_LANGUAGE")
    fi
}

_add_violation() {
    local file="$1" line="$2" rule="$3" message="$4"

    if precedence_defers "$rule" "$file"; then
        precedence_hold "$rule" "$file" "$line" "$message"
        return 0
    fi

    local severity
    severity=$(_severity_for "$rule" "$file")

    # The hook drops an ignored rule before it reaches any output. CI has to do
    # the same or the two disagree on a file the team switched the rule off for.
    [[ "$severity" == "ignore" ]] && return 0
    _ci_silenced_by_marker "$file" "$rule" && return 0

    severity=$(_ci_known_severity "$severity" "$rule")
    if _ci_held_by_baseline "$file" "$rule" "$severity"; then
        severity="warn"
        message="${message} (already present at the baseline, not blocking)"
    fi
    _ci_record_finding "$severity" "$file" "$line" "$rule" "$message$(_ci_zone_suffix "$file")"
}

# The zone a finding lands in, after a space, or nothing outside one. Absolute
# for the same reason as _severity_for: the walk must reach the project root.
_ci_zone_suffix() {
    local abs_file="$1"
    [[ "$abs_file" != /* ]] && abs_file="$PWD/$1"
    rules_zone_suffix "$abs_file"
}

# =============================================================================
# CI-compatible shims for pack validator API
# Pack validators (php-validator.sh, layer-validator.sh, etc.) call these
# functions which are normally provided by post-write-check.sh.
# These shims bridge the pack API to CI's violation storage arrays.
# =============================================================================
_CI_CURRENT_FILE=""
FILE_PATH=""
FILE_PATTERN=""

# A pack validator that knows where its rule fired puts the line at the front
# of the message: `line 12: Bare 'except:' - catch specific exceptions`. That
# is where it stayed, because both shims below passed a hardcoded "0", so every
# Level 1 finding reached the adapters on line 0 and every provider placed it
# at the top of the file. The information was in the report all along, in the
# one field no annotation reads.
#
# Prints "<line>|<message>", the prefix removed from the message when it was
# found. A validator that does not know its line still says 0, which the
# adapters read as "the whole file".
_ci_line_from_message() {
    local message="$1"
    if [[ "$message" =~ ^line[[:space:]]+([0-9]+):[[:space:]]*(.*)$ ]]; then
        printf '%s|%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        return 0
    fi
    printf '0|%s' "$message"
}

add_violation() {
    local rule="$1"
    local message="$2"
    local file="${3:-$_CI_CURRENT_FILE}"
    local parsed line
    parsed=$(_ci_line_from_message "$message")
    line="${parsed%%|*}"
    _add_violation "$file" "$line" "$rule" "${parsed#*|}"
}

add_warning() {
    local rule="$1"
    local message="$2"
    local parsed line
    parsed=$(_ci_line_from_message "$message")
    line="${parsed%%|*}"
    _add_violation "$_CI_CURRENT_FILE" "$line" "$rule" "${parsed#*|}"
}

# A rule the manifest declared never_ignorable (SEC*) is not silenced by any
# marker; same predicate as the hook's.
_rule_marker_honoured() {
    ! { type rule_never_ignorable >/dev/null 2>&1 && rule_never_ignorable "$1"; }
}

line_has_ignore() {
    local line="$1"
    local rule="$2"
    _rule_marker_honoured "$rule" || return 1
    echo "$line" | grep -qE "craftsman-ignore:\s*[^#]*\b${rule}\b" 2>/dev/null
}

file_has_ignore() {
    local rule="$1"
    _rule_marker_honoured "$rule" || return 1
    grep -qE "craftsman-ignore:\s*[^#]*\b${rule}\b" "$_CI_CURRENT_FILE" 2>/dev/null
}

metrics_record_violation() { :; }
metrics_file_pattern() { echo "$1"; }
metrics_init() { :; }

# The flush callback: a held finding no analyser answered for re-enters the
# funnel and is resolved, counted and reported like any other.
precedence_emit() {
    _add_violation "$2" "$3" "$1" "$4"
}

# The pipeline records no metrics - it is stateless by design and runs on a
# machine that is not the developer's. Defined rather than omitted so the two
# front-ends have the same shape and the difference is a decision on show,
# not an accident of what got implemented where.
precedence_note_superseded() {
    :
}

# Level 2/3 for one file. Its verdicts are emitted directly - never held,
# never superseded - and each code it reports is recorded as answered for, so
# the flush knows which held findings still need to come back.
_run_static_analysis() {
    local file="$1" sa_errors
    [[ "$SA_AVAILABLE" == true ]] || return 0
    sa_errors=$(sa_analyze_file "$file" 2>/dev/null) || true
    [[ -z "$sa_errors" ]] && return 0

    precedence_higher_level_begin
    while IFS= read -r err_line; do
        [[ -z "$err_line" ]] && continue
        # A clean run's coverage arrives as a record, the same way the hook
        # reads it: the adapter's own subshell keeps nothing it declared.
        case "$err_line" in
            "$SA_COVERED_RECORD"*)
                precedence_declare_covered "${err_line#"$SA_COVERED_RECORD"}"
                continue ;;
        esac
        local sa_code sa_lineno sa_msg
        sa_code=$(echo "$err_line" | cut -d: -f1)
        sa_lineno=$(echo "$err_line" | cut -d: -f2)
        sa_msg=$(echo "$err_line" | cut -d: -f3-)
        sa_msg="${sa_msg#"${sa_msg%%[![:space:]]*}"}"
        precedence_declare_covered "$sa_code"
        _add_violation "$file" "${sa_lineno:-0}" "$sa_code" "$sa_msg"
    done <<< "$sa_errors"
    precedence_higher_level_end
    return 0
}

# =============================================================================
# File scanner - delegates to pack validators (single source of truth)
# =============================================================================
# Discovered, as distinct from scanned. A file whose extension some
# installed pack declares counts as discovered even when that pack is not
# loaded here (an external pack absent from this machine, a pack gated by
# its own `compatibility.stack`): that is a deliberate exclusion and a
# legitimate pass. A repository where nothing was recognised at all is a
# gate that never ran. Counting only php|ts|tsx here is what let one PHP
# file silence this guard for every Python and Bash file in a mixed
# repository.
_ci_count_discovered() { # <file>
    lang_extension_is_known "$1" && FILES_DISCOVERED=$((FILES_DISCOVERED + 1))
    return 0
}

# Structural ratchet parity (ADR-0025): identical check to the hook.
# CI never writes the baseline; the pipeline is read-only. `check` alone
# writes a new file's row and moves a renamed one's, so the factory gate
# rewrote the tracked mark at every pass: `--read-only` judges the same way
# and writes nothing (CR-403).
# Anchored on the file, like the hook and the rule baseline (the mark above
# the file, not the pipeline's working directory).
_ci_check_ratchet() { # <file>
    command -v python3 >/dev/null 2>&1 || return 0
    { ! type rule_baseline_marked >/dev/null 2>&1 || rule_baseline_marked "$1"; } || return 0
    local ratchet_out ratchet_exit=0 ratchet_line
    ratchet_out=$(python3 "$PLUGIN_ROOT/hooks/lib/ratchet.py" check "$1" --read-only 2>/dev/null) || ratchet_exit=$?
    [[ $ratchet_exit -eq 1 && -n "$ratchet_out" ]] || return 0
    while IFS= read -r ratchet_line; do
        [[ -z "$ratchet_line" ]] && continue
        add_violation "RATCHET001" "structural regression: ${ratchet_line#RATCHET001 }" "$1"
    done <<< "$ratchet_out"
}

# Per file, not per run: a verdict on one file answers for nothing in the
# next, and a held finding must not survive into another file's flush. The
# baseline's occurrence counter is per file for the same reason, and it had
# no caller at all: a file reached twice through overlapping scan roots
# inherited the first pass's count and its recorded debt was read as new.
_ci_reset_per_file() {
    precedence_reset
    type rule_baseline_reset >/dev/null 2>&1 && rule_baseline_reset
    return 0
}

# Every finding of a file is recorded before scan_file returns, the flushed
# precedence ones included, so _CI_CURRENT_LANGUAGE is that file's language.
scan_file() {
    local file="$1" language=""
    language=$(lang_for_file "$file")
    _ci_count_discovered "$file"

    # Set globals for pack validator compatibility
    _CI_CURRENT_FILE="$file"
    _CI_CURRENT_LANGUAGE="$language"
    FILE_PATH="$file"
    FILE_PATTERN="$file"

    [[ -z "$language" ]] && return 0

    _ci_reset_per_file
    pack_dispatch_file "$file"
    _ci_check_ratchet "$file"

    # Static analysis Level 2/3 (PHPStan, ESLint, Deptrac, dependency-cruiser)
    _run_static_analysis "$file"

    # Custom rules: the engine's one pass, the same both hooks run (CR-171).
    rules_check_custom "$file" "$language"

    # Every emitter for this file has run. What no analyser answered for comes
    # back now, with the same severity resolution it would have had first time.
    precedence_flush

    FILES_SCANNED=$((FILES_SCANNED + 1))
    SCANNED_LANGUAGES+=("$language")
}

# Build find's -name predicate from the loaded packs' declared extensions.
#
# Fills the FIND_PREDICATE array. It used to return a string that the call site
# expanded unquoted, which meant `*.php` and its siblings were glob-expanded
# against the working directory before find ever saw them: one matching file at
# the repository root replaced a whole language with a single literal filename
# (deleting, for instance, every shell rule including SH004), and two aborted
# the walk outright with "unknown primary or operator". find then printed
# nothing and a dead scanner was indistinguishable from a clean tree.
#
# An array keeps every extension a separate argv element, so a pack manifest
# can never become argument structure. The conservative character class below
# stays as defence in depth rather than as the only barrier.
_find_name_predicate() {
    FIND_PREDICATE=()
    local extension
    while IFS= read -r extension; do
        [[ -z "$extension" ]] && continue
        [[ ! "$extension" =~ ^[A-Za-z0-9_+-]+$ ]] && continue
        [[ ${#FIND_PREDICATE[@]} -gt 0 ]] && FIND_PREDICATE+=(-o)
        FIND_PREDICATE+=(-name "*.${extension}")
    done <<< "$(lang_all_known_extensions)"

    # No pack, no language, nothing to walk. A predicate matching nothing keeps
    # find syntactically valid, and FILES_DISCOVERED staying at zero is what
    # makes the empty run report itself as "not a pass" rather than as green.
    if [[ ${#FIND_PREDICATE[@]} -eq 0 ]]; then
        FIND_PREDICATE=(-name "*.__craftsman_no_language__")
    fi
}

# =============================================================================
# --changed-only: the input filter that makes a pipeline affordable
#
# Measured on this repository: 83.2s for 197 files, 0.42s a file. Extrapolated
# to a real Symfony application, 3119 PHP files under src/, that is roughly 22
# minutes of CI per pull request and on the order of 3000 findings on the first
# run. A 22-minute job reporting 3000 findings on a one-file pull request goes
# to allow_failure within the week, and the CI half of the gate becomes
# decorative: the plugin's strongest claim is that the hooks and the pipeline
# enforce the same rules, and that claim is worth nothing on a job nobody
# blocks on.
#
# This is a filter on the INPUT, never a change to the engine. Severity
# resolution, pack dispatch and the parity with the hooks are untouched: a
# file in the diff is validated exactly as it always was, and a file outside it
# is validated next time it is touched. Two things it must not become, and both
# are asserted in tests/ci/test-changed-only.sh: a violation introduced in a
# changed file must still fail the job, and a run that finds no changed file
# must say so rather than report a clean scan of nothing.
# =============================================================================

# The ref the diff is taken against, in order of authority: an explicit
# --base, then CRAFTSMAN_BASE_REF, then what the CI provider already knows
# (each names the target branch of the pull request in its own variable), then
# the usual default branches. No ref at all is an error, never a full scan: a
# filter that silently widens to the whole repository would put the 22 minutes
# back on the day a runner's environment changes.
_ref_resolves() { # <ref>
    git rev-parse --verify --quiet "${1}^{commit}" >/dev/null 2>&1
}

# The three sources answer 0 (a base, printed), 1 (an error, said on stderr) or
# 2 (nothing named here, ask the next source).

# An explicit ref that does not resolve is an error, never a fallback. The
# first version walked on to origin/main when --base named a typo, which
# is a diff against the wrong branch reported with full confidence.
_base_from_flag() {
    [[ -n "${CHANGED_BASE:-}" ]] || return 2
    if _ref_resolves "$CHANGED_BASE"; then
        printf 'explicit %s' "$CHANGED_BASE"
        return 0
    fi
    echo "craftsman-ci: --base ${CHANGED_BASE} is not a ref this repository knows." >&2
    return 1
}

# A ref NAMED by the environment or by the provider is as explicit as
# --base, and gets the same treatment: an error when it does not resolve.
# The first version let `GITHUB_BASE_REF=develop` with `origin/develop`
# unfetched slide to a stale `origin/main`, and reported other people's
# commits as this pull request's violations with full confidence. The
# provider named the base; ignoring it is fail-wrong, not fail-closed.
_base_from_environment() {
    local candidate
    for candidate in \
        "${CRAFTSMAN_BASE_REF:-}" \
        "${GITHUB_BASE_REF:+origin/${GITHUB_BASE_REF}}" \
        "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME:+origin/${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}}" \
        "${BITBUCKET_PR_DESTINATION_BRANCH:+origin/${BITBUCKET_PR_DESTINATION_BRANCH}}" \
        "${CHANGE_TARGET:+origin/${CHANGE_TARGET}}"
    do
        [[ -z "$candidate" ]] && continue
        if _ref_resolves "$candidate"; then
            if [[ "$candidate" == "${CRAFTSMAN_BASE_REF:-}" ]]; then
                printf 'env %s' "$candidate"
            else
                printf 'provider %s' "$candidate"
            fi
            return 0
        fi
        echo "craftsman-ci: the base ref named by the environment, ${candidate}, is not a ref this repository knows (fetch it, or pass --base)." >&2
        return 1
    done
    return 2
}

# No ref was named anywhere. The default branches are a GUESS, said so on
# stderr and in the report, because a repository integrated on `develop`
# has an `origin/main` that exists and is months behind.
_base_guessed() {
    local candidate
    for candidate in origin/main origin/master main master; do
        if _ref_resolves "$candidate"; then
            echo "craftsman-ci: base guessed as ${candidate}; pass --base or set CRAFTSMAN_BASE_REF if your integration branch differs." >&2
            printf 'guess %s' "$candidate"
            return 0
        fi
    done
    return 1
}

_changed_base_ref() {
    local status=0
    _base_from_flag || status=$?
    [[ $status -ne 2 ]] && return "$status"
    status=0
    _base_from_environment || status=$?
    [[ $status -ne 2 ]] && return "$status"
    _base_guessed
}

# Every file that differs from the base: committed on this branch since the
# merge base (three-dot), plus the working tree against HEAD, plus untracked
# files, because a developer running this locally before committing wants the
# file they are editing, not only the ones they pushed. Deleted files are
# excluded (they cannot be validated), renames are kept under the new name.
_changed_files() {
    local base="$1"
    # --relative: git diff prints paths from the repository root, ls-files
    # prints them from the current directory, and scan_file opens them from
    # the current directory. Without it a run from a subdirectory (a monorepo
    # package) dropped every committed change as "not a file" and validated
    # nothing, with exit 0.
    #
    # NUL-delimited, with core.quotePath off. git quotes any path with a byte
    # above 127 (`"src/Domain/Soci\303\251t\303\251.php"`, quotes included), the
    # `-f` test downstream then failed on the quoted string, and a file with an
    # accent in its name dropped out of the diff: a violation in it passed
    # green. A tab or a newline in the name did the same.
    {
        git -c core.quotePath=false diff -z --relative --name-only --diff-filter=ACMR "${base}...HEAD" 2>/dev/null
        git -c core.quotePath=false diff -z --relative --name-only --diff-filter=ACMR HEAD 2>/dev/null
        git -c core.quotePath=false ls-files -z --others --exclude-standard 2>/dev/null
    }
}

# A scan path as the user typed it, in the form git prints: no leading ./,
# no trailing /, and an absolute path under $PWD made relative. "./src" and
# "$PWD/src" used to match nothing and report Nothing to validate, exit 0.
_changed_normalise_path() {
    local path="$1" resolved
    # Through the filesystem when it exists, so `src/../src`, `../repo/src` and
    # a symlinked spelling all land on the same string git prints. A path that
    # does not exist keeps the string treatment below and matches nothing,
    # which is the right answer for a scope that is not there.
    if [[ -d "$path" ]]; then
        resolved=$(cd "$path" 2>/dev/null && pwd -P) && path="$resolved"
    elif [[ -f "$path" ]]; then
        resolved=$(cd "${path%/*}" 2>/dev/null && pwd -P) && path="${resolved}/${path##*/}"
    fi
    local here
    here=$(pwd -P)
    case "$path" in
        "$here") path="." ;;
        "$here"/*) path="${path#"$here"/}" ;;
    esac
    while [[ "$path" == ./* ]]; do path="${path#./}"; done
    path="${path%/}"
    printf '%s' "${path:-.}"
}

# The same exclusions the directory walk applies, on the same names: a file
# under vendor/ or dist/ is not the project's code whichever way it was found.
_changed_is_pruned() {
    local file="$1" segment
    local IFS=/
    for segment in $file; do
        case "$segment" in
            vendor|node_modules|.git|dist|build|var) return 0 ;;
        esac
    done
    return 1
}

# The changed files under the requested scan paths, default roots included:
# the paths are the SCOPE and the diff is the FILTER. Only files some pack
# declares an extension for count, which is what the walk's -name predicate
# does: a pull request that changes README.md alone has nothing to validate,
# and must say so rather than fail as "no source file was found".
_changed_in_scope() {
    local file path in_scope
    local -a scope=()
    for path in "${SCAN_PATHS[@]}"; do
        scope+=("$(_changed_normalise_path "$path")")
    done
    while IFS= read -r -d '' file; do
        [[ -z "$file" || ! -f "$file" ]] && continue
        # The comment file the generic and Jenkins adapters write into the
        # working tree is untracked, so the second consecutive run found it in
        # the diff and failed as "no source file was found".
        [[ "${file##*/}" == "craftsman-comment.md" ]] && continue
        _changed_is_pruned "$file" && continue
        if ! lang_extension_is_known "$file"; then
            continue
        fi
        in_scope=false
        for path in "${scope[@]}"; do
            [[ "$path" == "." || "$file" == "$path" || "$file" == "$path"/* ]] && in_scope=true
        done
        [[ "$in_scope" == true ]] && printf '%s\0' "$file"
    done
}

# Sets CHANGED_BASE_SOURCE and CHANGED_BASE_RESOLVED, or exits 2 with the reason.
# Two words on stdout, because this runs in a subshell and a variable set
# inside `_changed_base_ref` would be gone before the report could read it.
_resolve_changed_base() {
    local resolved base
    if ! resolved=$(_changed_base_ref); then
        {
            echo "craftsman-ci: --changed-only could not resolve a base ref."
            echo "  Pass --base <ref>, set CRAFTSMAN_BASE_REF, or fetch the target branch"
            echo "  (a shallow clone without it is the usual cause)."
        } >&2
        exit 2
    fi
    CHANGED_BASE_SOURCE="${resolved%% *}"
    base="${resolved#* }"
    if ! git merge-base "$base" HEAD >/dev/null 2>&1; then
        {
            echo "craftsman-ci: --changed-only found no merge base between ${base} and HEAD."
            echo "  Fetch enough history for the base ref (fetch-depth: 0, or git fetch --unshallow)."
        } >&2
        exit 2
    fi
    CHANGED_BASE_RESOLVED="$base"
}

apply_changed_only() {
    [[ "$CHANGED_ONLY" == true ]] || return 0

    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "craftsman-ci: --changed-only needs a git repository, and this is not one." >&2
        exit 2
    fi
    _resolve_changed_base

    local file
    local -a changed_paths=()
    # A Bash variable cannot hold NUL, but an array element can hold every other
    # byte a filename contains, including a newline. Keep the records framed
    # until each complete path has reached its own array element. SCAN_PATHS is
    # replaced only after the process substitution: its subshell reads the
    # original array as the requested scope.
    while IFS= read -r -d '' file; do
        changed_paths+=("$file")
    done < <(_changed_files "$CHANGED_BASE_RESOLVED" | _changed_in_scope)

    if [[ ${#changed_paths[@]} -eq 0 ]]; then
        # Not a pass and not a failure: nothing to validate, said out loud.
        # main() refuses a scan that opened no file, and this is the one case
        # where that is the correct state rather than a misconfiguration.
        CHANGED_NONE=true
        SCAN_PATHS=()
        return 0
    fi
    SCAN_PATHS=("${changed_paths[@]}")
}

# Every file of one scan root, NUL-framed, appended to the list file.
# Dependency and build trees are not the project's code, and the
# walk had no exclusions at all: harmless while the default was
# src/, ruinous the moment a path resolves to the repository root.
#
# find's stderr is NOT discarded. Silencing it is what hid the
# broken predicate above for the life of the pipeline; a walk that
# complains has to reach the build log, and a walk that found
# nothing is caught by the FILES_DISCOVERED guard in main().
_list_scan_root() { # <directory> <list file>
    local file
    _find_name_predicate
    while IFS= read -r -d '' file; do
        printf '%s\0' "$file" >> "$2"
    done < <(find "$1" \
        \( -name vendor -o -name node_modules -o -name .git \
           -o -name dist -o -name build -o -name var \) -prune -o \
        -type f \( "${FIND_PREDICATE[@]}" \) -print0)
}

scan_paths() {
    local path file list unique
    list=$(private_temp_make craftsman-scan) || return 1
    unique=$(private_temp_make craftsman-scan-unique) || { rm -f "$list"; return 1; }

    for path in "${SCAN_PATHS[@]}"; do
        if [[ -f "$path" ]]; then
            printf '%s\0' "$path" >> "$list"
        elif [[ -d "$path" ]]; then
            _list_scan_root "$path" "$list"
        fi
    done

    # Deduplicate on the same normalised key as before, but never serialise a
    # path as a line or a tab-separated field. Python preserves arbitrary path
    # bytes with surrogateescape and gives us a portable alternative to sort -z.
    if ! python3 "$SCRIPT_DIR/path_list.py" "$PWD" < "$list" > "$unique"; then
        echo "craftsman-ci: could not normalise the scan paths; no verdict is reported as clean." >&2
        rm -f "$list" "$unique"
        return 1
    fi

    # Redirect, not a pipe: a pipe puts scan_file in a subshell and every
    # counter it increments dies there.
    while IFS= read -r -d '' file; do
        scan_file "$file"
    done < "$unique"

    rm -f "$list" "$unique"
}

# =============================================================================
# Output: text format
# =============================================================================
# The debt the scanned tree carries (CR-352): `(debt: why, until: trigger)`
# markers, the ones with no trigger and the ones whose date passed. Reported,
# never gating: the rule already ruled when the marker went in.
DEBT_MARKERS=0
DEBT_NO_TRIGGER=0
DEBT_OVERDUE=0
_debt_ledger() {
    command -v python3 >/dev/null 2>&1 || return 0
    local counts
    counts=$(python3 "$PLUGIN_ROOT/hooks/lib/debt_ledger.py" "$PWD" "${SCAN_PATHS[@]}" 2>/dev/null \
        | jq -r '[.debt, .no_trigger, .overdue] | @tsv' 2>/dev/null) || return 0
    [[ -n "$counts" ]] || return 0
    IFS=$'\t' read -r DEBT_MARKERS DEBT_NO_TRIGGER DEBT_OVERDUE <<< "$counts"
}

_debt_line() {
    echo "Debt: ${DEBT_MARKERS} marker(s), ${DEBT_NO_TRIGGER} without a trigger, ${DEBT_OVERDUE} past its date"
}

# One finding row. The file name is printed once, above the rows of its own.
_TEXT_CURRENT_FILE=""
_text_row() { # <file> <line> <rule> <message> <severity>
    if [[ "$1" != "$_TEXT_CURRENT_FILE" ]]; then
        [[ -n "$_TEXT_CURRENT_FILE" ]] && echo ""
        echo "$1"
        _TEXT_CURRENT_FILE="$1"
    fi
    printf "  %s:0  %-8s  %-55s  %s\n" "$2" "$5" "$4" "$3"
}

# The count stays the last line: pipelines read it with tail -1.
_text_summary() { # <violations> <warnings>
    echo ""
    _debt_line
    if [[ $1 -gt 0 ]]; then
        echo "x ${1} violation(s), ${2} warning(s) in ${FILES_SCANNED} file(s)"
    else
        echo "! 0 violations, ${2} warning(s) in ${FILES_SCANNED} file(s)"
    fi
}

output_text() {
    local total_violations=${#V_FILES[@]} total_warnings=${#W_FILES[@]} i

    echo "craftsman-ci v${VERSION} - Quality Gate"
    echo "==================================="
    echo "Config: ${STRICTNESS}, ${STACK}"
    echo ""

    if [[ $total_violations -eq 0 && $total_warnings -eq 0 ]]; then
        _debt_line
        echo "No issues found in ${FILES_SCANNED} file(s)."
        return
    fi

    _TEXT_CURRENT_FILE=""
    for i in "${!V_FILES[@]}"; do
        _text_row "${V_FILES[$i]}" "${V_LINES[$i]}" "${V_RULES[$i]}" "${V_MESSAGES[$i]}" "${V_SEVERITIES[$i]}"
    done
    for i in "${!W_FILES[@]}"; do
        _text_row "${W_FILES[$i]}" "${W_LINES[$i]}" "${W_RULES[$i]}" "${W_MESSAGES[$i]}" "${W_SEVERITIES[$i]}"
    done
    _text_summary "$total_violations" "$total_warnings"
}

# =============================================================================
# Output: JSON format
# =============================================================================
_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\b'/\\b}"
    s="${s//$'\f'/\\f}"
    printf '%s\n' "$s"
}

# One entry of the violations array, led by a comma after the first.
_JSON_FIRST=true
_json_entry() { # <rule> <file> <line> <message> <severity> <language>
    local file msg language
    file=$(_json_escape "$2")
    msg=$(_json_escape "$4")
    language=$(_json_escape "$6")
    [[ "$_JSON_FIRST" != "true" ]] && printf ','
    printf '\n    {"rule":"%s","file":"%s","line":%s,"message":"%s","severity":"%s","language":"%s"}' "$1" "$file" "$3" "$msg" "$5" "$language"
    _JSON_FIRST=false
}

_json_entries() {
    local i
    _JSON_FIRST=true
    for i in "${!V_FILES[@]}"; do
        _json_entry "${V_RULES[$i]}" "${V_FILES[$i]}" "${V_LINES[$i]}" "${V_MESSAGES[$i]}" "critical" "${V_LANGUAGES[$i]}"
    done
    for i in "${!W_FILES[@]}"; do
        _json_entry "${W_RULES[$i]}" "${W_FILES[$i]}" "${W_LINES[$i]}" "${W_MESSAGES[$i]}" "warning" "${W_LANGUAGES[$i]}"
    done
}

_json_scope() {
    cat <<EOF
  "scope": {
    "changed_only": ${CHANGED_ONLY},
    "base": "${CHANGED_BASE_RESOLVED}",
    "base_source": "${CHANGED_BASE_SOURCE}"
  },
EOF
}

# {"<language>": <files scanned>, ...}. Bash 3.2 has no associative array,
# so the scanned languages are counted at render time.
_json_files_by_language() {
    local count language first=true
    printf '{'
    while read -r count language; do
        [[ -z "$language" ]] && continue
        [[ "$first" == true ]] || printf ', '
        printf '"%s": %s' "$(_json_escape "$language")" "$count"
        first=false
    done < <(printf '%s\n' "${SCANNED_LANGUAGES[@]+"${SCANNED_LANGUAGES[@]}"}" | sort | uniq -c)
    printf '}'
}

_json_summary() { # <violations> <warnings>
    cat <<EOF
  "summary": {
    "files_scanned": ${FILES_SCANNED},
    "files_by_language": $(_json_files_by_language),
    "violations": ${1},
    "warnings": ${2},
    "debt": {"markers": ${DEBT_MARKERS}, "no_trigger": ${DEBT_NO_TRIGGER}, "overdue": ${DEBT_OVERDUE}}
  },
EOF
}

output_json() {
    local timestamp
    timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")

    cat <<EOF
{
  "version": "${VERSION}",
  "timestamp": "${timestamp}",
  "config": {
    "strictness": "${STRICTNESS}",
    "stack": "${STACK}"
  },
$(_json_scope)
$(_json_summary "${#V_FILES[@]}" "${#W_FILES[@]}")
  "violations": [$(_json_entries)
  ]
}
EOF
}

# =============================================================================
# Main
# =============================================================================
# Packs are sourced at startup, before --config and .craft-config.yml have been
# read, so that first load ran against the default stack. The stack filter is
# what decides which languages exist, so the registry has to be rebuilt once the
# real stack is known: otherwise `--config stack=symfony` still validates .ts,
# because the React pack was admitted before anyone knew it should not be.
_rebuild_registry_for_stack() {
    [[ -d "$PLUGIN_ROOT/packs" ]] || return 0
    export CLAUDE_PLUGIN_OPTION_stack="$STACK" CLAUDE_PLUGIN_OPTION_STACK="$STACK"
    _pack_reset
    pack_loader_init 2>/dev/null || true
}

_emit_report() {
    case "$FORMAT" in
        json)  output_json ;;
        text)  output_text ;;
        *)
            echo "Unknown format: $FORMAT. Use json or text." >&2
            exit 2
            ;;
    esac
}

# A gate that opened no file has not passed, it has not run. Reporting
# clean on files_scanned=0 is the failure mode secrets-scan.sh already
# guards with assert_scanner_is_live, and this pipeline had no equivalent:
# any repository whose sources sit outside the default roots got a green
# build with nothing inspected.
_refuse_empty_scan() {
    [[ $FILES_DISCOVERED -eq 0 ]] || return 0
    if [[ "$CHANGED_NONE" == true ]]; then
        # The one empty scan that is a true statement: nothing differs from the
        # base, so there is nothing to validate. Said explicitly, because a
        # silent green here would be indistinguishable from a filter that
        # matched nothing by mistake.
        # The JSON report was already written above with files_scanned 0 and
        # scope.changed_only true, which is the shape an adapter reads. Text
        # gets the sentence.
        [[ "$FORMAT" != "json" ]] && echo "craftsman-ci: --changed-only found no file differing from ${CHANGED_BASE_RESOLVED}. Nothing to validate."
        exit 0
    fi
    {
        echo "craftsman-ci: no source file was found, so this is not a pass."
        echo "  scanned: ${SCAN_PATHS[*]}"
        echo "  stack:   ${STACK}"
        echo "  languages: $(lang_registered | tr '\n' ' ')"
        echo "  Pass the source paths explicitly, or set stack: in .craft-config.yml."
    } >&2
    exit 2
}

main() {
    _resolve_config
    _rebuild_registry_for_stack
    apply_changed_only
    scan_paths
    _debt_ledger
    _emit_report
    _refuse_empty_scan

    if [[ ${#V_FILES[@]} -gt 0 ]]; then
        exit 2
    elif [[ ${#W_FILES[@]} -gt 0 ]]; then
        exit 1
    fi
    exit 0
}

main
