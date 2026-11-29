#!/usr/bin/env bash
# =============================================================================
# Every wired hook honours CRAFTSMAN_DISABLED_HOOKS (CR-339)
# hook-profile.sh documents the switch with "bias-detector" as its example,
# and bias-detector never read it: a user who listed it kept paying for it.
# The list is read from hooks/hooks.json, so a hook added later is covered.
# The gate core and the session bookkeeping are exempt on purpose, as
# docs/reference/hooks.md (Hook Profiles) states: a session switch must not
# disarm the write gate, nor lose the state compaction carries over.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-switch.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_DATA="$WORK/data"
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export HOME="$WORK/home"
mkdir -p "$HOME/.claude" "$WORK/repo"

GATE_CORE=" pre-write-check post-write-check session-start session-metrics pre-compact-save post-compact-verify "

HOOKS=$(jq -r '.. | .command? // empty' "$ROOT_DIR/hooks/hooks.json" \
    | grep -oE 'hooks/[a-z0-9-]+\.sh' | sed -E 's|hooks/||; s|\.sh$||' | sort -u)

echo ""
echo "=== Every wired hook honours CRAFTSMAN_DISABLED_HOOKS ==="

for id in $HOOKS; do
    [[ "$GATE_CORE" == *" $id "* ]] && continue
    err=$( cd "$WORK/repo" && printf '{"session_id":"switch","cwd":"%s","prompt":"refactor everything now"}' "$WORK/repo" \
        | CRAFTSMAN_DISABLED_HOOKS="$id" CRAFTSMAN_HOOK_DRY_RUN=true bash "$ROOT_DIR/hooks/$id.sh" 2>&1 >/dev/null )
    if [[ "$err" == *"HOOK_PROFILE: $id skipped"* ]]; then
        log_pass "$id honours the switch"
    elif grep -qE "hook_profile_should_run \"$id\"" "$ROOT_DIR/hooks/$id.sh"; then
        # Hooks that read session state check the switch after their cheap
        # nothing-to-do exits. An empty payload never reaches the check.
        log_pass "$id checks the switch once it has work"
    else
        log_fail "$id ignores CRAFTSMAN_DISABLED_HOOKS" "no 'HOOK_PROFILE: $id skipped' on stderr"
    fi
done

test_summary
