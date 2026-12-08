#!/usr/bin/env bash
# =============================================================================
# The latency verdict's arithmetic, judged on recorded numbers (CR-418).
#
# `tests/perf/test-hook-latency.sh` divides a hook's fastest time by a
# calibration. Dividing by the run's opening calibration alone let one low
# reading fail an unchanged tree: issue #234 measured post-write-check.sh at
# 512.0 to 537.7ms while the calibration moved between 147.6 and 157.3ms, and
# the run that crossed 3.55x was the one with the lowest calibration. The
# verdict now divides by the median of three readings, and this file replays
# the issue's table through `tests/perf/latency-verdict.sh` without timing
# anything.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
if ! source "$SCRIPT_DIR/latency-verdict.sh" 2>/dev/null; then
    log_fail "the verdict library can be sourced" "nothing at $SCRIPT_DIR/latency-verdict.sh"
    test_summary
fi

CEILING=3.55

# Reconstructed from issue #234, not measured. The issue reports each run's
# hook time range and calibration range, and the five ratios of `main`
# 34ac955 (3.42, 3.28, 3.47, 3.36, 3.61). Run 5 holds the issue's 147.6ms
# reading. The issue reports no per-run bracket, so the before and after
# readings of run i are the opening readings of runs i-1 and i+1, wrapping
# around.
# run|hook fastest|opening|before|after
REPLAY="1|537.7|157.2|147.6|156.1
2|512.0|156.1|157.2|153.0
3|530.9|153.0|156.1|157.3
4|528.5|157.3|153.0|147.6
5|532.8|147.6|157.3|157.2"

# The issue's ratios under the old rule, in run order.
ISSUE_RATIOS=(3.42 3.28 3.47 3.36 3.61)

# One python3 start, below the ~40ms hooks/lib/metrics-db.sh records.
SEEDED_MS=35

# crossings <rule> <added ms> -> the runs that cross the ceiling, space separated
crossings() {
    local rule="$1" added="$2" run hook opening before after ratio crossed=""
    while IFS='|' read -r run hook opening before after; do
        hook="$(python3 -c 'import sys; print("%.1f" % (float(sys.argv[1]) + float(sys.argv[2])))' "$hook" "$added")"
        if [[ "$rule" == "old" ]]; then
            ratio="$(latency_divide "$hook" "$opening")"
        else
            ratio="$(latency_ratio "$hook" "$opening" "$before" "$after")"
        fi
        latency_at_most "$ratio" "$CEILING" || crossed="${crossed}${crossed:+ }${run}"
    done <<< "$REPLAY"
    printf '%s' "$crossed"
}

count_words() {
    set -- $1
    printf '%s' "$#"
}

echo "=== Latency verdict (replay of issue #234) ==="

# Criterion 2 first: the fixture reproduces the failure it replays.
mismatched=""
index=0
while IFS='|' read -r run hook opening _ _; do
    ratio="$(latency_divide "$hook" "$opening")"
    far="$(python3 -c 'import sys; print(1 if abs(float(sys.argv[1]) - float(sys.argv[2])) > 0.01 else 0)' "$ratio" "${ISSUE_RATIOS[$index]}" 2>/dev/null || echo 1)"
    [[ "$far" == "1" ]] && mismatched="${mismatched} run ${run}: ${ratio}x against ${ISSUE_RATIOS[$index]}x"
    index=$((index + 1))
done <<< "$REPLAY"
if [[ -z "$mismatched" ]]; then
    log_pass "the old rule reproduces the issue's five ratios within 0.01"
else
    log_fail "the old rule reproduces the issue's five ratios within 0.01" "$mismatched"
fi

old_crossed="$(crossings old 0)"
if [[ "$old_crossed" == "5" ]]; then
    log_pass "the old rule crosses ${CEILING}x on run 5 only, the lowest calibration"
else
    log_fail "the old rule crosses ${CEILING}x on run 5 only" "crossed on '${old_crossed}'"
fi

# Criterion 1: the same table under the median of three readings.
new_crossed="$(crossings new 0)"
if [[ -z "$new_crossed" ]]; then
    log_pass "the median of three readings keeps all five runs at or below ${CEILING}x"
else
    log_fail "the median of three readings keeps all five runs at or below ${CEILING}x" \
        "crossed on runs '${new_crossed}'"
fi

# Criterion 4: a seeded python3 start is caught at least as often as before.
old_caught="$(count_words "$(crossings old "$SEEDED_MS")")"
new_caught="$(count_words "$(crossings new "$SEEDED_MS")")"
if [[ "$new_caught" -ge "$old_caught" && "$new_caught" -gt 0 ]]; then
    log_pass "${SEEDED_MS}ms more per call crosses on ${new_caught} of 5 runs, ${old_caught} under the old rule"
else
    log_fail "${SEEDED_MS}ms more per call is caught at least as often as under the old rule" \
        "new rule ${new_caught} of 5, old rule ${old_caught} of 5"
fi

# The median itself: one low reading among three cannot set it.
median="$(latency_median3 147.6 157.3 157.2)"
if [[ "$median" == "157.2" ]]; then
    log_pass "the median of 147.6, 157.3 and 157.2 is 157.2"
else
    log_fail "the median of 147.6, 157.3 and 157.2 is 157.2" "got '${median}'"
fi

# Criterion 5: the boundary passes, a non-number fails.
if latency_at_most 3.55 "$CEILING"; then
    log_pass "a ratio equal to its ceiling passes"
else
    log_fail "a ratio equal to its ceiling passes" "3.55 against ${CEILING} was refused"
fi
if latency_at_most "not-a-number" "$CEILING"; then
    log_fail "a ratio that is not a number fails" "'not-a-number' passed against ${CEILING}"
else
    log_pass "a ratio that is not a number fails"
fi
if latency_at_most "" "$CEILING"; then
    log_fail "an empty ratio fails" "'' passed against ${CEILING}"
else
    log_pass "an empty ratio fails"
fi

# No number, no ratio: an unmeasured reading never becomes a verdict.
if unmeasured="$(latency_ratio 500.0 150.0 "" 151.0)"; then
    log_fail "a missing calibration reading gives no ratio" "got '${unmeasured}'"
else
    log_pass "a missing calibration reading gives no ratio"
fi

test_summary
