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

# =============================================================================
# The self-checks' slow run, sized from the reading it is judged by (CR-425).
#
# Issue #248: `regressed` ended `got 'under' (first 0.71x)` while no hook
# changed. Its sleep was sized once from the opening calibration and divided by
# the median of that reading and two later ones, so a load that rose during
# the run lifted the median and left the sleep where it was. The new rule sizes
# the sleep from max(opening, before), and the median of three readings never
# exceeds the larger of two of them.
# =============================================================================
echo "=== The self-checks' slow run (replay of issue #248) ==="

# Criterion 1: the larger of the two readings sizes the run, rounded up to the ms.
for case in "120.0|0.138" "90.0|0.115"; do
    over="$(latency_over_seconds 1.0 100.0 "${case%|*}")"
    if [[ "$over" == "${case#*|}" ]]; then
        log_pass "the slow run at ceiling 1.0, opening 100.0 and reading ${case%|*} sleeps ${over}s"
    else
        log_fail "the slow run at ceiling 1.0, opening 100.0 and reading ${case%|*} sleeps ${case#*|}s" "got '${over}'"
    fi
done

# Criterion 2: no number, no duration.
for refused in busy ""; do
    if over="$(latency_over_seconds 1.0 100.0 "$refused")" || [[ -n "$over" ]]; then
        log_fail "a reading of '${refused}' gives no duration" "got '${over}' and a zero status or an output"
    else
        log_pass "a reading of '${refused}' gives no duration"
    fi
done

# slow_run_seconds <rule> <ceiling> <opening ms> <before ms> -> the slow run's
# sleep. The old rule is the code before CR-425: the opening reading alone.
slow_run_seconds() {
    if [[ "$1" == "old" ]]; then
        python3 -c 'import sys; print("%.3f" % (1.15 * float(sys.argv[1]) * float(sys.argv[2]) / 1000.0))' "$2" "$3"
        return
    fi
    latency_over_seconds "$2" "$3" "$4"
}

# slow_run_ratio <rule> <ceiling> <opening ms> <before ms> <after ms> -> the
# ratio of a run that takes exactly its sleep, through the verdict's own rule
slow_run_ratio() {
    local seconds duration_ms
    seconds="$(slow_run_seconds "$1" "$2" "$3" "$4")" || return 1
    duration_ms="$(latency_divide "$seconds" 0.001)" || return 1
    latency_ratio "$duration_ms" "$3" "$4" "$5"
}

# not_over <rule> <grid> -> the grid rows whose slow run is not above its ceiling
not_over() {
    local rule="$1" ceiling opening before after ratio missed=""
    while IFS='|' read -r ceiling opening before after; do
        ratio="$(slow_run_ratio "$rule" "$ceiling" "$opening" "$before" "$after")"
        if [[ -z "$ratio" ]] || latency_at_most "$ratio" "$ceiling"; then
            missed="${missed}${missed:+, }${ceiling}x at ${opening}/${before}/${after}ms (${ratio:-no ratio})"
        fi
    done <<< "$2"
    printf '%s' "$missed"
}

# ceiling|opening|before|after: every reading rising, falling or mixed, at the
# 1.0x ceiling and at the Darwin post-write 3.45x.
GRID="$(python3 -c '
import itertools, sys
for ceiling in ("1.0", "3.45"):
    for row in itertools.product(sys.argv[1:], repeat=3):
        print("|".join((ceiling,) + row))
' 80.0 100.0 130.0 160.0)"

# Criterion 4 first: the old rule reproduces the issue's failure.
RISING="1.0|100.0|130.0|130.0"
old_ratio="$(slow_run_ratio old 1.0 100.0 130.0 130.0)"
old_missed="$(not_over old "$RISING")"
if [[ "$old_ratio" == "0.88" && -n "$old_missed" ]]; then
    log_pass "the old rule puts the slow run under its ceiling when the load rises (${old_missed})"
else
    log_fail "the old rule puts the slow run under its ceiling when the load rises" \
        "got '${old_ratio}', missed '${old_missed}'"
fi

# Criterion 3: the new rule keeps every row of the grid above its ceiling.
grid_rows="$(printf '%s\n' "$GRID" | wc -l | tr -d ' ')"
new_missed="$(not_over new "$GRID")"
if [[ "$grid_rows" == "128" && -z "$new_missed" ]]; then
    log_pass "sized from max(opening, before), the slow run stays above its ceiling in all ${grid_rows} cases"
else
    log_fail "sized from max(opening, before), the slow run stays above its ceiling in all 128 cases" \
        "${grid_rows} rows, not over on: ${new_missed}"
fi

# Criteria 5 and 6: the built command reads its reading when it runs. A stub
# `sleep` records what it was asked and returns at once.
STUB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/latency-verdict.XXXXXX")"
trap 'rm -rf "$STUB_DIR"' EXIT
cat > "$STUB_DIR/sleep" <<STUB
#!/bin/sh
printf '%s' "\$1" >> '$STUB_DIR/slept'
STUB
chmod +x "$STUB_DIR/sleep"
READING_FILE="$STUB_DIR/calibration before"

# run_over_command -> the built command's status, with the stub first on PATH
run_over_command() {
    rm -f "$STUB_DIR/slept"
    env "PATH=$STUB_DIR:$PATH" bash -c "$(latency_over_command 1.0 100.0 "$READING_FILE")" >/dev/null 2>&1
}

for case in "120.0|0.138" "90.0|0.115"; do
    printf '%s\n' "${case%|*}" > "$READING_FILE"
    run_over_command
    slept="$(cat "$STUB_DIR/slept" 2>/dev/null)"
    if [[ "$slept" == "${case#*|}" ]]; then
        log_pass "the built command sleeps ${slept}s when the reading file holds ${case%|*}"
    else
        log_fail "the built command sleeps ${case#*|}s when the reading file holds ${case%|*}" "the stub recorded '${slept}'"
    fi
done

for reading in absent busy; do
    rm -f "$READING_FILE"
    [[ "$reading" == "busy" ]] && printf 'busy\n' > "$READING_FILE"
    if run_over_command || [[ -f "$STUB_DIR/slept" ]]; then
        log_fail "a reading file ${reading} runs no sleep and fails" \
            "the stub recorded '$(cat "$STUB_DIR/slept" 2>/dev/null)', or the command exited 0"
    else
        log_pass "a reading file ${reading} runs no sleep and fails"
    fi
done

test_summary
