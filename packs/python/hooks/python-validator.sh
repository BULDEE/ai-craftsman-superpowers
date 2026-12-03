#!/usr/bin/env bash
# =============================================================================
# Python Regex Validator - Python Pack
# Provides pack_validate_python() for the pack-loader pipeline.
#
# Rules: PY001-007, WARN-PY001
# Requires: add_violation(), add_warning(), line_has_ignore(), FILE_PATH
#   These are provided by the orchestrator (post-write-check.sh) before sourcing.
#
# NOTE: This file is source'd by pack-loader, NOT executed directly.
#   Do NOT add set -euo pipefail - it would affect the sourcing script.
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)
# =============================================================================

# A rule that cannot run is not a rule that passed. Every check below that
# needs python3 returned silently without it, so on a machine that has none the
# pack reported every file clean and nothing said otherwise. Same shape as the
# sqlite3 guard in metrics-db.sh. Announced once per process rather than once
# per rule, because the point is to be noticed, not to be noisy.
_PY_PACK_PY3_WARNED=""
_py_pack_has_python3() {
    command -v python3 >/dev/null 2>&1 && return 0
    if [[ -z "${_PY_PACK_PY3_WARNED}" ]]; then
        _PY_PACK_PY3_WARNED=1
        echo "craftsman: python3 not found, PY001, PY002, PY006, PY007, PY008, GOD001 and NEST001 were not run" >&2
    fi
    return 1
}

_PY_PACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_PY_AST_CHECKS="${_PY_PACK_DIR}/python_ast_checks.py"

# Parse once before any other rule. A syntax error used to make every AST
# helper return no findings, which the orchestrator then reported as clean.
# PY008 is owned by the pack manifest; add_violation alone resolves severity.
# It comes from the same interpreter start as every other rule (#155).
_check_py008() {
    _py_pack_has_python3 || return 0
    _py_ast_load "$1"
    local result
    result=$(printf '%s\n' "$_PY_AST_OUT" | sed -n 's/^PY008|//p' | head -1)
    [[ -z "$result" ]] && return 0
    add_violation "PY008" "$result"
    return 1
}

_check_py001() {
    # Tokenised, not grepped (python_names.py): the regex read raw lines, so a
    # docstring line starting with an English article looked like a two-letter
    # variable and the rule blocked writes on prose.
    _check_py_ast "PY001" "$1"
}

_check_py002() { _check_py_ast "PY002" "$1"; }

_check_py004() {
    local file="$1"
    local bare_except_line
    while IFS= read -r bare_except_line; do
        [[ -z "$bare_except_line" ]] && continue
        add_violation "PY004" "line ${bare_except_line}: Bare 'except:' - catch specific exceptions"
    done < <(grep -nE '^\s*except\s*:' "$file" 2>/dev/null | cut -d: -f1)
}

# PY006 and PY007 run their AST pass from python_ast_checks.py, next to this
# file: the pack owns its analyser. It lived in hooks/lib for two releases,
# where the core carried a Python checker no other pack could use, rather
# than from a heredoc: inline, they pushed this file past its structural budget
# and put the logic beyond the reach of ruff and of the test suite.
# The check name is passed lowercased by the caller rather than derived with
# ${rule,,}: that expansion needs bash 4, and macOS still ships bash 3.2.
_check_py_ast() {
    local rule="$1" message
    _py_pack_has_python3 || return 0
    _py_ast_load "$2"
    while IFS= read -r message; do
        [[ -z "$message" ]] && continue
        if [[ " PY001 PY002 PY005 GOD001 NEST001 " == *" $rule "* || "$rule" == SEC* ]]; then
            add_violation "$rule" "$message"
        else
            add_warning "$rule" "$message"
        fi
    done < <(printf '%s\n' "$_PY_AST_OUT" | sed -n "s/^${rule}|//p")
}

# One interpreter start for PY003, PY005, PY006, PY007 and WARN-PY001: the
# helper's `all` mode prefixes each message with its rule. Loaded in this
# shell, never in a process substitution, or the cache dies with the subshell.
# PY003, PY005 and WARN-PY001 were greps over single lines, so a signature
# split over lines hid its return annotation and its mutable default (CR-373).
_PY_AST_FILE=""
_PY_AST_OUT=""
_py_ast_load() { # <file>
    [[ "$_PY_AST_FILE" == "$1" ]] && return 0
    _PY_AST_OUT=$(python3 "$_PY_AST_CHECKS" pack "$1" 2>/dev/null)
    _PY_AST_FILE="$1"
}

_check_py003() { _check_py_ast "PY003" "$1"; }
_check_py005() { _check_py_ast "PY005" "$1"; }
_check_py006() { _check_py_ast "PY006" "$1"; }
_check_py007() { _check_py_ast "PY007" "$1"; }
_check_warn_py001() { _check_py_ast "WARN-PY001" "$1"; }

_check_god001() { _check_py_ast "GOD001" "$1"; }
_check_nest001() { _check_py_ast "NEST001" "$1"; }

pack_validate_python() {
    local file="$1"
    _PY_AST_FILE=""   # a new pass reads the file again
    _check_py008 "$file" || return 0
    _check_py001 "$file"
    _check_py002 "$file"
    _check_py003 "$file"
    _check_py004 "$file"
    _check_py005 "$file"
    _check_py006 "$file"
    _check_py007 "$file"
    _check_warn_py001 "$file"
    _check_god001 "$file"
    _check_nest001 "$file"
}
