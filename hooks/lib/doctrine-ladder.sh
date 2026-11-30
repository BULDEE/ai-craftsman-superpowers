#!/usr/bin/env bash
# =============================================================================
# doctrine-ladder.sh: how to write here, one decision ladder (CR-353)
# session-start.sh puts it in the session context and subagent-start.sh in a
# writing subagent's. One source on purpose: a text copied into each hook
# would drift, and the two readers would be told two different things.
# The wording was approved word for word: change it here or not at all.
# =============================================================================
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)

doctrine_ladder() {
    printf '%s' "How to write here: read the code your change touches and its callers first. Then take the first option that fully solves the task:
1. Does it need to exist? Skip what nobody asked for, and say so in one line.
2. Already in this codebase? Reuse it the way the surrounding code does.
3. The framework or standard library does it? Use it, behind the project's own abstraction when it has one.
4. An installed dependency does it? Use it. Never add one for a few lines.
5. Otherwise, the smallest change that passes the gate.
Smaller never means weaker: domain values keep their Value Objects and branded types, layers keep their direction, new logic keeps its test."
}
