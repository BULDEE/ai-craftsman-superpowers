#!/usr/bin/env bash
# =============================================================================
# Python Security Validator - Python Pack
# Provides pack_validate_python_security() for the pack-loader pipeline.
#
# Rules:
#   SEC001 - hardcoded secret (api key, token, password, private key) in source
#   SEC002 - eval/exec, os.system or a shell=True subprocess fed a value
#   SEC003 - SQL built by f-string, %, + or .format and handed to a database call
#   SEC002 and SEC003 come from the pack's AST pass (python_ast_checks.py),
#   loaded once per file with the PY rules by _check_py_ast.
# Requires: add_violation(), line_has_ignore(), secret_hits()
#   The orchestrator provides the first two (post-write-check.sh,
#   craftsman-ci.sh); secret_hits and the credential shapes come from
#   hooks/lib/secret-patterns.sh, sourced by pack-loader.sh.
#
# NOTE: This file is source'd by pack-loader, NOT executed directly.
#   Do NOT add set -euo pipefail - it would affect the sourcing script.
#
# Python is where most model provider keys are used, and it had no SEC001 at
# all: `client = Anthropic(api_key="sk-ant-...")` was written clean (CR-257).
# =============================================================================

# Credentials resolved at runtime (environment, keyring, secrets managers)
_SECURITY_PY_RUNTIME='(os\.environ|getenv[[:space:]]*\(|environ\.get|environ\[|keyring\.|get_secret)'

_security_py_check_secrets() {
    local hit
    hit=$(grep -n '' "$1" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#' \
        | secret_hits "$_SECURITY_PY_RUNTIME" | head -1)
    [[ -z "$hit" ]] && return 0
    line_has_ignore "${hit#*:}" "SEC001" && return 0
    add_violation "SEC001" "Hardcoded secret - read it from the environment or a secrets manager, then rotate the leaked value (line ${hit%%:*})"
}

# The core declares SEC002 and SEC003 block and never ignorable, and this
# pack detected neither: f"SELECT ... {uid}" handed to execute() was
# written clean (rule audit, 2026-12-02).
_security_py_check_code() {
    type _check_py_ast >/dev/null 2>&1 || return 0
    _check_py_ast "SEC002" "$1"
    _check_py_ast "SEC003" "$1"
}

pack_validate_python_security() {
    _security_py_check_secrets "$1"
    _security_py_check_code "$1"
}
