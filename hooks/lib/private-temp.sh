#!/usr/bin/env bash
# =============================================================================
# A private temporary file or directory, wherever this process may write one.
#
# TMPDIR is not always usable: an OS sandbox refused /tmp to a Codex session
# (2026-09-20), and a TMPDIR that does not exist made the pipeline fall back to
# /tmp/craftsman-report-<pid>.json, a name a co-tenant could plant a link at,
# and the report went through it (issue #227). TMPDIR first, then the plugin's
# own data directory, then /tmp, each through mktemp, never a name built from
# the process id. The caller says what it could not make when this fails.
#
# Usage:
#   source "hooks/lib/private-temp.sh"
#   path=$(private_temp_make craftsman-report) || refuse
#   dir=$(private_temp_make craftsman-rules -d) || refuse
# =============================================================================

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session-files.sh"

_private_temp_in() { # <directory> <name> [-d]
    [[ -n "$1" && -d "$1" && -w "$1" ]] || return 1
    mktemp ${3:+"$3"} "${1%/}/$2-XXXXXX" 2>/dev/null
}

# The plugin data directory is resolved only when TMPDIR failed: it costs a
# python3 start.
private_temp_make() { # <name> [-d]
    _private_temp_in "${TMPDIR:-}" "$@" \
        || _private_temp_in "$(session_cache_dir)" "$@" \
        || _private_temp_in /tmp "$@"
}
