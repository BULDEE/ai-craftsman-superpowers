#!/usr/bin/env bash
# =============================================================================
# The local suite fails on what the CI fails on (CR-364). Pull request #146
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

# What the next push would be judged against: where this branch left main.
_base() {
    git -C "$ROOT_DIR" merge-base HEAD origin/main 2>/dev/null || git -C "$ROOT_DIR" merge-base HEAD main 2>/dev/null
}

echo ""
echo "=== This repository passes both CI gates ==="

if OUT=$(cd "$ROOT_DIR" && bash "$GATES" exec-bits); then
    log_pass "every entry point carries the exec bit git records"
else
    log_fail "exec bits" "$(grep '✗' <<< "$OUT" | head -5 | tr '\n' ' ')"
fi

BASE=$(_base)
if [[ -z "$BASE" ]]; then
    echo "  (ratchet not judged: no main branch to compare with, the CI job judges it)"
elif OUT=$(cd "$ROOT_DIR" && bash "$GATES" ratchet "$BASE"); then
    log_pass "every file changed since main matches its committed mark"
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

test_summary
