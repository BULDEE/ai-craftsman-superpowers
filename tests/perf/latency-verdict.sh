# shellcheck shell=bash
# =============================================================================
# The arithmetic of the latency verdict, and nothing else (CR-418).
#
# Sourced by tests/perf/test-hook-latency.sh, which times the hooks, and by
# tests/perf/test-latency-verdict.sh, which feeds it recorded numbers. It runs
# no timing, so the verdict can be replayed on a table from an issue.
#
# A ratio divides a hook's fastest time by the MEDIAN of three calibration
# readings: the run's opening one, one taken just before the row's timing and
# one just after. Dividing by the opening reading alone let one low reading
# fail an unchanged tree (issue #234: 3.61x on the run whose calibration was
# 147.6ms, 3.28x to 3.47x on the four others). Each reading stays the fastest
# of N runs, so the median sits where one reading sat and the ceilings set
# from earlier readings keep their meaning.
#
# Numbers reach python3 as arguments, never inside the program text. Anything
# that is not a number gives no output and a non-zero status.
# =============================================================================

# latency_median3 <ms> <ms> <ms> -> the middle reading, %.1f
latency_median3() {
    python3 -c '
import sys
readings = sorted(float(value) for value in sys.argv[1:4])
print("%.1f" % readings[1])
' "$@" 2>/dev/null
}

# latency_divide <ms> <denominator ms> -> the ratio, %.2f. A zero or missing
# denominator is no ratio.
latency_divide() {
    python3 -c '
import sys
print("%.2f" % (float(sys.argv[1]) / float(sys.argv[2])))
' "$@" 2>/dev/null
}

# latency_ratio <hook ms> <opening ms> <before ms> <after ms> -> hook / median
latency_ratio() {
    local denominator
    denominator="$(latency_median3 "$2" "$3" "$4")" || return 1
    latency_divide "$1" "$denominator"
}

# latency_at_most <ratio> <ceiling> -> status 0 when the ratio is at or below
# the ceiling. Anything that is not a number fails the comparison.
latency_at_most() {
    python3 -c '
import sys
sys.exit(0 if float(sys.argv[1]) <= float(sys.argv[2]) else 1)
' "$@" 2>/dev/null
}
