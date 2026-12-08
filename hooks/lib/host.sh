#!/usr/bin/env bash
# =============================================================================
# Which host is running this hook, from what the host actually sends.
#
# The payload first, the environment second, "unknown" last. Measured on the
# captures under tests/fixtures/hosts: Codex sends `tool_name: apply_patch`
# for every write, `turn_id` and `model` on every event and no `prompt_id`;
# Claude Code sends `prompt_id` and exports CLAUDECODE=1 to the hook process.
# A Codex hook launched from inside a Claude Code Bash tool inherits none of
# the CLAUDE_* variables (its shell policy scrubs them), so the environment
# alone would still be right, but the payload is what the host signed.
#
#   host_detect "$INPUT"          -> claude-code | codex | grok | copilot | kimi | unknown
#   host_supports_ask "$HOST"     -> 0 when PreToolUse `ask` is honoured
#
# `ask` is a Claude Code decision, and a Grok one (its hooks guide: allow,
# deny, ask, defer, read from `hookSpecificOutput.permissionDecision` first).
# Codex documents it as parsed and not implemented (the tool proceeds after an
# error), Copilot's cloud surface denies it, and Kimi's hook output schema
# honours `deny` only (kernel structuredOutput, daimon-bundle 1.0.15), so a
# gate that emits it there has decided nothing: the caller downgrades to deny.
# =============================================================================

# The payload's own marks, in the order a stronger mark beats a weaker one.
#
# Measured on every captured event of each host (tests/fixtures/hosts):
# `model` is Codex's mark and `prompt_id` is Claude Code's. Codex sends
# `model` and never `prompt_id`; Claude Code sends `prompt_id` on its tool
# events and `model` on none of them. Both halves are needed, because
# neither alone holds: a Codex session run through its app server sends a
# REAL transcript path (fixture codex/0.154.0-app-server) where a project
# hook of the same version sent null, so the string-transcript clause called
# it claude-code and it wrote Claude Code's bridge (measured 2026-09-20);
# and a host may grow a `model` field between two releases, which a
# `model`-first rule would read as a change of host.
#
# `model` alone was wrong on one event. Claude Code's interactive SessionStart
# carries `model` and no `prompt_id` (captured on 2.1.304, fixture
# claude-code/2.1.304/session-start.interactive.json; the hooks reference:
# "Only SessionStart hooks can receive a model field"), so every new
# interactive session was filed as Codex: its binding went under ~/.codex
# and the cockpit mod could not find the helper (CR-291). Codex's
# SessionStart carries `permission_mode` (both 0.154.0 captures), Claude
# Code's does not; and `scratchpad_dir` is Claude Code's own field.
#
# An adapter that translated the payload names the host itself
# (adapters/copilot/translate.py). Grok 1.0.30 (captured) sends every key in
# both cases plus `workspaceRoot` and a lowercase `hookEventName`; it also
# carries a `timestamp`, so it was read as Copilot until it was captured
# (audit of 2026-09-15). A raw Copilot envelope carries a `timestamp` with
# neither of those, which neither Claude Code nor Codex sends.
#
# Kimi snake_cases its whole envelope (kernel toHookInputData, daimon-bundle
# 1.0.15): `session_id`, `hook_event_name`, and two fields no other host
# sends: `session_title` on every session-scoped event and `tool_call_id`
# on tool events (Claude Code's is `tool_use_id`). Its SessionStart also
# carries `model`, Codex's mark, so the kimi branch must come before the
# payload falls through to the codex rule below.
_host_from_payload() {
    printf '%s' "$1" | jq -r '
        if (.craftsman_host // "") != "" then .craftsman_host
        elif has("session_title") or has("tool_call_id") then "kimi"
        elif has("workspaceRoot") and has("hookEventName") then "grok"
        elif has("timestamp") and (has("toolName") or has("tool_name") or has("sessionId")) then "copilot"
        elif has("scratchpad_dir") then "claude-code"
        elif .tool_name == "apply_patch" or (has("model") and (has("prompt_id") | not)
            and (.hook_event_name != "SessionStart" or has("permission_mode"))) then "codex"
        elif has("prompt_id") or (.transcript_path | type) == "string" then "claude-code"
        elif has("transcript_path") and .transcript_path == null then "codex"
        else "" end' 2>/dev/null
}

_host_named_by() { # <host> <variable>...: prints the host when any variable is set
    local host="$1" name
    shift
    for name in "$@"; do
        [[ -n "${!name:-}" ]] && { echo "$host"; return 0; }
    done
    return 1
}

# What the process was told, when the payload said nothing. Grok exports
# GROK_SESSION_ID and GROK_HOOK_EVENT to every hook (its hooks guide) and, as
# a Claude-compatible host, may inherit CLAUDECODE from a parent shell: its
# own name is read first.
# A skill has no payload: it runs in the host's shell tool and reads what
# that shell was given. Codex names its own session there (CODEX_SESSION_ID
# and CODEX_THREAD_ID, both equal to the payload's session_id, captured
# 2026-09-15) and it is read BEFORE Claude Code's variables, because a Codex
# session started from a Claude Code Bash tool inherits that parent's
# CLAUDECODE and CLAUDE_CODE_SESSION_ID while carrying its own CODEX ones.
# Without this, `craftsman-healthcheck` in a Codex session reported "unknown
# host" about Codex (measured 2026-09-20).
_host_from_environment() {
    # Kimi's daemon spawns plugin hooks with KIMI_PLUGIN_ROOT and
    # KIMI_CODE_HOME in their environment (kernel externalHooksRunnerService,
    # daimon-bundle 1.0.15). Read first, like Grok's own variables: a Kimi
    # session started from a Claude Code shell would inherit CLAUDECODE while
    # carrying its own KIMI_* marks.
    _host_named_by kimi KIMI_PLUGIN_ROOT KIMI_CODE_HOME && return 0
    _host_named_by grok GROK_SESSION_ID GROK_HOOK_EVENT && return 0
    _host_named_by codex CODEX_SESSION_ID CODEX_THREAD_ID && return 0
    [[ "${CLAUDECODE:-}" == "1" || -n "${CLAUDE_CODE_SESSION_ID:-}" ]] && { echo claude-code; return 0; }
    [[ "${PLUGIN_ROOT:-}/hooks" != "/hooks" && -z "${CLAUDE_PROJECT_DIR:-}" ]] && { echo codex; return 0; }
    echo unknown
}

host_detect() {
    local input="${1:-}" mark=""
    [[ -n "$input" ]] && mark=$(_host_from_payload "$input")
    [[ -n "$mark" ]] && { echo "$mark"; return 0; }
    _host_from_environment
}

host_supports_ask() {
    [[ "${1:-}" == "claude-code" || "${1:-}" == "grok" ]]
}
