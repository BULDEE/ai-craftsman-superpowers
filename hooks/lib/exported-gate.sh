#!/usr/bin/env bash
# =============================================================================
# Step aside for the exported gate (CR-310).
#
# Sourced first by every hook script. It does anything only when a host runs
# the hook from a plugin path (GROK_PLUGIN_ROOT and GROK_HOOK_EVENT set by Grok
# for a plugin hook, CRAFTSMAN_EXPORTED_GATE unset because the export marks its
# own handlers), so Claude Code pays one test. Grok 1.0.62 discovers the
# plugin Claude Code installed and runs its hooks, and runs the exported gate
# too: every hook ran twice, measured 2026-11-17. When a LIVE exported gate is
# there, the hook drains its input and exits 0, so the exported gate, which
# keeps the git guards and failClosed, is the one that judges.
#
# Live means the export's marker names a checkout that still holds the hooks:
# a gate file whose checkout is gone runs nothing, and stepping aside for it
# would leave the host with no gate at all. And never this hook's own
# checkout: the export sets GROK_PLUGIN_ROOT itself, so an export written
# before CRAFTSMAN_EXPORTED_GATE existed would step aside for itself, the
# session start that rewrites it included, and Grok would run no gate.
#
# Only the user's own export counts: the global file under $HOME, which the
# installer writes and Grok runs without trust. A gate file in the workspace
# is written by the repository under review, and Grok skips a project hooks
# file until the folder is trusted, so a cloned repository shipping one with
# a root it also ships would switch the write gate off (CR-368).
# =============================================================================

[[ "${GROK_PLUGIN_ROOT:-}/hooks" != "/hooks" && -n "${GROK_HOOK_EVENT:-}" && -z "${CRAFTSMAN_EXPORTED_GATE:-}" ]] || return 0

_exported_gate_own_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
_exported_gate_live() { # <gate file>
    [[ -f "$1" ]] || return 1
    local root
    root=$(jq -r '.craftsman.root // empty' "$1" 2>/dev/null)
    [[ -n "$root" && -f "${root}/hooks/pre-write-check.sh" ]] || return 1
    [[ "$(cd "$root" && pwd -P)" != "$_exported_gate_own_root" ]]
}

_exported_gate_rel=$(jq -r '.hosts.grok.gate_file // empty' \
    "$(dirname "${BASH_SOURCE[0]}")/../host-capabilities.json" 2>/dev/null)
if [[ -n "$_exported_gate_rel" ]]; then
    if _exported_gate_live "${HOME}/${_exported_gate_rel}"; then
        cat >/dev/null 2>&1
        exit 0
    fi
fi
unset _exported_gate_rel _exported_gate_own_root
