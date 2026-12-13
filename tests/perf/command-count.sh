# shellcheck shell=bash
# =============================================================================
# What a hook starts, counted by name (CR-472).
#
# Sourced by tests/perf/test-hook-latency.sh. The latency rows know a ratio per
# hook and nothing of what makes it: one write cost 1.09s of hooks, and the
# python3 starts behind it were counted once by hand, with logging stand-ins on
# PATH. This file is that count, kept.
#
# Every executable on PATH gets a stand-in of the same name
# (command_count_farm.py): it appends its name to the log, then execs the real
# command. A command called by its absolute path (a shebang's /usr/bin/env) is
# not on PATH and is not counted.
#
# The caller sets COUNT_DIR, an empty work directory, then:
#   command_count_init                    build the stand-ins
#   command_count <project> <payload> <script>
#                                         run the script once in the project,
#                                         the payload on stdin: one name per
#                                         command it started, in order
#   command_count_summary <names>         `N python3 starts, M external
#                                         commands: name xK, ...`
# =============================================================================

COUNT_LIB_DIR="${BASH_SOURCE[0]%/*}"
COUNT_DIR="${COUNT_DIR:-}"
COUNT_BASH="$(command -v bash)"

command_count_init() {
    python3 "$COUNT_LIB_DIR/command_count_farm.py" "$COUNT_DIR/bin" "$COUNT_DIR/log" "$PATH"
}

# The second of two runs, in a plugin data directory of its own. The first
# compiles the caches the stand-ins' PATH invalidates. A shared directory let
# an earlier row's pending findings add a session_state.py start to a clean
# write, which is not the smallest input.
command_count() { # <project> <payload> <script>
    local data
    data="$(mktemp -d "$COUNT_DIR/data.XXXXXX")"
    _command_count_once "$@" "$data"
    : > "$COUNT_DIR/log"
    _command_count_once "$@" "$data"
    cat "$COUNT_DIR/log"
}

_command_count_once() { # <project> <payload> <script> <data dir>
    ( cd "$1" && printf '%s' "$2" | CLAUDE_PLUGIN_DATA="$4" PATH="$COUNT_DIR/bin:$PATH" "$COUNT_BASH" "$3" >/dev/null 2>&1 )
}

command_count_summary() { # <names, one per line>
    local starts total names
    starts="$(grep -cx python3 <<< "$1")"
    total="$(grep -c . <<< "$1")"
    names="$(grep . <<< "$1" | sort | uniq -c | sort -k1,1nr -k2,2 | awk '{printf "%s%s x%s", (NR > 1 ? ", " : ""), $2, $1}')"
    printf '%s python3 starts, %s external commands: %s' "$starts" "$total" "$names"
}
