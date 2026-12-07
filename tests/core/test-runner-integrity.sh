#!/usr/bin/env bash
# =============================================================================
# The runner must actually run every test this repository ships.
#
# Nine suites were defined in run-tests.sh and never called from main():
# hostile-repo, ratchet, design-panel, okf-knowledge, dashboard,
# tooling-detect, verify-loop, observation, instincts. The suite reported
# 213/0 while the entire hostile-repository security suite sat unexecuted.
# A green suite that skips a third of its files is worse than a red one: it
# reports coverage it does not have.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

RUNNER="$ROOT_DIR/tests/run-tests.sh"

echo ""
echo "=== Every test function the runner defines is called ==="

DEFINED=$(grep -oE "^test_[a-z_0-9]+\(\)" "$RUNNER" | tr -d '()' | sort -u)
CALLED=$(sed -n '/^main()/,/^}/p' "$RUNNER" | grep -oE "^[[:space:]]+test_[a-z_0-9]+$" | tr -d ' ' | sort -u)

if [[ -z "$DEFINED" || -z "$CALLED" ]]; then
    log_fail "could not read the runner's functions" \
        "defined='${DEFINED//$'\n'/,}' called='${CALLED//$'\n'/,}' - the comparison would pass vacuously"
    test_summary
fi

# test_skill_structure is called from the per-skill loop, not from main's list.
ORPHANS=$(comm -23 <(printf '%s\n' "$DEFINED") <(printf '%s\n' "$CALLED") \
    | grep -v '^test_skill_structure$' || true)

if [[ -z "$ORPHANS" ]]; then
    log_pass "no test function is defined and then never called"
else
    log_fail "dead test functions" "$(printf '%s' "$ORPHANS" | tr '\n' ' ')"
fi

echo ""
echo "=== Every test file is reachable from the runner ==="

# Pack suites are globbed by test_pack_suites, so tests/packs/ is covered by
# construction. Every other directory names its files one by one and is where a
# new file goes unnoticed.
#
# tests/templates/ was missing from this list, which is exactly how
# test-templates.sh came to sit unexecuted with four red assertions while the
# suite reported green. This guard existed to catch that and did not, because
# it enumerated the directories instead of discovering them.
#
# tests/lib/ is excluded on purpose: it holds test-helpers.sh, a library that
# the suites source rather than a suite the runner calls.
UNREFERENCED=""
CHECKED=0
for script in "$ROOT_DIR"/tests/core/test-*.sh "$ROOT_DIR"/tests/ci/test-*.sh \
              "$ROOT_DIR"/tests/adapters/test-*.sh "$ROOT_DIR"/tests/templates/test-*.sh "$ROOT_DIR"/tests/mods/test-*.sh; do
    [[ -f "$script" ]] || continue
    CHECKED=$((CHECKED + 1))
    name="$(basename "$script")"
    # This file is the guard itself; it is named below like any other.
    grep -q "$name" "$RUNNER" || UNREFERENCED="${UNREFERENCED} ${name}"
done

if [[ $CHECKED -eq 0 ]]; then
    log_fail "no test file found" "the check above verified nothing"
elif [[ -z "$UNREFERENCED" ]]; then
    log_pass "all ${CHECKED} test files outside tests/packs are named in the runner"
else
    log_fail "test files the runner never mentions" "$UNREFERENCED"
fi

echo ""
echo "=== The pack suite loop still globs a real directory ==="

PACK_COUNT=$(find "$ROOT_DIR/tests/packs" -maxdepth 1 -name 'test-*.sh' 2>/dev/null | wc -l | tr -d ' ')
if [[ "$PACK_COUNT" -gt 0 ]] && grep -q 'packs_dir"/test-\*\.sh' "$RUNNER"; then
    log_pass "${PACK_COUNT} pack suite(s) are picked up by the glob"
else
    log_fail "pack suites unreachable" \
        "found ${PACK_COUNT} file(s) and the runner's glob did not match"
fi

echo ""
echo "=== A part a subtest did not run reaches the summary ==="

# A subtest that skips part of itself used to print NOT RUN into an output the
# runner discards on success, and the suite read Skipped: 0. Each case drives
# the real runner, sourced in its own process, on a scratch subtest.
NOT_RUN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-not-run.XXXXXX")

scratch_subtest() { # <path> <true when it reports a part not run>
    {
        echo "source \"$ROOT_DIR/tests/lib/test-helpers.sh\""
        echo 'log_pass "the scratch assertion"'
        [[ "$2" == true ]] && echo 'log_not_run "the scratch comparison" "its reader is absent"'
        echo 'test_summary'
    } > "$1"
}

# The counters are printed with colours between the label and the number.
drive_runner() { # <script to source after the runner>
    bash -c "source \"$RUNNER\"; $1" 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g'
}

after_summary() { # <runner output>
    printf '%s\n' "$1" | sed -n '/Test Summary/,$p' | sed 1d
}

scratch_subtest "$NOT_RUN_DIR/reports.sh" true
REPORTED=$(drive_runner "run_subtest Scratch '$NOT_RUN_DIR/reports.sh'; print_summary")
if [[ "$REPORTED" == *"Skipped: 1"* ]] \
    && after_summary "$REPORTED" | grep "Scratch" | grep -q "the scratch comparison"; then
    log_pass "a part not run counts as skipped and is named, with its subtest, in the summary"
else
    log_fail "a part not run is lost" "output: $REPORTED"
fi

scratch_subtest "$NOT_RUN_DIR/silent.sh" false
SILENT=$(drive_runner "run_subtest Scratch '$NOT_RUN_DIR/silent.sh'; print_summary")
if [[ "$SILENT" == *"Skipped: 0"* ]] && ! after_summary "$SILENT" | grep -q "the scratch comparison"; then
    log_pass "control: a subtest that ran whole adds no skip and no summary line"
else
    log_fail "control: a whole subtest reads as not run" "output: $SILENT"
fi

SOURCED=$(drive_runner ":")
if [[ "$SOURCED" != *"Test Summary"* ]]; then
    log_pass "sourcing the runner runs no suite"
else
    log_fail "sourcing the runner ran the suite" "$(printf '%s' "$SOURCED" | tail -5)"
fi

# The end-of-run check fails a run that left a craftsman-* entry in its TMPDIR
# (CR-414: one rules store per hook call, 177381 entries on one machine).
mkdir -p "$NOT_RUN_DIR/dirty" "$NOT_RUN_DIR/clean"
touch "$NOT_RUN_DIR/dirty/craftsman-leftover-x"
DIRTY=$(SUITE_LEFTOVER_WAIT=0 drive_runner "check_tmpdir_leftovers '$NOT_RUN_DIR/dirty'; echo \"counters=\$TESTS_PASSED/\$TESTS_FAILED\"")
if [[ "$DIRTY" == *"counters=0/1"* && "$DIRTY" == *"craftsman-leftover-x"* ]]; then
    log_pass "a craftsman-* entry left in TMPDIR fails the run and is named"
else
    log_fail "a craftsman-* leftover does not fail the run" "output: $DIRTY"
fi
CLEAN=$(SUITE_LEFTOVER_WAIT=0 drive_runner "check_tmpdir_leftovers '$NOT_RUN_DIR/clean'; echo \"counters=\$TESTS_PASSED/\$TESTS_FAILED\"")
if [[ "$CLEAN" == *"counters=1/0"* ]]; then
    log_pass "control: an empty TMPDIR passes the leftover check"
else
    log_fail "control: an empty TMPDIR does not pass the leftover check" "output: $CLEAN"
fi
rm -rf "$NOT_RUN_DIR"

test_summary
