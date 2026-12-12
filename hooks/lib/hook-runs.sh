#!/usr/bin/env bash
# =============================================================================
# One line per hook run: which mechanism ran, and whether it said anything.
#
# A mechanism nobody sees run is indistinguishable from one that is broken
# (CR-443). Each handler calls hook_runs_begin once, past its enable gates, and
# at exit one line `<event>\t<handler>\t<outcome>` is appended to the session's
# hook-runs file. session-metrics.sh folds that file into the hook_runs table
# at SessionEnd, and `craftsman-helper mechanisms` reports what stayed silent.
#
#   hook_runs_begin "<payload json>"  record this run; stdout is buffered and
#                                     replayed to the host byte for byte at exit
#   hook_runs_data_dir [session id]   the data directory from the environment,
#                                     with no process started
#
# The outcome: `blocked` on exit status 2, `spoke` when the handler printed
# anything on stdout (what the host reads), `silent` otherwise. Nothing on the
# hot path starts python3: a bound handler adds the `rm` of its buffer, and a
# `cat` when it spoke; an unbound one adds a single `jq` for the payload.
# =============================================================================

HOOK_RUNS_LIB_DIR="${BASH_SOURCE[0]%/*}"
declare -F exit_actions_add >/dev/null || source "${HOOK_RUNS_LIB_DIR}/exit-actions.sh"

# Read in this order, the first one set wins: the same list as session-files.sh.
HOOK_RUNS_ID_VARIABLES=(CRAFTSMAN_SESSION_ID GROK_SESSION_ID CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID)

# The id, cleaned exactly as _session_files_id cleans it, into _HOOK_RUNS_ID.
_hook_runs_identity() { # [raw id]
    local LC_ALL=C
    local identity="${1:-}" variable
    for variable in "${HOOK_RUNS_ID_VARIABLES[@]}"; do
        [[ -n "$identity" ]] && break
        identity="${!variable:-}"
    done
    identity="${identity//[^A-Za-z0-9_-]/}"
    _HOOK_RUNS_ID="${identity:0:64}"
}

# The host runtime_paths.py host() names when no binding answers.
_hook_runs_host() {
    case "${CRAFTSMAN_SESSION_HOST:-}" in
        codex|grok|claude-code) _HOOK_RUNS_HOST="$CRAFTSMAN_SESSION_HOST"; return 0 ;;
    esac
    _HOOK_RUNS_HOST=claude-code
    [[ -n "${CODEX_SESSION_ID:-}${CODEX_THREAD_ID:-}" ]] && _HOOK_RUNS_HOST=codex
    [[ -n "${GROK_SESSION_ID:-}${GROK_HOOK_EVENT:-}" ]] && _HOOK_RUNS_HOST=grok
    return 0
}

# runtime_paths.py data_dir() for a session with no binding file, into
# _HOOK_RUNS_DIR: CRAFTSMAN_PLUGIN_DATA first, then the host's own aliases.
# CLAUDE_PLUGIN_DATA is skipped on another host when it belongs to a parent
# Claude Code session, as data_dir() skips it.
_hook_runs_locate() { # <session id>
    local identity="$1" key aliases
    _hook_runs_host
    case "$_HOOK_RUNS_HOST" in
        grok)  aliases="GROK_PLUGIN_DATA PLUGIN_DATA CLAUDE_PLUGIN_DATA" ;;
        codex) aliases="PLUGIN_DATA CLAUDE_PLUGIN_DATA" ;;
        *)     aliases="CLAUDE_PLUGIN_DATA" ;;
    esac
    _HOOK_RUNS_DIR=""
    for key in CRAFTSMAN_PLUGIN_DATA $aliases; do
        if [[ "$key" == CLAUDE_PLUGIN_DATA && "$_HOOK_RUNS_HOST" != claude-code \
            && -n "${CLAUDE_CODE_SESSION_ID:-}" && "$CLAUDE_CODE_SESSION_ID" != "$identity" ]]; then
            continue
        fi
        [[ -n "${!key:-}" ]] && { _HOOK_RUNS_DIR="${!key}"; return 0; }
    done
    return 0
}

hook_runs_data_dir() { # [session id]
    _hook_runs_identity "${1:-}"
    _hook_runs_locate "$_HOOK_RUNS_ID"
    printf '%s' "$_HOOK_RUNS_DIR"
}

_hook_runs_event() { # <raw event>: into _HOOK_RUNS_EVENT
    local LC_ALL=C
    local event="${1//[^A-Za-z]/}"
    event="${event:0:40}"
    _HOOK_RUNS_EVENT="${event:-unknown}"
}

# What session_files_bind already resolved, or one jq call on the payload for
# a handler that does not bind.
_hook_runs_resolve() { # <payload json>
    local raw_id="" raw_event=""
    if [[ "${_CRAFTSMAN_SESSION_DATA_DIR+x}" == x ]]; then
        _HOOK_RUNS_ID="${CRAFTSMAN_SESSION_ID:-}"
        _HOOK_RUNS_DIR="$_CRAFTSMAN_SESSION_DATA_DIR"
        _hook_runs_event "${CRAFTSMAN_HOOK_EVENT:-}"
        return 0
    fi
    # Split on 0x1f, never on a tab: a tab is IFS whitespace, so an empty id
    # was dropped and the event shifted into its place.
    IFS=$'\037' read -r raw_id raw_event < <(printf '%s' "${1:-}" \
        | jq -r '[(.session_id, .hook_event_name) | . // "" | tostring | gsub("\u001f"; "")] | join("\u001f")' 2>/dev/null) || true
    _hook_runs_identity "$raw_id"
    _hook_runs_locate "$_HOOK_RUNS_ID"
    _hook_runs_event "$raw_event"
}

# A buffer of its own, created as mktemp creates one (O_EXCL, through
# noclobber) with no process started. Never named after the process id: a
# name known in advance is a link waiting to be planted (CR-415).
_hook_runs_open_buffer() { # <path prefix>: into _HOOK_RUNS_BUFFER, '' on failure
    local attempt clobbering=1
    [[ $- == *C* ]] && clobbering=""
    set -C
    for attempt in 1 2 3; do
        _HOOK_RUNS_BUFFER="${1}-${RANDOM}${RANDOM}${attempt}"
        { : > "$_HOOK_RUNS_BUFFER"; } 2>/dev/null && break
        _HOOK_RUNS_BUFFER=""
    done
    [[ -z "$clobbering" ]] || set +C
    return 0
}

hook_runs_begin() { # <payload json>
    [[ -z "${_HOOK_RUNS_BUFFER:-}" ]] || return 0
    _hook_runs_resolve "${1:-}"
    [[ -n "$_HOOK_RUNS_DIR" && -d "$_HOOK_RUNS_DIR" ]] || return 0
    _HOOK_RUNS_HANDLER="${0##*/}"
    _HOOK_RUNS_HANDLER="${_HOOK_RUNS_HANDLER%.sh}"
    _HOOK_RUNS_FILE="${_HOOK_RUNS_DIR}/hook-runs${_HOOK_RUNS_ID:+-$_HOOK_RUNS_ID}"
    _hook_runs_open_buffer "${_HOOK_RUNS_DIR}/hook-stdout${_HOOK_RUNS_ID:+-$_HOOK_RUNS_ID}"
    [[ -n "$_HOOK_RUNS_BUFFER" ]] || return 0
    exec 8>&1 1>"$_HOOK_RUNS_BUFFER"
    exit_actions_add _hook_runs_end
    return 0
}

# Registered at begin, so it runs after every action registered later (the
# metrics queue flush, the mirror cleanup): what they print is replayed too.
_hook_runs_end() {
    local status="${EXIT_ACTIONS_STATUS:-0}" outcome=silent
    [[ -n "${_HOOK_RUNS_BUFFER:-}" ]] || return 0
    exec 1>&8 8>&-
    if [[ -s "$_HOOK_RUNS_BUFFER" ]]; then
        outcome=spoke
        cat "$_HOOK_RUNS_BUFFER"
    fi
    rm -f "$_HOOK_RUNS_BUFFER"
    [[ "$status" == 2 ]] && outcome=blocked
    printf '%s\t%s\t%s\n' "$_HOOK_RUNS_EVENT" "$_HOOK_RUNS_HANDLER" "$outcome" >> "$_HOOK_RUNS_FILE" 2>/dev/null
    return 0
}
