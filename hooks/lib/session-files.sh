#!/usr/bin/env bash
# =============================================================================
# The files a session owns, named after the session.
#
# One flat session-state.json for the whole machine meant one session's
# SessionEnd deleted another's pending findings, a project's cross-file
# patterns surfaced in a second project ("PHP001 found in 3 files" with one
# file local), and `verified` set by any project satisfied pre-push-verify in
# every other (learning-loop review, CR-3).
#
# The id is the `session_id` of the hook payload, bound once per hook with
# session_files_bind. The environment is the fallback, not the source: a hook
# process inherits its parent's environment whole, and a Codex session
# started from a Claude Code Bash tool carries that Claude session's
# CLAUDE_CODE_SESSION_ID (tests/fixtures/hosts/codex/.../hook-env), so naming
# the files after the variable filed Codex's writes under the Claude session
# (audit CR-117, C3). Skills running in the Bash tool have no payload and keep
# the variable, which Claude Code sets there to the same value. With no id at
# all (the suites, an older host) the historical shared path is used.
#
#   session_files_bind <payload json>  bind this hook to the payload's
#                                      session_id (exported as
#                                      CRAFTSMAN_SESSION_ID for the helpers)
#   session_file <name> [session_id]   the per-session file for <name>
#                                      (session-state.json, session-start-ts,
#                                      session-writes, session-violations)
#   session_files_sweep [max_age_days] drop files of sessions that ended
#                                      without a SessionEnd (a crash, a kill),
#                                      at most once a day
# =============================================================================

[[ "${_CRAFTSMAN_SESSION_FILES_LOADED:-}" == 1 ]] && return 0
_CRAFTSMAN_SESSION_FILES_LOADED=1

SESSION_FILES_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
source "${SESSION_FILES_LIB_DIR}/host.sh"

_session_files_dir() {
    if [[ "${_CRAFTSMAN_SESSION_DATA_DIR+x}" == x ]]; then
        printf '%s' "$_CRAFTSMAN_SESSION_DATA_DIR"
        return 0
    fi
    python3 "${SESSION_FILES_LIB_DIR}/runtime_paths.py" data 2>/dev/null || true
}

# The id, cleaned to what a filename may carry: a hook input is untrusted data
# and this string becomes part of a path.
# The environment fallback names the INNERMOST host's session: CODEX_SESSION_ID
# (set in a Codex Bash tool, measured equal to the hook payload's session_id on
# 0.154.0) before CLAUDE_CODE_SESSION_ID, which a Codex session started from a
# Claude Code Bash tool inherits from its parent (challenge review, F5).
# The variables are read in that order, the first one set wins.
SESSION_FILES_ID_VARIABLES=(CRAFTSMAN_SESSION_ID GROK_SESSION_ID CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID)
_session_files_id() {
    local LC_ALL=C
    local session_id="${1:-}" variable
    for variable in "${SESSION_FILES_ID_VARIABLES[@]}"; do
        [[ -n "$session_id" ]] && break
        session_id="${!variable:-}"
    done
    session_id="${session_id//[^A-Za-z0-9_-]/}"
    printf '%s' "${session_id:0:64}"
}

# The plugin root these hooks run from: what the binding records as `root`,
# and what the cockpit mod reads first to find bin/craftsman-helper.
_session_files_root() {
    local lib="${SESSION_FILES_LIB_DIR%/}"
    lib="${lib%/*}"
    printf '%s' "${lib%/*}"
}

# The five fields `runtime_paths.py context` answers for a hook payload: the
# session id, its data directory, its cache directory, the plugin root the
# binding names ('' when no binding answers for this session), and the
# payload's hook_event_name (hook-runs.sh records it), NUL-separated.
_session_files_context_of() {
    printf '%s' "${1:-}" | python3 "${SESSION_FILES_LIB_DIR}/runtime_paths.py" context 2>/dev/null
}
_session_files_read_context() {
    {
        IFS= read -r -d '' CRAFTSMAN_SESSION_ID || true
        IFS= read -r -d '' _CRAFTSMAN_SESSION_DATA_DIR || true
        IFS= read -r -d '' _CRAFTSMAN_CACHE_DIR || true
        IFS= read -r -d '' _CRAFTSMAN_BOUND_ROOT || true
        IFS= read -r -d '' CRAFTSMAN_HOOK_EVENT || true
    } < <(_session_files_context_of "${1:-}")
}

# A plugin update inside a session: SessionStart bound the root that ran then,
# and these hooks now run from another one. The cockpit mod trusts the binding
# before anything else, and a stale root is a helper that does not speak its
# protocol (`instincts review` on 4.12.3, measured 2026-10-20). Only drift
# re-registers: with no binding, SessionStart owns the first one.
_session_files_follow_root() {
    local current
    [[ -n "${_CRAFTSMAN_BOUND_ROOT:-}" ]] || return 0
    current=$(_session_files_root)
    [[ "$_CRAFTSMAN_BOUND_ROOT" != "$current" ]] || return 0
    session_files_register
}

session_files_bind() {
    CRAFTSMAN_SESSION_HOST=$(host_detect "${1:-}")
    export CRAFTSMAN_SESSION_HOST
    _session_files_read_context "${1:-}"
    export CRAFTSMAN_SESSION_ID
    _session_files_follow_root
    return 0
}

session_files_register() {
    local directory session_id root host="${CRAFTSMAN_SESSION_HOST:-unknown}"
    directory=$(_session_files_dir)
    [[ -n "$directory" ]] || return 0
    session_id=$(_session_files_id)
    root=$(_session_files_root)
    python3 "${SESSION_FILES_LIB_DIR}/runtime_paths.py" bind "$host" "$session_id" "$root" "$directory" 2>/dev/null || true
}

session_cache_dir() {
    if [[ -n "${_CRAFTSMAN_CACHE_DIR:-}" ]]; then
        printf '%s' "$_CRAFTSMAN_CACHE_DIR"
        return 0
    fi
    python3 "${SESSION_FILES_LIB_DIR}/runtime_paths.py" cache 2>/dev/null || true
}

session_file() {
    local name="$1" id directory
    directory=$(_session_files_dir)
    [[ -n "$directory" ]] || return 0
    id=$(_session_files_id "${2:-}")
    if [[ -z "$id" ]]; then
        printf '%s/%s' "$directory" "$name"
        return 0
    fi
    case "$name" in
        session-state.json) printf '%s/session-state-%s.json' "$directory" "$id" ;;
        *)                  printf '%s/%s-%s' "$directory" "$name" "$id" ;;
    esac
}

# Once a day: what the sweep takes is a week old, and it cost every
# SessionStart a find and a Python start (CR-290 profile, 32 ms).
_session_files_sweep_due() {
    local dir="$1" stamp="$1/.sweep-stamp" recent
    [[ -d "$dir" ]] || return 1
    recent=$(find "$stamp" -mtime -1 2>/dev/null)
    [[ -z "$recent" ]] || return 1
    touch "$stamp" 2>/dev/null || true
}

# What session_file names, by pattern: one find per pattern, once a day.
SESSION_FILES_SWEPT=('session-state-*.json' 'session-start-ts-*' 'session-writes-*' 'session-violations-*' 'hook-runs-*' 'hook-stdout-*')
session_files_sweep() {
    local days="${1:-7}" dir pattern
    dir=$(_session_files_dir)
    _session_files_sweep_due "$dir" || return 0
    for pattern in "${SESSION_FILES_SWEPT[@]}"; do
        find "$dir" -maxdepth 1 -type f -name "$pattern" -mtime +"$days" -delete 2>/dev/null || true
    done
    python3 "${SESSION_FILES_LIB_DIR}/runtime_paths.py" sweep "$days" 2>/dev/null || true
}

# The key a file's pending verdicts sit under, the same before and after the
# write. The pre-write gate records a refused finding on a file that may not
# exist yet, in a directory that may not exist either: the nearest directory
# that does is resolved and the rest appended, so the key it writes is the one
# post-write reads once the file lands (/tmp and /private/tmp are one key).
session_pending_key() {
    local file="$1" dir rest resolved
    [[ "$file" == /* ]] || file="$PWD/$file"
    dir=$(dirname "$file")
    rest=$(basename "$file")
    while [[ ! -d "$dir" ]]; do
        rest="$(basename "$dir")/$rest"
        dir=$(dirname "$dir")
    done
    resolved=$(cd "$dir" 2>/dev/null && pwd -P) || resolved="$dir"
    printf '%s/%s' "${resolved%/}" "$rest"
}
