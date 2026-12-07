#!/usr/bin/env bash
# =============================================================================
# The local suite fails on what the CI fails on (CR-364, CR-416). Pull request #146
# passed 306 of 306 here and failed in CI on two gates the suite never ran:
# an entry point without its exec bit, and changed files the structural
# ratchet had never marked. Both gates live in scripts/ci-gates.sh, which the
# workflow runs too; this runs them on the repository, then on seeded
# repositories where each must fail.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

GATES="$ROOT_DIR/scripts/ci-gates.sh"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-ci-gates.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

_seed_repo() { # <dir>: one committed entry point, mode 644, and an empty ratchet baseline
    mkdir -p "$1/ci"
    printf '#!/usr/bin/env bash\necho ok\n' > "$1/ci/run.sh"
    echo '[]' > "$1/.craftsman-baseline.json"
    ( cd "$1" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
}

# What the release run judges against, asked of the script the workflow asks:
# the last v<x.y.z> tag reachable from HEAD, or the one before HEAD's own tag.
_base() { # <dir>: the base the ratchet judges <dir> against
    ( cd "$1" && bash "$GATES" previous-release )
}

echo ""
echo "=== This repository passes both CI gates ==="

if OUT=$(cd "$ROOT_DIR" && bash "$GATES" exec-bits); then
    log_pass "every entry point carries the exec bit git records"
else
    log_fail "exec bits" "$(grep '✗' <<< "$OUT" | head -5 | tr '\n' ' ')"
fi

BASE=$(_base "$ROOT_DIR")
if [[ -z "$BASE" ]]; then
    echo "  (ratchet not judged: no v<x.y.z> tag reachable from HEAD, the release run judges it)"
elif OUT=$(cd "$ROOT_DIR" && bash "$GATES" ratchet "$BASE"); then
    log_pass "every file changed since $BASE matches its committed mark"
else
    log_fail "ratchet" "$(grep -A2 '✗' <<< "$OUT" | head -9 | tr '\n' ' ')"
fi

echo ""
echo "=== Each gate fails where the CI fails ==="

_seed_repo "$WORK/mode"
chmod +x "$WORK/mode/ci/run.sh"
if ! ( cd "$WORK/mode" && bash "$GATES" exec-bits >/dev/null ); then
    log_pass "a chmod never staged fails: the CI checks out the mode git recorded"
else
    log_fail "exec bit from disk" "an entry point recorded 644 passed because the disk said 755"
fi

_seed_repo "$WORK/new"
mkdir -p "$WORK/new/scripts"
printf '#!/usr/bin/env bash\nif true; then echo new; fi\n' > "$WORK/new/scripts/new.sh"
if ! ( cd "$WORK/new" && bash "$GATES" ratchet HEAD >/dev/null ); then
    log_pass "a new file the ratchet never marked fails, untracked or not"
else
    log_fail "ratchet unmarked" "a file with no mark passed"
fi
if [[ "$(cat "$WORK/new/.craftsman-baseline.json")" == "[]" ]] \
    && ! ( cd "$WORK/new" && bash "$GATES" ratchet HEAD >/dev/null ); then
    log_pass "the gate writes no row: a second run refuses the same file again"
else
    log_fail "ratchet writes" "the committed baseline gained a row, or the second run passed"
fi

echo ""
echo "=== The ratchet gate judges the repository's own mark (CR-410) ==="

# The gate used to judge a copy of the baseline in TMPDIR, so the anchor sat
# beside the copy: a repository anywhere else had every changed file outside
# it, and a marked file that grew passed in silence. Each case below runs with
# TMPDIR beside the repository, never above it.

_commit() { # <dir> <message>: commits everything the seeded repository holds
    ( cd "$1" && git add -A && git -c user.name=t -c user.email=t@t commit -qm "$2" ) >/dev/null 2>&1
}

_seed_marked() { # <dir>: a seeded repository whose committed baseline marks scripts/grown.sh
    _seed_repo "$1" && mkdir -p "$1/scripts"
    printf '#!/usr/bin/env bash\nsmall() {\n    if [[ -n "$1" ]]; then echo "$1"; fi\n}\n' > "$1/scripts/grown.sh"
    ( cd "$1" && python3 "$ROOT_DIR/hooks/lib/ratchet.py" init scripts >/dev/null )
    _commit "$1" marked
}

_gate_away() { # <dir>: the ratchet gate, run from <dir> with TMPDIR beside it
    mkdir -p "$WORK/tmp"
    ( cd "$1" && TMPDIR="$WORK/tmp" bash "$GATES" ratchet HEAD )
}

_seed_marked "$WORK/grown"
printf 'big() {\n    if [[ -n "$1" ]] && [[ -n "$2" ]]; then\n        echo a\n    elif [[ -z "$3" ]] || [[ -z "$4" ]]; then\n        echo b\n    fi\n    echo c\n}\n' >> "$WORK/grown/scripts/grown.sh"
GATE_CODE=0
OUT=$(_gate_away "$WORK/grown") || GATE_CODE=$?
if [[ $GATE_CODE -eq 1 ]] && grep -A3 '✗ scripts/grown.sh' <<< "$OUT" | grep -q RATCHET001; then
    log_pass "a marked file that grew fails, wherever TMPDIR points"
else
    log_fail "ratchet grown" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
fi

_seed_marked "$WORK/slack"
printf '#!/usr/bin/env bash\nsmall() { echo "$1"; }\n' > "$WORK/slack/scripts/grown.sh"
GATE_CODE=0
OUT=$(_gate_away "$WORK/slack") || GATE_CODE=$?
if [[ $GATE_CODE -eq 1 ]] && grep -A3 '✗ scripts/grown.sh' <<< "$OUT" | grep -q 'slack '; then
    log_pass "a mark looser than its file fails: --tight reaches the repository's own mark"
else
    log_fail "ratchet slack" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
fi

_seed_repo "$WORK/nomark"
( cd "$WORK/nomark" && git rm -q .craftsman-baseline.json ) >/dev/null 2>&1
_commit "$WORK/nomark" "no mark"
mkdir -p "$WORK/nomark/scripts"
printf '#!/usr/bin/env bash\necho new\n' > "$WORK/nomark/scripts/new.sh"
GATE_CODE=0
OUT=$(_gate_away "$WORK/nomark") || GATE_CODE=$?
if [[ $GATE_CODE -eq 1 ]] && grep -q '\.craftsman-baseline\.json' <<< "$OUT" && ! grep -q '✗' <<< "$OUT"; then
    log_pass "a repository with no baseline is refused before any file is judged"
else
    log_fail "ratchet no baseline" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
fi

echo ""
echo "=== The local suite judges the base the release run judges (CR-411) ==="

# The suite judged from where the branch left main, the release run from the
# last tag: on main after a merge that base was HEAD itself, so every file
# changed since the tag passed here and failed the release.

_tagged() { # <dir> <tag>: a seeded repository whose HEAD carries <tag>
    _seed_repo "$1" && git -C "$1" tag "$2"
}

_release_of() { # <dir>: what previous-release prints in <dir>
    ( cd "$1" && bash "$GATES" previous-release )
}

_tagged "$WORK/after" v1.0.0
echo after >> "$WORK/after/ci/run.sh" && _commit "$WORK/after" after
if [[ "$(_release_of "$WORK/after")" == v1.0.0 ]]; then
    log_pass "between releases, the base is the last tag reachable from HEAD"
else
    log_fail "previous-release untagged" "got '$(_release_of "$WORK/after")', expected v1.0.0"
fi

_tagged "$WORK/release" v1.0.0
echo next >> "$WORK/release/ci/run.sh" && _commit "$WORK/release" next && git -C "$WORK/release" tag v1.1.0
if [[ "$(_release_of "$WORK/release")" == v1.0.0 ]]; then
    log_pass "on a release tag, the base is the release before it"
else
    log_fail "previous-release tagged" "got '$(_release_of "$WORK/release")', expected v1.0.0"
fi

_seed_repo "$WORK/untagged"
if OUT=$(_release_of "$WORK/untagged") && [[ -z "$OUT" ]]; then
    log_pass "with no release tag, previous-release prints nothing and exits 0"
else
    log_fail "previous-release no tag" "exit=$? out='$OUT'"
fi

_tagged "$WORK/since" v1.0.0
mkdir -p "$WORK/since/scripts"
printf '#!/usr/bin/env bash\nif true; then echo new; fi\n' > "$WORK/since/scripts/new.sh"
_commit "$WORK/since" "new file" && git -C "$WORK/since" checkout -qB main 2>/dev/null
SINCE_BASE=$(_base "$WORK/since")
GATE_CODE=0
OUT=$( cd "$WORK/since" && bash "$GATES" ratchet "$SINCE_BASE" ) || GATE_CODE=$?
if [[ "$SINCE_BASE" == v1.0.0 && $GATE_CODE -eq 1 ]] && grep -q '✗ scripts/new.sh' <<< "$OUT"; then
    log_pass "a file changed since the tag, unchanged since main, with no row fails here as it fails the release"
else
    log_fail "ratchet base" "base='$SINCE_BASE' exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
fi

echo ""
echo "=== Every hook library imports from outside its directory (CR-416) ==="

# The release run of v4.27.0 failed its Python floor on two modules that
# imported a sibling without putting their own directory on the path: run as
# a script they worked, so every test passed. The floor lived inline in the
# workflow and no local run replayed it.
#
# Not covered here: this runs the machine's python3, not the release run's
# 3.9. A syntax that only parses on 3.10 or later (`str | None` evaluated at
# import) passes a newer local Python. That stays the release run's job.

echo "  (floor run with $(python3 --version 2>&1), the release run uses 3.9)"
if OUT=$(cd "$ROOT_DIR" && bash "$GATES" python-floor 2>&1); then
    log_pass "every hooks/lib module imports from the repository root"
else
    log_fail "python floor" "$(grep 'FAIL' <<< "$OUT" | head -5 | tr '\n' ' ')"
fi

mkdir -p "$WORK/floor/hooks/lib"
printf 'VALUE = 1\n' > "$WORK/floor/hooks/lib/sibling.py"
printf 'import sibling\n' > "$WORK/floor/hooks/lib/orphan.py"
GATE_CODE=0
OUT=$( cd "$WORK/floor" && bash "$GATES" python-floor 2>&1 ) || GATE_CODE=$?
if [[ $GATE_CODE -eq 1 ]] && grep -q 'FAIL hooks/lib/orphan.py' <<< "$OUT" \
    && grep -q 'ok   hooks/lib/sibling.py' <<< "$OUT"; then
    log_pass "a module importing a sibling without its own directory on the path fails"
else
    log_fail "python floor seeded" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
fi

echo ""
echo "=== ruff and ShellCheck replay the release run (CR-417) ==="

# Both blocking checks lived inline in the workflow, so no local run replayed
# them. Not covered here: the local tool may sit at another version than the
# release runner's. ruff is pinned in the workflow, ShellCheck comes unpinned
# from the runner's apt, and a local tool at another version can disagree with
# the release run.

_missing_tool() { # <command> <tool>: the command run with only dirname on PATH
    local bin="$WORK/bare-$1" code=0 err
    mkdir -p "$bin" && ln -sf "$(command -v dirname)" "$bin/dirname"
    err=$( cd "$ROOT_DIR" && PATH="$bin" "$BASH" "$GATES" "$1" 2>&1 >/dev/null ) || code=$?
    if [[ $code -eq 3 ]] && grep -q "$2" <<< "$err"; then
        log_pass "$1 without $2 on PATH exits 3 and names the tool"
    else
        log_fail "$1 missing tool" "exit=$code $(tr '\n' ' ' <<< "$err" | head -c 300)"
    fi
}

_missing_tool ruff-bugs ruff
_missing_tool shellcheck-errors shellcheck

_repository_run() { # <command> <tool>: the command on this repository, or not run
    local out code=0
    if ! command -v "$2" >/dev/null 2>&1; then
        log_not_run "$1" "$2 is not installed"
        return 0
    fi
    out=$( cd "$ROOT_DIR" && bash "$GATES" "$1" 2>&1 ) || code=$?
    if [[ $code -eq 0 ]]; then
        log_pass "this repository passes $(head -1 <<< "$out")"
    else
        log_fail "$1" "exit=$code $(grep -v '^ ' <<< "$out" | head -8 | tr '\n' ' ')"
    fi
}

_repository_run ruff-bugs ruff
_repository_run shellcheck-errors shellcheck

if command -v ruff >/dev/null 2>&1; then
    mkdir -p "$WORK/ruff/hooks/lib"
    printf 'import os\n' > "$WORK/ruff/hooks/lib/bad.py"
    printf 'VALUE = 1\n' > "$WORK/ruff/hooks/lib/good.py"
    GATE_CODE=0
    OUT=$( cd "$WORK/ruff" && bash "$GATES" ruff-bugs 2>&1 ) || GATE_CODE=$?
    if [[ $GATE_CODE -eq 1 ]] && grep -q 'hooks/lib/bad.py' <<< "$OUT" \
        && ! grep -q 'hooks/lib/good.py' <<< "$OUT" && [[ ! -e "$WORK/ruff/.ruff_cache" ]]; then
        log_pass "an unused import fails ruff-bugs, with no packs/ and no cache left behind"
    else
        log_fail "ruff-bugs seeded" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
    fi
    mkdir -p "$WORK/noruff"
    GATE_CODE=0
    OUT=$( cd "$WORK/noruff" && bash "$GATES" ruff-bugs 2>&1 ) || GATE_CODE=$?
    if [[ $GATE_CODE -eq 1 ]] && grep -q 'hooks/lib/\*.py' <<< "$OUT"; then
        log_pass "a tree with no file to check fails ruff-bugs: no verdict is not a clean verdict"
    else
        log_fail "ruff-bugs empty" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
    fi
else
    log_not_run "ruff-bugs seeded" "ruff is not installed"
fi

if command -v shellcheck >/dev/null 2>&1; then
    mkdir -p "$WORK/sc/scripts"
    printf '#!/usr/bin/env bash\nfor arg in $@; do echo "$arg"; done\n' > "$WORK/sc/scripts/bad.sh"
    printf '#!/usr/bin/env bash\necho ok\n' > "$WORK/sc/scripts/good.sh"
    GATE_CODE=0
    OUT=$( cd "$WORK/sc" && bash "$GATES" shellcheck-errors 2>&1 ) || GATE_CODE=$?
    if [[ $GATE_CODE -eq 1 ]] && grep -q '✗ scripts/bad.sh' <<< "$OUT" \
        && ! grep -q '✗ scripts/good.sh' <<< "$OUT"; then
        log_pass "an error-severity finding fails shellcheck-errors and names its script"
    else
        log_fail "shellcheck-errors seeded" "exit=$GATE_CODE $(tr '\n' ' ' <<< "$OUT" | head -c 300)"
    fi
else
    log_not_run "shellcheck-errors seeded" "shellcheck is not installed"
fi

test_summary
