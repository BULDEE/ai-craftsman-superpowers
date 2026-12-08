#!/usr/bin/env bash
# =============================================================================
# Two CI gates, one definition, run by the workflow and by tests/run-tests.sh
# (CR-364). They lived inline in ci.yml, so the local suite passed 306 of 306
# while pull request #146 failed on both: a script without its exec bit, and
# files the structural ratchet had never marked.
#
#   ci-gates.sh list-scripts       every shell script the CI validates
#   ci-gates.sh exec-bits          entry points carry the exec bit
#   ci-gates.sh ratchet <base>     files changed since <base> match their mark
#   ci-gates.sh previous-release   the release HEAD is judged against, or nothing
#   ci-gates.sh python-floor       every hooks/lib module imports from the root
#   ci-gates.sh ruff-bugs          ruff F,E9 over hooks/lib and pack hooks (CR-417)
#   ci-gates.sh shellcheck-errors  ShellCheck error severity on every script
#
# Exit 0 is a pass, 1 a finding, 2 a usage error, 3 a tool missing from PATH.
#
# Run from the repository root.
# =============================================================================
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

list_scripts() {
    find hooks ci scripts packs .github/scripts tests bin -type f \
        \( -name "*.sh" -o -name "craftsman-ci" -o -name "craftsman-validate" \) \
        ! -path "*/node_modules/*" ! -path "*/fixtures/*" ! -path "*/canonical/*" 2>/dev/null \
        | sort
}

# The mode CI checks out is the one git recorded, not the one on this disk: a
# chmod never staged passes here and fails there. An untracked file has no
# recorded mode yet, so its disk mode is the best witness.
_executable() {
    local mode
    mode=$(git ls-files -s -- "$1" 2>/dev/null | cut -d' ' -f1)
    [[ -n "$mode" ]] && { [[ "$mode" == 100755 ]]; return; }
    [[ -x "$1" ]]
}

# Only direct-exec entry points need the exec bit. Sourced libraries
# (hooks/lib/*, pack validators via pack-loader.sh) and test files invoked as
# `bash <file>` (run-tests.sh, hooks.json) do not.
exec_bits() {
    local script failed=0
    while IFS= read -r script; do
        [[ -z "$script" ]] && continue
        case "$script" in
            tests/run-tests.sh) ;;
            hooks/lib/*|packs/*|tests/*) continue ;;
        esac
        if _executable "$script"; then
            echo "✓ $script is executable"
        else
            echo "✗ $script is not executable"
            failed=1
        fi
    done < <(list_scripts)
    return "$failed"
}

_ratchet_help() {
    echo ""
    echo "A touched file does not match its committed mark."
    echo "RATCHET001: a function grew. Bring it back under its budget,"
    echo "or raise the budget on purpose in this same pull request:"
    echo "  python3 hooks/lib/ratchet.py init <file> --reason \"...\""
    echo "The reason replaces the previous one; git keeps the history."
    echo "slack or unmarked: the file improved or is new, and the mark"
    echo "never heard of it. Run the command printed above and commit"
    echo ".craftsman-baseline.json, so the file cannot grow back unseen."
}

# Changed since <base>: committed, staged, unstaged and untracked alike, so a
# local run judges what the next push would carry.
_changed_since() {
    { git diff --name-only --diff-filter=d "$1"; git ls-files --others --exclude-standard; } | sort -u
}

# The repository's own mark, named: it pins the anchor to the repository root,
# so neither CRAFTSMAN_PROJECT_ROOT nor a nested baseline redirects the verdict,
# and a file the mark cannot place fails instead of passing. --read-only keeps
# the committed file as git has it: the gate used to judge a copy in the temp
# directory, where the anchor sat beside the copy and every changed file
# passed (CR-410).
_ratchet_file() { # <file> <baseline>: names the file and its lines when it fails
    local file="$1" out
    [[ -f "$file" ]] || return 0
    out=$(python3 "$PLUGIN_ROOT/hooks/lib/ratchet.py" check "$file" --tight \
        --read-only --baseline "$2" 2>/dev/null) && return 0
    echo "✗ $file"
    echo "$out" | sed 's/^/    /'
    return 1
}

# No mark is no verdict: with a missing baseline, check would pass every file.
ratchet() {
    local base="$1" file failed=0 mark="$PWD/.craftsman-baseline.json"
    [[ -f "$mark" ]] || { echo "no $mark: the ratchet has no mark to judge changed files against"; return 1; }
    while IFS= read -r file; do
        _ratchet_file "$file" "$mark" || failed=1
    done < <(_changed_since "$base")
    [[ $failed -eq 0 ]] && { echo "SUCCESS: no structural regression on changed files."; return 0; }
    _ratchet_help
    return 1
}

# The release this tree is judged against, for the release run and the local
# suite alike (CR-411). On a release tag, the tag on HEAD is the release being
# judged: the base is the one before it, reached from HEAD's parent. Between
# releases, the base is the last tag reachable from HEAD itself.
previous_release() {
    local release='v[0-9]*.[0-9]*.[0-9]*' from=HEAD
    git describe --tags --exact-match --match "$release" HEAD >/dev/null 2>&1 && from=HEAD^
    git describe --tags --abbrev=0 --match "$release" "$from" 2>/dev/null || true
}

# Loads one module the way the floor does: by file, from the repository root,
# so its own directory is not on the path unless the module puts it there.
_import_module() { # <module>
    python3 - "$1" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", sys.argv[1])
module = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(module)
except SystemExit:
    pass
PY
}

# Every hook library imports with the python3 on PATH, from outside its
# directory (CR-416). The release run sets up the oldest supported Python
# first, so there it also catches a syntax newer than the floor.
python_floor() {
    local module failed=0
    echo "python floor with $(python3 --version 2>&1)"
    for module in hooks/lib/*.py; do
        [[ -f "$module" ]] || continue
        if _import_module "$module"; then
            echo "  ok   $module"
        else
            echo "  FAIL $module"
            failed=1
        fi
    done
    return "$failed"
}

# A missing tool is its own outcome, exit 3, told apart from a pass (0), a
# finding (1) and a usage error (2): no verdict is not a clean verdict.
_require() { # <tool>
    command -v "$1" >/dev/null 2>&1 && return 0
    echo "$1 not found on PATH: not run" >&2
    exit 3
}

# Bugs only, F and E9: unused imports, undefined names, syntax errors. Style
# is a taste call, informational in the workflow. --no-cache because the
# repository neither configures nor ignores .ruff_cache.
ruff_bugs() {
    _require ruff
    local files=()
    shopt -s nullglob
    files=(hooks/lib/*.py packs/*/hooks/*.py)
    shopt -u nullglob
    echo "ruff-bugs with $(ruff --version)"
    [[ ${#files[@]} -gt 0 ]] || { echo "no file matches hooks/lib/*.py or packs/*/hooks/*.py: nothing judged"; return 1; }
    ruff check --no-cache --select F,E9 "${files[@]}" && return 0
    return 1
}

# Error severity only: real bugs. Warnings stay informational, since scripts
# share globals across `source` calls that -x cannot always trace.
shellcheck_errors() {
    _require shellcheck
    local script failed=0
    echo "shellcheck-errors with ShellCheck $(shellcheck --version | sed -n 's/^version: //p')"
    while IFS= read -r script; do
        [[ -z "$script" ]] && continue
        shellcheck -x -S error "$script" && continue
        echo "✗ $script"
        failed=1
    done < <(list_scripts)
    [[ $failed -eq 0 ]] && echo "✓ No error-severity ShellCheck finding"
    return "$failed"
}

case "${1:-}" in
    list-scripts) list_scripts ;;
    previous-release) previous_release ;;
    exec-bits) exec_bits ;;
    python-floor) python_floor ;;
    ruff-bugs) ruff_bugs ;;
    shellcheck-errors) shellcheck_errors ;;
    ratchet) [[ -n "${2:-}" ]] || { echo "usage: ci-gates.sh ratchet <base>" >&2; exit 2; }; ratchet "$2" ;;
    *) echo "usage: ci-gates.sh list-scripts | exec-bits | python-floor | ruff-bugs | shellcheck-errors | ratchet <base> | previous-release" >&2; exit 2 ;;
esac
