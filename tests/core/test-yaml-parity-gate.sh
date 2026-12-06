#!/usr/bin/env bash
# =============================================================================
# The manifest reader parity gate decides once whether the PyYAML against
# fallback comparison runs, reports not run, or fails.
#
# Absence is simulated with an outer PYTHONPATH holding the blocker, so every
# case runs the same on a machine with or without PyYAML. Every subprocess
# writes its not-run lines to its own scratch file: the file the runner gave
# this script must only ever hold what this script itself did not run.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

GATE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-yaml-gate.XXXXXX")
BLOCKER_DIR="$GATE_DIR/blocker"
mkdir -p "$BLOCKER_DIR" "$GATE_DIR/empty"
yaml_parity_blocker "$BLOCKER_DIR"

# run_gate <outer PYTHONPATH> <noyaml dir> <CRAFTSMAN_REQUIRE_PYYAML> <not-run file> [<label>]
# Prints the gate's output, then `rc=<status> failed=<TESTS_FAILED>`.
run_gate() {
    env PYTHONPATH="$1" CRAFTSMAN_REQUIRE_PYYAML="$3" CRAFTSMAN_NOT_RUN_FILE="$4" bash -c '
        source "$1/tests/lib/test-helpers.sh"
        source "$1/tests/lib/yaml-parity.sh"
        yaml_parity_gate "${@:2}"
        echo "rc=$? failed=$TESTS_FAILED"
    ' _ "$ROOT_DIR" "$2" ${5:+"$5"} 2>&1
}

# run_absent_report <CRAFTSMAN_REQUIRE_PYYAML> <not-run file>
# Prints the report's output, then `failed=<TESTS_FAILED>`.
run_absent_report() {
    env CRAFTSMAN_REQUIRE_PYYAML="$1" CRAFTSMAN_NOT_RUN_FILE="$2" bash -c '
        source "$1/tests/lib/test-helpers.sh"
        source "$1/tests/lib/yaml-parity.sh"
        yaml_absent_report "the reported part" "PyYAML is absent in this case"
        echo "failed=$TESTS_FAILED"
    ' _ "$ROOT_DIR" 2>&1
}

echo ""
echo "=== log_not_run with no runner file ==="

STANDALONE="$GATE_DIR/standalone.sh"
cat > "$STANDALONE" <<SH
source "$ROOT_DIR/tests/lib/test-helpers.sh"
log_pass "the only other assertion"
log_not_run "the standalone part" "nothing to compare"
test_summary
SH
STANDALONE_OUT=$(cd "$GATE_DIR" && env -u CRAFTSMAN_NOT_RUN_FILE bash "$STANDALONE" 2>&1)
STANDALONE_RC=$?
if [[ "$STANDALONE_RC" -eq 0 && "$STANDALONE_OUT" == *"NOT RUN: the standalone part: nothing to compare"* \
    && -z "$(find "$GATE_DIR" -maxdepth 1 -type f ! -name standalone.sh)" ]]; then
    log_pass "log_not_run prints its line, writes no file, and leaves a passing script at exit 0"
else
    log_fail "log_not_run on its own" "rc=$STANDALONE_RC output: $STANDALONE_OUT"
fi

echo ""
echo "=== PyYAML absent, the comparison is reported not run ==="

ABSENT_FILE="$GATE_DIR/absent.not-run"
: > "$ABSENT_FILE"
ABSENT_OUT=$(run_gate "$BLOCKER_DIR" "$BLOCKER_DIR" "" "$ABSENT_FILE")
ABSENT_LINES=$(grep -c "manifest reader parity" "$ABSENT_FILE")
if [[ "$ABSENT_OUT" == *"rc=1 failed=0"* && "$ABSENT_LINES" == "1" && "$(wc -l < "$ABSENT_FILE" | tr -d ' ')" == "1" ]]; then
    log_pass "the gate closes, fails nothing, and names the comparison once as not run"
else
    log_fail "PyYAML absent" "output: $ABSENT_OUT not-run file: $(cat "$ABSENT_FILE")"
fi

echo ""
echo "=== PyYAML absent and required, the comparison fails ==="

REQUIRED_FILE="$GATE_DIR/required.not-run"
: > "$REQUIRED_FILE"
REQUIRED_OUT=$(run_gate "$BLOCKER_DIR" "$BLOCKER_DIR" 1 "$REQUIRED_FILE")
if [[ "$REQUIRED_OUT" == *"rc=1 failed=1"* && "$REQUIRED_OUT" == *"CRAFTSMAN_REQUIRE_PYYAML=1"* \
    && ! -s "$REQUIRED_FILE" ]]; then
    log_pass "CRAFTSMAN_REQUIRE_PYYAML=1 turns the absence into one failure and nothing not run"
else
    log_fail "PyYAML required" "output: $REQUIRED_OUT not-run file: $(cat "$REQUIRED_FILE")"
fi

echo ""
echo "=== A labelled gate names what it gates ==="

LABEL_FILE="$GATE_DIR/label.not-run"
: > "$LABEL_FILE"
LABEL_OUT=$(run_gate "$BLOCKER_DIR" "$BLOCKER_DIR" "" "$LABEL_FILE" "the labelled comparison")
if [[ "$LABEL_OUT" == *"rc=1 failed=0"* && "$(wc -l < "$LABEL_FILE" | tr -d ' ')" == "1" \
    && "$(cat "$LABEL_FILE")" == *"the labelled comparison"* \
    && "$(cat "$LABEL_FILE")" != *"manifest reader parity"* ]]; then
    log_pass "a label given as second argument replaces the manifest reader parity in the not-run line"
else
    log_fail "labelled gate" "output: $LABEL_OUT not-run file: $(cat "$LABEL_FILE")"
fi

echo ""
echo "=== yaml_absent_report reports the absence once ==="

REPORT_FILE="$GATE_DIR/report.not-run"
: > "$REPORT_FILE"
REPORT_OUT=$(run_absent_report "" "$REPORT_FILE")
if [[ "$REPORT_OUT" == *"failed=0"* && "$(wc -l < "$REPORT_FILE" | tr -d ' ')" == "1" \
    && "$(cat "$REPORT_FILE")" == *"the reported part"* ]]; then
    log_pass "without the strict switch the absence is one not-run line and no failure"
else
    log_fail "absent report, not required" "output: $REPORT_OUT not-run file: $(cat "$REPORT_FILE")"
fi

STRICT_FILE="$GATE_DIR/report-strict.not-run"
: > "$STRICT_FILE"
STRICT_OUT=$(run_absent_report 1 "$STRICT_FILE")
if [[ "$STRICT_OUT" == *"failed=1"* && "$STRICT_OUT" == *"CRAFTSMAN_REQUIRE_PYYAML=1"* && ! -s "$STRICT_FILE" ]]; then
    log_pass "under CRAFTSMAN_REQUIRE_PYYAML=1 the absence is one failure and nothing not run"
else
    log_fail "absent report, required" "output: $STRICT_OUT not-run file: $(cat "$STRICT_FILE")"
fi

echo ""
echo "=== A blocker that does not block fails the control ==="

if python3 -c "import yaml" 2>/dev/null; then
    UNBLOCKED_FILE="$GATE_DIR/unblocked.not-run"
    : > "$UNBLOCKED_FILE"
    UNBLOCKED_OUT=$(run_gate "" "$GATE_DIR/empty" "" "$UNBLOCKED_FILE")
    if [[ "$UNBLOCKED_OUT" == *"rc=1 failed=1"* && "$UNBLOCKED_OUT" == *"control: PyYAML was not blocked"* ]]; then
        log_pass "a blocker directory that blocks nothing fails the control"
    else
        log_fail "unblocked control" "output: $UNBLOCKED_OUT"
    fi
else
    log_not_run "the unblocked control of the parity gate" \
        "PyYAML is absent here, so there is nothing a blocker could fail to block"
fi

rm -rf "$GATE_DIR"
test_summary
