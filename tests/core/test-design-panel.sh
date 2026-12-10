#!/usr/bin/env bash
# =============================================================================
# Adversarial Design Panel tests (ADR-0026).
# Gates only: these tests MUST never spawn a real Haiku subprocess. Every case
# below exits before `haiku_verify` is reachable (gate off, recursion guard,
# missing design file) or inspects the script text.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

PANEL="$ROOT_DIR/hooks/design-panel.sh"
DESIGN="$(mktemp -d "/tmp/craftsman-panel-design.XXXXXX")/design.md"
echo "# Design: User aggregate with email VO" > "$DESIGN"

echo "=== Adversarial design panel (gates) ==="

# Off by default since CR-432: the panel says it is skipped and how to turn it
# on, instead of skipping without a word. stdout and stderr are kept apart:
# the skill relays the stderr line to the user.
# A fake `claude` on PATH records any call: a gate that lets the panel through
# fails here without spending one.
EMPTY_GLOBAL=$(mktemp -d "/tmp/craftsman-panel-global.XXXXXX")
PANEL_BIN=$(mktemp -d "/tmp/craftsman-panel-bin.XXXXXX")
printf '#!/bin/sh\necho invoked >> "%s/calls"\necho NO_OBJECTIONS\n' "$PANEL_BIN" > "$PANEL_BIN/claude"; chmod +x "$PANEL_BIN/claude"
_panel_off() { # [env assignments]: runs the panel with agent hooks unset, then the assignments
    EXIT_CODE=0
    ERR=$( { env -u CLAUDE_PLUGIN_OPTION_AGENT_HOOKS -u CLAUDE_PLUGIN_OPTION_agent_hooks -u CRAFTSMAN_HEADLESS_VERIFY \
        PATH="$PANEL_BIN:$PATH" CRAFTSMAN_GLOBAL_CONFIG_DIR="$EMPTY_GLOBAL" "$@" bash "$PANEL" "$DESIGN" > "$EMPTY_GLOBAL/stdout"; } 2>&1 ) || EXIT_CODE=$?
}
_assert_skipped() { # <case>
    local lines
    lines=$(printf '%s\n' "$ERR" | awk 'NF' | wc -l | tr -d ' ')
    if [[ $EXIT_CODE -eq 0 && "$lines" == "1" && "$ERR" == "panel skipped:"*agent_hooks*".craft-config.yml"* \
          && "$ERR" != *"panel: 3 Haiku calls"* && ! -s "$EMPTY_GLOBAL/stdout" && ! -f "$PANEL_BIN/calls" ]]; then
        log_pass "$1: exit 0, one 'panel skipped:' line naming both switches, no Haiku call announced"
    else
        log_fail "$1" "exit=$EXIT_CODE lines=$lines stderr=$ERR"
    fi
}
_panel_off
_assert_skipped "nothing set (the default is off)"
_panel_off CLAUDE_PLUGIN_OPTION_agent_hooks=false
_assert_skipped "agent_hooks=false"

EXIT_CODE=0
OUT=$(CRAFTSMAN_HEADLESS_VERIFY=1 CLAUDE_PLUGIN_OPTION_agent_hooks=true bash "$PANEL" "$DESIGN" 2>&1) || EXIT_CODE=$?
if [[ $EXIT_CODE -eq 0 && -z "$OUT" ]]; then
    log_pass "recursion guard: silent exit 0"
else
    log_fail "recursion guard" "exit=$EXIT_CODE out=$OUT"
fi

EXIT_CODE=0
bash "$PANEL" /nonexistent-design.md >/dev/null 2>&1 || EXIT_CODE=$?
if [[ $EXIT_CODE -eq 0 ]]; then
    log_pass "missing design file: non-blocking exit 0"
else
    log_fail "missing file" "exit=$EXIT_CODE"
fi

EXIT_CODE=0
bash "$PANEL" >/dev/null 2>&1 || EXIT_CODE=$?
if [[ $EXIT_CODE -eq 0 ]]; then
    log_pass "no argument: non-blocking exit 0"
else
    log_fail "no argument" "exit=$EXIT_CODE"
fi

if grep -q "panel: 3 Haiku calls" "$PANEL"; then
    log_pass "cost announcement present in script"
else
    log_fail "cost display" "missing announcement"
fi

if grep -q "LENS" "$PANEL" && \
   grep -q "yagni" "$PANEL" && \
   grep -q "invariants" "$PANEL" && \
   grep -q "feasibility" "$PANEL"; then
    log_pass "three lenses declared (yagni, invariants, feasibility)"
else
    log_fail "lenses" "missing one of the three lenses"
fi

rm -rf "$(dirname "$DESIGN")" "$EMPTY_GLOBAL" "$PANEL_BIN"
test_summary
