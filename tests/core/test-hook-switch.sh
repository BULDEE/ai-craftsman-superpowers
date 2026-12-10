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

GATE_CORE=" pre-write-check post-write-check shell-write-mark session-start session-metrics pre-compact-save "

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

echo ""
echo "=== An unknown profile never disarms a secondary hook (CR-356) ==="

profile_runs() {
    ( unset CRAFTSMAN_DISABLED_HOOKS CRAFTSMAN_HOOK_DRY_RUN
      if [[ "$1" == "-" ]]; then unset CRAFTSMAN_HOOK_PROFILE; else export CRAFTSMAN_HOOK_PROFILE="$1"; fi
      source "$ROOT_DIR/hooks/lib/hook-profile.sh"
      hook_profile_should_run "probe-hook" "standard" ) 2>"$WORK/profile.err"
}

for value in typo full strict STANDARD; do
    if profile_runs "$value" && grep -q "unknown profile '${value}', running as standard" "$WORK/profile.err"; then
        log_pass "profile '${value}' runs the secondary hooks and says so on stderr"
    else
        log_fail "profile '${value}'" "skipped, or no warning: $(cat "$WORK/profile.err")"
    fi
done
if profile_runs standard && [[ ! -s "$WORK/profile.err" ]] && profile_runs - && [[ ! -s "$WORK/profile.err" ]]; then
    log_pass "standard and an unset profile run without a warning"
else
    log_fail "standard or unset profile" "$(cat "$WORK/profile.err")"
fi
if ! profile_runs minimal; then
    log_pass "minimal still skips a secondary hook"
else
    log_fail "minimal" "a secondary hook ran"
fi
if ! grep -rn '"standard,strict"' "$ROOT_DIR/hooks" >/dev/null; then
    log_pass "no hook declares the retired strict tier"
else
    log_fail "retired tier" "$(grep -rln '"standard,strict"' "$ROOT_DIR/hooks" | tr '\n' ' ')"
fi
if grep -q 'CRAFTSMAN_HOOK_PROFILE.*`standard`, `minimal`' "$ROOT_DIR/SECURITY.md"; then
    log_pass "SECURITY.md names the two real profile values"
else
    log_fail "SECURITY.md profile row" "still names a value the code does not know"
fi

test_summary
