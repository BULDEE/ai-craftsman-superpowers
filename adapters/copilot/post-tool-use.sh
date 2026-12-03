#!/usr/bin/env bash
# =============================================================================
# Copilot postToolUse adapter: validate what landed, hand the findings back.
#
# The core's post-write-check.sh runs on the translated payload. Its verdict
# reaches the model as the documented `additionalContext` (appended to the
# tool output, capped at 10 KB by the host); a blocking finding is also on
# stderr and the exit code is 2, which the reference logs as a warning and
# continues, since a landed write cannot be undone here either.
# =============================================================================
set -uo pipefail
ADAPTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$ADAPTER_DIR/../.." && pwd)"
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$PLUGIN_ROOT}"
# Copilot's data (metrics, registry cache, session files) lives in its own
# directory; unset, the core fell back to Claude Code's ~/.claude tree
# (independent verification, 2026-09-15). Ephemeral in the cloud agent.
export CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA:-${CRAFTSMAN_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/craftsman/copilot}}"
mkdir -p "$CLAUDE_PLUGIN_DATA" 2>/dev/null || true

# The payload in the core's shape, or exit 2 with the reason on both channels.
translate_payload() { # <input>
    local why
    why=$(mktemp "${TMPDIR:-/tmp}/craftsman-copilot-why.XXXXXX") || exit 0
    CORE=$(printf '%s' "$1" | python3 "$ADAPTER_DIR/translate.py" 2>"$why") || {
        # The write has landed and cannot be read: said loudly, not passed.
        local msg="craftsman: $(cat "$why" 2>/dev/null); the file that just landed was NOT validated. Run craftsman-validate on it."
        rm -f "$why"
        jq -n --arg c "$msg" '{additionalContext: $c}'
        printf '%s\n' "$msg" >&2
        exit 2
    }
    rm -f "$why"
}

# Run the core's post-write check on what landed and hand the findings back.
validate_landed() {
    local rc=0 stdout err out context
    stdout=$(mktemp "${TMPDIR:-/tmp}/craftsman-copilot-post.XXXXXX") || exit 0
    trap 'rm -f "$stdout"' EXIT
    err=$(printf '%s' "$CORE" | bash "$PLUGIN_ROOT/hooks/post-write-check.sh" 2>&1 >"$stdout") || rc=$?
    out=$(cat "$stdout" 2>/dev/null)
    context=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // .systemMessage // empty' 2>/dev/null)
    [[ "$rc" -eq 2 ]] && context="${err}"
    if [[ -n "$context" ]]; then
        jq -n --arg c "$context" '{additionalContext: $c}'
    fi
    [[ "$rc" -eq 2 ]] && { printf '%s\n' "$err" >&2; exit 2; }
    exit 0
}

main() {
    local input tool
    input=$(cat)
    translate_payload "$input"
    tool=$(printf '%s' "$CORE" | jq -r '.tool_name // empty')
    case "$tool" in Write|Edit|apply_patch) ;; *) exit 0 ;; esac
    validate_landed
}

main
