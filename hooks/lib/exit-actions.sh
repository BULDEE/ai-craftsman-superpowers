#!/usr/bin/env bash
# =============================================================================
# One EXIT trap per shell, shared by every cleanup (CR-414)
#
# A shell holds a single EXIT trap and the last `trap ... EXIT` replaces the
# one before it. The rules store a library made was removed by nobody, since
# the hooks' own traps (the mirror, the metrics queue) were the only ones set:
# one `craftsman-rules-*` directory per hook call, 177381 entries on one
# machine (issue #224). A cleanup registers a function here instead, and no
# other file under hooks/ sets an EXIT trap (tests/core/test-tmpdir-leftovers.sh).
#
# Usage:
#   source "hooks/lib/exit-actions.sh"
#   exit_actions_add <function-name>
#
# Each entry is "<$BASH_SUBSHELL>:<function>". A subshell inherits its parent's
# entries but not its trap, so it runs only what it registered itself: the
# parent's store, mirror and queue stay with the parent. $BASHPID would say the
# same, but bash 3.2 does not have it.
# =============================================================================

# Keyed on the function, never on a variable: the environment can carry a
# variable into a hook, and a guard on one skipped this initialisation, so the
# first registration either died under set -u (status 127, a pre-write gate
# failing open) or never installed its trap.
if ! declare -F exit_actions_add >/dev/null; then
    _EXIT_ACTIONS=()
    _EXIT_ACTIONS_TRAP_LEVEL=""
fi

exit_actions_add() {
    local entry="${BASH_SUBSHELL}:$1" known
    for known in ${_EXIT_ACTIONS[@]+"${_EXIT_ACTIONS[@]}"}; do
        [[ "$known" == "$entry" ]] && return 0
    done
    _EXIT_ACTIONS+=("$entry")
    if [[ "$_EXIT_ACTIONS_TRAP_LEVEL" != "$BASH_SUBSHELL" ]]; then
        _EXIT_ACTIONS_TRAP_LEVEL="$BASH_SUBSHELL"
        trap "_exit_actions_run $BASH_SUBSHELL" EXIT
    fi
}

# Never `exit`, and always 0: bash leaves with the status it had when the trap
# started, and a non-zero return here fires the hook's ERR trap, whose `exit 0`
# turned post-write-check.sh's block into a pass. The verdict is the exit code.
# The shell's exit status is kept in EXIT_ACTIONS_STATUS for the actions to
# read (hook-runs.sh tells a block from a pass with it, CR-443). The level is
# the one the trap was set at: bash 3.2 reads BASH_SUBSHELL as 0 inside the
# trap of a `$( { ...; } )`, and the parent's actions ran there.
_exit_actions_run() { # <subshell level the trap was set at>
    EXIT_ACTIONS_STATUS=$?
    local level="${1:-$BASH_SUBSHELL}" index=${#_EXIT_ACTIONS[@]} entry
    while [[ "$index" -gt 0 ]]; do
        index=$((index - 1))
        entry="${_EXIT_ACTIONS[$index]}"
        [[ "${entry%%:*}" == "$level" ]] || continue
        "${entry#*:}" 2>/dev/null || true
    done
    return 0
}
