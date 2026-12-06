#!/usr/bin/env bash
# =============================================================================
# The two checks that need PyYAML beside the manifest reader parity, the rule
# registry reader parity and the plugin.yaml validation, report what they did
# not run instead of passing it, and fail it under CRAFTSMAN_REQUIRE_PYYAML=1.
#
# Each file runs as a child process. Absence is simulated with an outer
# PYTHONPATH holding the blocker, so cases A and B run the same on a machine
# with or without PyYAML. Every child writes its not-run lines to its own
# scratch file: the file the runner gave this script must only ever hold what
# this script itself did not run.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

REGISTRY="$ROOT_DIR/tests/ci/test-rule-registry.sh"
HERMES="$ROOT_DIR/tests/adapters/test-hermes-plugin.sh"
DEP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-pyyaml-dependents.XXXXXX")
BLOCKER_DIR="$DEP_DIR/blocker"
mkdir -p "$BLOCKER_DIR"
yaml_parity_blocker "$BLOCKER_DIR"

# run_child <target> <outer PYTHONPATH> <CRAFTSMAN_REQUIRE_PYYAML> <not-run file>
# Prints the child's output, then `rc=<status>`.
run_child() {
    : > "$4"
    env PYTHONPATH="$2" CRAFTSMAN_REQUIRE_PYYAML="$3" CRAFTSMAN_NOT_RUN_FILE="$4" bash "$1" 2>&1
    echo "rc=$?"
}

# not_run_lines <not-run file> - the number of lines the child reported not run.
not_run_lines() {
    wc -l < "$1" | tr -d ' '
}

echo ""
echo "=== Case A: PyYAML blocked, not required ==="

A_REG_FILE="$DEP_DIR/a-registry.not-run"
A_REG_OUT=$(run_child "$REGISTRY" "$BLOCKER_DIR" "" "$A_REG_FILE")
A_REG_FALLBACK=$(grep -c "under the fallback reader" <<< "$A_REG_OUT")
if [[ "$A_REG_OUT" == *"rc=0" && "$(not_run_lines "$A_REG_FILE")" == "1" \
    && "$(cat "$A_REG_FILE")" == *"rule registry reader parity"* \
    && "$A_REG_FALLBACK" == "3" && "$A_REG_OUT" != *"with and without PyYAML"* ]]; then
    log_pass "the rule registry runs its fallback checks and names the reader parity once as not run"
else
    log_fail "rule registry, PyYAML blocked" \
        "fallback passes=$A_REG_FALLBACK not-run file: $(cat "$A_REG_FILE") output tail: $(tail -5 <<< "$A_REG_OUT")"
fi

A_HER_FILE="$DEP_DIR/a-hermes.not-run"
A_HER_OUT=$(run_child "$HERMES" "$BLOCKER_DIR" "" "$A_HER_FILE")
if [[ "$A_HER_OUT" == *"rc=0" && "$A_HER_OUT" != *"command not found"* \
    && "$(not_run_lines "$A_HER_FILE")" == "1" && "$(cat "$A_HER_FILE")" == *"plugin.yaml validation"* ]]; then
    log_pass "the Hermes plugin suite names the plugin.yaml validation once as not run"
else
    log_fail "Hermes plugin, PyYAML blocked" \
        "not-run file: $(cat "$A_HER_FILE") output tail: $(tail -5 <<< "$A_HER_OUT")"
fi

echo ""
echo "=== Case B: PyYAML blocked and required ==="

B_REG_FILE="$DEP_DIR/b-registry.not-run"
B_REG_OUT=$(run_child "$REGISTRY" "$BLOCKER_DIR" 1 "$B_REG_FILE")
if [[ "$B_REG_OUT" != *"rc=0" && "$B_REG_OUT" == *"CRAFTSMAN_REQUIRE_PYYAML=1"* && ! -s "$B_REG_FILE" ]]; then
    log_pass "the rule registry fails the reader parity it could not run"
else
    log_fail "rule registry, PyYAML required" \
        "not-run file: $(cat "$B_REG_FILE") output tail: $(tail -5 <<< "$B_REG_OUT")"
fi

B_HER_FILE="$DEP_DIR/b-hermes.not-run"
B_HER_OUT=$(run_child "$HERMES" "$BLOCKER_DIR" 1 "$B_HER_FILE")
if [[ "$B_HER_OUT" != *"rc=0" && "$B_HER_OUT" == *"CRAFTSMAN_REQUIRE_PYYAML=1"* && ! -s "$B_HER_FILE" ]]; then
    log_pass "the Hermes plugin suite fails the plugin.yaml validation it could not run"
else
    log_fail "Hermes plugin, PyYAML required" \
        "not-run file: $(cat "$B_HER_FILE") output tail: $(tail -5 <<< "$B_HER_OUT")"
fi

echo ""
echo "=== Case C: PyYAML present and required ==="

if python3 -c "import yaml" 2>/dev/null; then
    C_REG_FILE="$DEP_DIR/c-registry.not-run"
    C_REG_OUT=$(run_child "$REGISTRY" "" 1 "$C_REG_FILE")
    C_REG_BOTH=$(grep -c "with and without PyYAML" <<< "$C_REG_OUT")
    if [[ "$C_REG_OUT" == *"rc=0" && ! -s "$C_REG_FILE" && "$C_REG_BOTH" == "3" ]]; then
        log_pass "the rule registry compares both readers when PyYAML is present"
    else
        log_fail "rule registry, PyYAML present" \
            "comparison passes=$C_REG_BOTH not-run file: $(cat "$C_REG_FILE") output tail: $(tail -5 <<< "$C_REG_OUT")"
    fi
    C_HER_FILE="$DEP_DIR/c-hermes.not-run"
    C_HER_OUT=$(run_child "$HERMES" "" 1 "$C_HER_FILE")
    if [[ "$C_HER_OUT" == *"rc=0" && ! -s "$C_HER_FILE" \
        && "$C_HER_OUT" == *"plugin.yaml declares the craftsman plugin and its hooks"* ]]; then
        log_pass "the Hermes plugin suite validates plugin.yaml when PyYAML is present"
    else
        log_fail "Hermes plugin, PyYAML present" \
            "not-run file: $(cat "$C_HER_FILE") output tail: $(tail -5 <<< "$C_HER_OUT")"
    fi
else
    yaml_absent_report "the PyYAML-present run of the PyYAML dependents" \
        "PyYAML is absent here, so neither file could run its PyYAML half"
fi

rm -rf "$DEP_DIR"
test_summary
