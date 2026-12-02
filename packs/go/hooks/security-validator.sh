#!/usr/bin/env bash
# =============================================================================
# Security Validator - Go Pack
# Provides pack_validate_go_security() for the pack-loader pipeline.
#
# Rules:
#   SEC001 - hardcoded secret (api key, token, password, private key) in source
# Requires: add_violation(), line_has_ignore(), secret_hits()
#   The orchestrator provides the first two (post-write-check.sh,
#   craftsman-ci.sh); secret_hits and the credential shapes come from
#   hooks/lib/secret-patterns.sh, sourced by pack-loader.sh.
#
# NOTE: This file is source'd by pack-loader, NOT executed directly.
#   Do NOT add set -euo pipefail - it would affect the sourcing script.
#
# rules/core.yml says security holds in every language, and this pack had no
# SEC001: a Stripe-shaped key was refused in a .ts file and written clean in
# a .go file (rule audit, 2026-12-02, #149).
# =============================================================================

# Credentials resolved at runtime: os.Getenv, os.LookupEnv, viper, a secrets manager client
_SECURITY_GO_RUNTIME='(os\.(Getenv|LookupEnv)|viper\.|GetSecretValue|secretmanager)'

_security_go_check_secrets() {
    local hit
    hit=$(grep -n '' "$1" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*//' \
        | secret_hits "$_SECURITY_GO_RUNTIME" | head -1)
    [[ -z "$hit" ]] && return 0
    line_has_ignore "${hit#*:}" "SEC001" && return 0
    add_violation "SEC001" "Hardcoded secret - read it from the environment or a secrets manager, then rotate the leaked value (line ${hit%%:*})"
}

pack_validate_go_security() {
    _security_go_check_secrets "$1"
}
