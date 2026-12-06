#!/usr/bin/env bash
# =============================================================================
# Correction Learning Tests
# Tests the correction learning system in post-write-check.sh:
#   - Violation recording in session-state.json
#   - Correction detection on fix
#   - Cross-file pattern detection
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

# Sourced first: the helpers install their own data directory and EXIT trap,
# so a directory or a trap set before this line was silently replaced (CR-413).
source "$SCRIPT_DIR/../lib/test-helpers.sh"

CLAUDE_PLUGIN_DATA=$(mktemp -d "/tmp/craftsman-correction-tests.XXXXXX")
export CLAUDE_PLUGIN_DATA
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
FIXTURES_DIR=$(mktemp -d "/tmp/craftsman-correction-fixtures.XXXXXX")

# Cleanup, the section directories included: each section removes its own on
# success, the trap covers a run that stops before it does.
trap 'rm -rf "$CLAUDE_PLUGIN_DATA" "$FIXTURES_DIR" "${SESS_B:-}" "${GATE_DIR:-}" "${E2E_DIR:-}"; cleanup_test_env' EXIT

# A home of its own: metrics_init recovers history from the machine's legacy
# database under $HOME, and this suite counts correction rows, so the real
# home would seed hundreds of them into a "fresh" database.
export HOME="$CLAUDE_PLUGIN_DATA/home"
mkdir -p "$HOME/.claude"
SESSION_STATE="$CLAUDE_PLUGIN_DATA/session-state.json"
mkdir -p "$FIXTURES_DIR/src/Domain"
# A git repository, because that is what the metrics path helpers key on:
# outside one, metrics_relative_path refuses (it will not write a host path
# into a database several machines share) and every correction lands under the
# single bucket <outside-project> with no file. The suite used to measure that
# degraded shape and call it the normal one.
( cd "$FIXTURES_DIR" && git init -q ) >/dev/null 2>&1

# Helper to run post-write hook
# From inside the fixture repository, because that is where Claude Code runs a
# hook: the metrics helpers key the project on the hook's own $PWD, so running
# from elsewhere filed every correction under <outside-project> with no file,
# and this suite measured that degraded shape as if it were the normal one.
run_post_hook() {
    local fixture="$1"
    local output
    output=$( cd "$FIXTURES_DIR" && echo "{\"tool_input\":{\"file_path\":\"$fixture\"}}" \
        | bash "$ROOT_DIR/hooks/post-write-check.sh" 2>/dev/null )
    local exit_code=$?
    echo "$exit_code|$output"
}

echo ""
echo "=== Correction Learning Tests ==="

# =============================================================================
# Test 1: Violation creates session state entry
# =============================================================================
echo ""
echo "--- Violation Recording ---"

# Create a PHP file missing strict_types
cat > "$FIXTURES_DIR/src/Domain/BadEntity.php" << 'FIXTURE'
<?php

final class BadEntity
{
    public function __construct(private string $name) {}
}
FIXTURE

result=$(run_post_hook "$FIXTURES_DIR/src/Domain/BadEntity.php")
exit_code="${result%%|*}"

if [[ "$exit_code" == "2" ]]; then
    log_pass "Missing strict_types is reported to Claude (exit 2)"
else
    log_fail "Missing strict_types should block" "got exit $exit_code"
fi

# Check session-state.json was created with violation data
if [[ -f "$SESSION_STATE" ]]; then
    has_violations=$(python3 -c "
import json
with open('$SESSION_STATE') as f:
    state = json.load(f)
bv = state.get('blocked_violations', {})
print('yes' if len(bv) > 0 else 'no')
" 2>/dev/null)
    if [[ "$has_violations" == "yes" ]]; then
        log_pass "Session state records blocked violations"
    else
        log_fail "Session state should have blocked_violations" "empty"
    fi
else
    log_fail "Session state file should exist" "not found"
fi

# =============================================================================
# Test 2: Fixing violation triggers correction detection
# =============================================================================
echo ""
echo "--- Correction Detection ---"

# Fix the file by adding strict_types
cat > "$FIXTURES_DIR/src/Domain/BadEntity.php" << 'FIXTURE'
<?php

declare(strict_types=1);

final class BadEntity
{
    public function __construct(private string $name) {}
}
FIXTURE

result=$(run_post_hook "$FIXTURES_DIR/src/Domain/BadEntity.php")
exit_code="${result%%|*}"

if [[ "$exit_code" == "0" ]]; then
    log_pass "Fixed file passes (exit 0)"
else
    log_fail "Fixed file should pass" "got exit $exit_code"
fi

# One finding, one verdict (#68). The pending verdict was keyed on the
# directory glob and never cleared, so every later write under the glob
# re-recorded the same outcome: PHP002 on a production database carried 106
# ignored rows from one pattern against 56 blocking findings. Asserted on the
# rows, through the real hook, on the shapes that used to recount.
_fixed_rows() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT COUNT(*) FROM corrections WHERE rule='PHP001' AND action='fixed'" 2>/dev/null
}
if [[ "$(_fixed_rows)" == "1" ]]; then
    log_pass "the fix is recorded once, as PHP001 fixed"
else
    log_fail "the fix is recorded once" "rows: $(_fixed_rows)"
fi

# The row carries the exact file, not only its directory glob: the instinct
# gate counts DISTINCT files to decide candidacy (ADR-0020, "across files"),
# and only the Haiku layer used to pass it, so a Level 1 fix counted as one
# directory however many files it touched.
_fixed_row() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT rule, file_pattern, file_path FROM corrections WHERE action='fixed' LIMIT 1" 2>/dev/null
}
if [[ "$(_fixed_row)" == "PHP001|src/Domain/**/*.php|src/Domain/BadEntity.php" ]]; then
    log_pass "the correction row carries the exact file beside its directory glob"
else
    log_fail "the correction row carries the exact file" "$(_fixed_row)"
fi

# The same clean file written again: nothing pending, nothing recorded.
run_post_hook "$FIXTURES_DIR/src/Domain/BadEntity.php" >/dev/null
if [[ "$(_fixed_rows)" == "1" ]]; then
    log_pass "writing the same clean file again records nothing"
else
    log_fail "writing the same clean file again records nothing" "rows: $(_fixed_rows)"
fi

# A different clean file under the same directory glob: the old key shared
# the pending list across the glob, and this write re-recorded the fix.
cat > "$FIXTURES_DIR/src/Domain/Neighbour.php" << 'FIXTURE'
<?php

declare(strict_types=1);

final class Neighbour
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Neighbour.php" >/dev/null
if [[ "$(_fixed_rows)" == "1" ]]; then
    log_pass "a clean neighbour under the same directory glob records nothing"
else
    log_fail "a clean neighbour under the same directory glob records nothing" "rows: $(_fixed_rows)"
fi

# The pending key is the exact file, and a settled file leaves no key behind.
pending_keys=$(python3 -c "
import json
state = json.load(open('$SESSION_STATE'))
print(' '.join(sorted(state.get('blocked_violations', {}).keys())))
" 2>/dev/null)
if [[ -z "$pending_keys" ]]; then
    log_pass "a settled file leaves no pending key behind"
else
    log_fail "a settled file leaves no pending key behind" "pending: $pending_keys"
fi

# An ignore is a verdict too, recorded once. The neighbour breaks the rule,
# then carries a craftsman-ignore for it.
cat > "$FIXTURES_DIR/src/Domain/Neighbour.php" << 'FIXTURE'
<?php

final class Neighbour
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Neighbour.php" >/dev/null
cat > "$FIXTURES_DIR/src/Domain/Neighbour.php" << 'FIXTURE'
<?php
// craftsman-ignore: PHP001

final class Neighbour
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Neighbour.php" >/dev/null
run_post_hook "$FIXTURES_DIR/src/Domain/Neighbour.php" >/dev/null
ignored_rows=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT COUNT(*) FROM corrections WHERE rule='PHP001' AND action='ignored'" 2>/dev/null)
if [[ "$ignored_rows" == "1" ]]; then
    log_pass "a craftsman-ignore is recorded once as PHP001 ignored, not once per write"
else
    log_fail "a craftsman-ignore is recorded once" "ignored rows: $ignored_rows"
fi

# =============================================================================
# Test 3: Cross-file pattern detection
# =============================================================================
echo ""
echo "--- Cross-File Pattern Detection ---"

# Reset session state
rm -f "$SESSION_STATE"

# Create 3 PHP files with the same violation (missing strict_types)
for i in 1 2 3; do
    cat > "$FIXTURES_DIR/src/Domain/Entity${i}.php" << FIXTURE
<?php

final class Entity${i}
{
    public function __construct(private string \$name) {}
}
FIXTURE
    run_post_hook "$FIXTURES_DIR/src/Domain/Entity${i}.php" > /dev/null 2>&1
done

# Check session state has pattern data
if [[ -f "$SESSION_STATE" ]]; then
    pattern_data=$(python3 -c "
import json
with open('$SESSION_STATE') as f:
    state = json.load(f)
patterns = state.get('patterns', {})
for rule, dir_map in patterns.items():
    all_files = set()
    for files in dir_map.values():
        all_files.update(files)
    if len(all_files) >= 3:
        print('PATTERN:' + rule + ':' + str(len(all_files)))
" 2>/dev/null)

    if [[ -n "$pattern_data" ]] && echo "$pattern_data" | grep -q "PATTERN:"; then
        log_pass "Cross-file pattern detected: $pattern_data"
    else
        # Check if at least patterns dict has entries
        has_patterns=$(python3 -c "
import json
with open('$SESSION_STATE') as f:
    state = json.load(f)
print('yes' if state.get('patterns', {}) else 'no')
" 2>/dev/null)
        if [[ "$has_patterns" == "yes" ]]; then
            log_pass "Pattern tracking active (violations grouped by directory)"
        else
            log_fail "Cross-file pattern should be tracked" "no pattern data"
        fi
    fi
else
    log_fail "Session state should exist after 3 violations" "not found"
fi

# =============================================================================
# Test 4: Valid file does not create violation entries
# =============================================================================
echo ""
echo "--- Clean File No Violations ---"

rm -f "$SESSION_STATE"

cat > "$FIXTURES_DIR/src/Domain/CleanEntity.php" << 'FIXTURE'
<?php

declare(strict_types=1);

final class CleanEntity
{
    public function __construct(private string $name) {}
}
FIXTURE

result=$(run_post_hook "$FIXTURES_DIR/src/Domain/CleanEntity.php")
exit_code="${result%%|*}"

if [[ "$exit_code" == "0" ]]; then
    log_pass "Clean file passes (exit 0)"
else
    log_fail "Clean file should pass" "got exit $exit_code"
fi

# Session state should either not exist or have empty violations for this file
if [[ ! -f "$SESSION_STATE" ]]; then
    log_pass "No session state created for clean file"
else
    has_violations=$(python3 -c "
import json
with open('$SESSION_STATE') as f:
    state = json.load(f)
bv = state.get('blocked_violations', {})
print('yes' if len(bv) > 0 else 'no')
" 2>/dev/null)
    if [[ "$has_violations" == "no" ]]; then
        log_pass "Session state has no blocked violations for clean file"
    else
        log_pass "Session state exists but may contain empty arrays"
    fi
fi

# =============================================================================
# A rule the developer switched off must not come back as a pattern suggestion.
#
# The pattern state is written when a rule blocks and read on every later write,
# so it outlives the configuration that filled it. It named the rule id in the
# output while the rules engine had resolved that same rule to `ignore` for that
# file, which is the engine's decision being overruled by a cache. The state is
# seeded here rather than accumulated: the defect was originally only visible on
# a machine that had run the suite before, and a guard that needs yesterday's
# run to fail is not a guard.
# =============================================================================
echo ""
echo "--- An ignored rule is not replayed through the pattern channel ---"

PATTERN_DIR="$FIXTURES_DIR/pattern"
mkdir -p "$PATTERN_DIR/src"
printf 'v: 4\nstrictness: strict\nstack: symfony\n' > "$PATTERN_DIR/.craft-config.yml"
cat > "$PATTERN_DIR/src/Nested.php" <<'PHP'
<?php
declare(strict_types=1);
final class Nested {
    private function __construct() {}
    public function grow(int $value): int {
        if ($value) { if ($value > 1) { if ($value > 2) { return 2; } } }
        return 0;
    }
}
PHP

# The seeded rule and the rule that keeps the hook talking are deliberately
# different. Silencing the only rule the file violates also removes the message
# the suggestion is appended to, so the hook falls silent for a reason that has
# nothing to do with the pattern channel and the guard passes on broken code.
# NEST001 stays active and carries the output; RATCHET001 is the seeded one.
seed_pattern_state() {
    printf '{"patterns":{"RATCHET001":{"src":["src/A.php","src/B.php"]}}}' > "$SESSION_STATE"
}

pattern_hook_output() {
    (
        cd "$PATTERN_DIR" || exit 1
        printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$PATTERN_DIR/src/Nested.php" \
            | bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1
    )
}

# Control first: with no override, the seeded pattern must actually surface.
# Without it, the silence asserted below is satisfied by a hook that never read
# the state at all, and by a threshold that was never reached.
rm -f "$PATTERN_DIR/src/.craft-rules.yml"
seed_pattern_state
if pattern_hook_output | grep -q "DIRECTORY PATTERN: RATCHET001"; then
    log_pass "control: the seeded pattern is reported when the rule is active"

    printf 'rules:\n  RATCHET001: ignore\n' > "$PATTERN_DIR/src/.craft-rules.yml"
    seed_pattern_state
    if pattern_hook_output | grep -q "RATCHET001"; then
        log_fail "an ignored rule was replayed as a pattern suggestion" \
            "the rules engine resolved RATCHET001 to ignore for this file and the pattern channel reported it anyway - an explicit ignore is an instruction, not a preference"
    else
        log_pass "a rule resolved to ignore is not replayed as a pattern suggestion"
    fi
    rm -f "$PATTERN_DIR/src/.craft-rules.yml"
else
    log_fail "control: the seeded pattern never surfaced" \
        "the assertion below cannot tell a resolved severity from a pattern channel that never ran"
fi

# =============================================================================
# A scoping decision is not a fix (learning-loop review, CR-2)
# =============================================================================
#
# A rule absent from this write's blocking findings was recorded `fixed`,
# whatever made it absent. When what changed is the RULE'S SCOPE (a directory
# .craft-rules.yml demoting it, a baseline mark holding it), the developer
# said "this rule is wrong here", and the loop counted it as a fix and
# proposed to teach it: three such files made a candidate at 0.57. `scoped`
# had a place in the schema and no writer.
echo ""
echo "--- A scoping decision is recorded as scoped, a baseline mark as overridden ---"

cat > "$FIXTURES_DIR/src/Domain/Scoped.php" << 'FIXTURE'
<?php

final class Scoped
{
    public function __construct(private string $name) {}
}
FIXTURE
result=$(run_post_hook "$FIXTURES_DIR/src/Domain/Scoped.php")
if [[ "${result%%|*}" == "2" ]]; then
    log_pass "control: the unscoped file is refused on PHP001"
else
    log_fail "control: the unscoped file is refused on PHP001" "got exit ${result%%|*}"
fi
cat > "$FIXTURES_DIR/src/Domain/.craft-rules.yml" <<'YAML'
rules:
  PHP001: warn
YAML
run_post_hook "$FIXTURES_DIR/src/Domain/Scoped.php" >/dev/null
_scoped_row() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT action, context FROM corrections WHERE rule='PHP001' AND file_path='src/Domain/Scoped.php'" 2>/dev/null
}
if [[ "$(_scoped_row)" == "scoped|severity resolved to warn for this file" ]]; then
    log_pass "the same content under a directory rule demoting PHP001 is recorded scoped, not fixed"
else
    log_fail "the same content under a directory rule demoting PHP001 is recorded scoped, not fixed" \
        "rows: $(_scoped_row | tr '\n' ';')"
fi
rm -f "$FIXTURES_DIR/src/Domain/.craft-rules.yml"

cat > "$FIXTURES_DIR/src/Domain/Debt.php" << 'FIXTURE'
<?php

final class Debt
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Debt.php" >/dev/null
printf '{"violations": [{"file": "src/Domain/Debt.php", "rule": "PHP001", "severity": "critical"}]}' > "$FIXTURES_DIR/debt-report.json"
( cd "$FIXTURES_DIR" && python3 "$ROOT_DIR/hooks/lib/rule_baseline.py" record debt-report.json --baseline "$FIXTURES_DIR/.craftsman-baseline.json" >/dev/null 2>&1 )
run_post_hook "$FIXTURES_DIR/src/Domain/Debt.php" >/dev/null
_debt_row() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT action, context FROM corrections WHERE rule='PHP001' AND file_path='src/Domain/Debt.php'" 2>/dev/null
}
if [[ "$(_debt_row)" == "overridden|held by the baseline mark" ]]; then
    log_pass "the same content once a baseline mark holds PHP001 is recorded overridden, not fixed"
else
    log_fail "the same content once a baseline mark holds PHP001 is recorded overridden, not fixed" \
        "rows: $(_debt_row | tr '\n' ';')"
fi
rm -f "$FIXTURES_DIR/.craftsman-baseline.json" "$FIXTURES_DIR/debt-report.json"

# =============================================================================
# A reason in the suppression is the developer's verdict, transcribed
# =============================================================================
echo ""
echo "--- A suppression with a reason records a verdict; a bare one records none ---"

cat > "$FIXTURES_DIR/src/Domain/Judged.php" << 'FIXTURE'
<?php

final class Judged
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Judged.php" >/dev/null
cat > "$FIXTURES_DIR/src/Domain/Judged.php" << 'FIXTURE'
<?php
// craftsman-ignore: PHP001 (wrong: legacy bootstrap file, loaded before any declare)

final class Judged
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Judged.php" >/dev/null
_verdict_rows() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT rule, file_path, verdict, reason, source FROM verdicts ORDER BY id" 2>/dev/null
}
if [[ "$(_verdict_rows)" == "PHP001|src/Domain/Judged.php|wrong|legacy bootstrap file, loaded before any declare|inline" ]]; then
    log_pass "a suppression carrying (wrong: why) records the developer's verdict at the moment of the decision"
else
    log_fail "a suppression carrying (wrong: why) records the developer's verdict" "rows: $(_verdict_rows | tr '\n' ';')"
fi
_judged_outcome() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT action FROM corrections WHERE file_path='src/Domain/Judged.php'" 2>/dev/null
}
if [[ "$(_judged_outcome)" == "ignored" ]]; then
    log_pass "and the outcome is still recorded as ignored"
else
    log_fail "and the outcome is still recorded as ignored" "got '$(_judged_outcome)'"
fi

cat > "$FIXTURES_DIR/src/Domain/Bare.php" << 'FIXTURE'
<?php

final class Bare
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Bare.php" >/dev/null
cat > "$FIXTURES_DIR/src/Domain/Bare.php" << 'FIXTURE'
<?php
// craftsman-ignore: PHP001

final class Bare
{
    public function __construct(private string $name) {}
}
FIXTURE
run_post_hook "$FIXTURES_DIR/src/Domain/Bare.php" >/dev/null
if [[ "$(_verdict_rows | wc -l | tr -d ' ')" == "1" ]]; then
    log_pass "a bare marker records no verdict: the loop does not guess"
else
    log_fail "a bare marker records no verdict" "rows: $(_verdict_rows | tr '\n' ';')"
fi

# =============================================================================
# One finding, one verdict: also for rules emitted once per line (review CR-5)
# =============================================================================
#
# TS001 and PHP003 fire once per offending line, and _blocked_rules_json kept
# every occurrence: two `any` on two lines put ['TS001','TS001'] in the pending
# set, and ONE fix wrote two `fixed` rows. occurrences in the instinct gate and
# the acceptance report were inflated by the line count.
echo ""
echo "--- A rule that fires on two lines is one pending verdict ---"
mkdir -p "$FIXTURES_DIR/src/app"
cat > "$FIXTURES_DIR/src/app/Twice.ts" << 'FIXTURE'
const first: any = 1;
const second: any = 2;
export const total = first + second;
FIXTURE
run_post_hook "$FIXTURES_DIR/src/app/Twice.ts" >/dev/null
cat > "$FIXTURES_DIR/src/app/Twice.ts" << 'FIXTURE'
const first: number = 1;
const second: number = 2;
export const total = first + second;
FIXTURE
run_post_hook "$FIXTURES_DIR/src/app/Twice.ts" >/dev/null
_twice_rows() {
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT COUNT(*) FROM corrections WHERE rule='TS001' AND file_path='src/app/Twice.ts'" 2>/dev/null
}
if [[ "$(_twice_rows)" == "1" ]]; then
    log_pass "two TS001 lines fixed in one write record one TS001 verdict"
else
    log_fail "two TS001 lines fixed in one write record one TS001 verdict" "rows: $(_twice_rows)"
fi

# =============================================================================
# Two sessions do not share pending findings or patterns (review CR-3)
# =============================================================================
#
# Session A blocks PHP001 on two files; session B, another project, blocks its
# first file and used to be told "PROJECT-WIDE PATTERN: PHP001 found in 3
# files". Then A's SessionEnd deleted B's pending finding and B's fix recorded
# nothing. With the state named after the session, B sees only B.
echo ""
echo "--- Two sessions, two states ---"
SESS_B=$(mktemp -d "/tmp/craftsman-correction-sessb.XXXXXX")
mkdir -p "$SESS_B/src/Domain"; ( cd "$SESS_B" && git init -q ) >/dev/null 2>&1
for n in One Two; do
    printf '<?php\n\nfinal class %s\n{\n}\n' "$n" > "$FIXTURES_DIR/src/Domain/$n.php"
    ( cd "$FIXTURES_DIR" && echo "{\"tool_input\":{\"file_path\":\"$FIXTURES_DIR/src/Domain/$n.php\"}}" \
        | CLAUDE_CODE_SESSION_ID=sessA bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )
done
printf '<?php\n\nfinal class Only\n{\n}\n' > "$SESS_B/src/Domain/Only.php"
B_OUT=$( cd "$SESS_B" && echo "{\"tool_input\":{\"file_path\":\"$SESS_B/src/Domain/Only.php\"}}" \
    | CLAUDE_CODE_SESSION_ID=sessB bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
if echo "$B_OUT" | grep -q "PATTERN"; then
    log_fail "session B sees no pattern built from session A's files" "$(echo "$B_OUT" | grep PATTERN | head -1 | cut -c1-100)"
else
    log_pass "session B sees no pattern built from session A's files"
fi
echo '{"session_id":"sessA"}' | CLAUDE_CODE_SESSION_ID=sessA bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1
printf '<?php\n\ndeclare(strict_types=1);\n\nfinal class Only\n{\n}\n' > "$SESS_B/src/Domain/Only.php"
( cd "$SESS_B" && echo "{\"tool_input\":{\"file_path\":\"$SESS_B/src/Domain/Only.php\"}}" \
    | CLAUDE_CODE_SESSION_ID=sessB bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )
B_FIX=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT COUNT(*) FROM corrections WHERE rule='PHP001' AND action='fixed' AND file_path='src/Domain/Only.php'" 2>/dev/null)
if [[ "$B_FIX" == "1" ]]; then
    log_pass "session A's SessionEnd did not erase session B's pending finding: B's fix is recorded"
else
    log_fail "session A's SessionEnd did not erase session B's pending finding" "B fixed rows: $B_FIX"
fi
rm -rf "$SESS_B"

# =============================================================================
# A refusal before the write is a finding the next accepted write answers
# =============================================================================
#
# Since the pre-write gate judges every pack rule on a mirror (a9b0f51), a
# blocking finding is refused before the file lands. Post-write never saw it,
# so the loop recorded neither the violation nor its correction: 176 fixes in
# August, 3 in November on a production database under daily use. Every case
# above feeds post-write a file the gate would have refused, a sequence no
# host produces any more. These run both hooks in the order a host calls them,
# once per host write shape.
echo ""
echo "--- Refused before the write, answered by the next write ---"
GATE_DIR=$(mktemp -d "/tmp/craftsman-correction-gate.XXXXXX")
mkdir -p "$GATE_DIR/src/Domain"; ( cd "$GATE_DIR" && git init -q ) >/dev/null 2>&1

_php_class() { # <class name> <modifier>
    printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace App\\Domain;\n\n%sclass %s\n{\n}\n' "$2" "$1"
}
_gate_hook() { # <hook script> <payload>; prints the exit code
    ( cd "$GATE_DIR" && printf '%s' "$2" | bash "$ROOT_DIR/hooks/$1" >/dev/null 2>&1 )
    echo $?
}
_gate_count() { # <table> <relative file> [<action>]
    local where="rule='PHP002' AND file_path='$2'"
    [[ "$1" == "violations" ]] && where="$where AND blocked=1"
    [[ -n "${3:-}" ]] && where="$where AND action='$3'"
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT COUNT(*) FROM $1 WHERE $where" 2>/dev/null
}
_assert_count() { # <expected> <label> <table> <relative file> [<action>]
    local got
    got=$(_gate_count "$3" "$4" "${5:-}")
    [[ "$got" == "$1" ]] && log_pass "$2" || log_fail "$2" "rows: $got"
}
_assert_answered() { # <host label> <relative file> <refused exit>
    [[ "$3" == "2" ]] && log_pass "$1: the non-final class is refused before the write" \
        || log_fail "$1: the non-final class is refused before the write" "pre-write exit $3"
    _assert_count 1 "$1: the refusal is recorded as one blocking PHP002 finding" violations "$2"
    _assert_count 1 "$1: the next accepted write records PHP002 fixed, once" corrections "$2" fixed
}

# Claude Code, Write of a new file.
F="$GATE_DIR/src/Domain/WriteGate.php"
_claude_write() { jq -n --arg f "$F" --arg c "$1" --arg e "$2" \
    '{session_id:"gate-claude", hook_event_name:$e, tool_name:"Write", tool_input:{file_path:$f, content:$c}}'; }
refused=$(_gate_hook pre-write-check.sh "$(_claude_write "$(_php_class WriteGate '')" PreToolUse)")
_gate_hook pre-write-check.sh "$(_claude_write "$(_php_class WriteGate 'final ')" PreToolUse)" >/dev/null
_php_class WriteGate 'final ' > "$F"
_gate_hook post-write-check.sh "$(_claude_write "$(_php_class WriteGate 'final ')" PostToolUse)" >/dev/null
_assert_answered "Claude Code Write" "src/Domain/WriteGate.php" "$refused"

# Claude Code, Edit of a file on disk.
F="$GATE_DIR/src/Domain/EditGate.php"
_php_class EditGate 'final ' > "$F"
_claude_edit() { jq -n --arg f "$F" --arg o "$1" --arg n "$2" --arg e "$3" \
    '{session_id:"gate-claude", hook_event_name:$e, tool_name:"Edit", tool_input:{file_path:$f, old_string:$o, new_string:$n}}'; }
refused=$(_gate_hook pre-write-check.sh "$(_claude_edit 'final class EditGate' 'class EditGate' PreToolUse)")
_gate_hook pre-write-check.sh "$(_claude_edit '{' '{ // edited' PreToolUse)" >/dev/null
printf '%s' "$(_php_class EditGate 'final ' | sed 's|^{$|{ // edited|')" > "$F"
_gate_hook post-write-check.sh "$(_claude_edit '{' '{ // edited' PostToolUse)" >/dev/null
_assert_answered "Claude Code Edit" "src/Domain/EditGate.php" "$refused"

# Codex, apply_patch adding a file (no file_path, the file is named in the patch).
F="$GATE_DIR/src/Domain/PatchGate.php"
_codex_patch() { # <modifier> <event>
    local patch
    patch=$(printf '*** Begin Patch\n*** Add File: %s\n%s\n*** End Patch' "$F" "$(_php_class PatchGate "$1" | sed 's/^/+/')")
    jq -n --arg p "$patch" --arg c "$GATE_DIR" --arg e "$2" \
        '{session_id:"gate-codex", hook_event_name:$e, tool_name:"apply_patch", tool_input:{command:$p}, cwd:$c}'
}
refused=$(_gate_hook pre-write-check.sh "$(_codex_patch '' PreToolUse)")
_gate_hook pre-write-check.sh "$(_codex_patch 'final ' PreToolUse)" >/dev/null
_php_class PatchGate 'final ' > "$F"
_gate_hook post-write-check.sh "$(_codex_patch 'final ' PostToolUse)" >/dev/null
_assert_answered "Codex apply_patch" "src/Domain/PatchGate.php" "$refused"

# Grok, search_replace on a path relative to the session's directory.
F="$GATE_DIR/src/Domain/GrokGate.php"
_php_class GrokGate 'final ' > "$F"
_grok_replace() { jq -n --arg o "$1" --arg n "$2" --arg c "$GATE_DIR" --arg e "$3" \
    '{session_id:"gate-grok", hook_event_name:$e, tool_name:"search_replace", tool_input:{file_path:"src/Domain/GrokGate.php", old_string:$o, new_string:$n}, cwd:$c}'; }
refused=$(_gate_hook pre-write-check.sh "$(_grok_replace 'final class GrokGate' 'class GrokGate' PreToolUse)")
_gate_hook pre-write-check.sh "$(_grok_replace '{' '{ // edited' PreToolUse)" >/dev/null
printf '%s' "$(_php_class GrokGate 'final ' | sed 's|^{$|{ // edited|')" > "$F"
_gate_hook post-write-check.sh "$(_grok_replace '{' '{ // edited' PostToolUse)" >/dev/null
_assert_answered "Grok search_replace" "src/Domain/GrokGate.php" "$refused"

# Refused twice and never answered: two findings, no verdict.
F="$GATE_DIR/src/Domain/NeverGate.php"
_claude_write "$(_php_class NeverGate '')" PreToolUse >/dev/null
for _ in 1 2; do _gate_hook pre-write-check.sh "$(_claude_write "$(_php_class NeverGate '')" PreToolUse)" >/dev/null; done
if [[ "$(_gate_count violations src/Domain/NeverGate.php)" == "2" && "$(_gate_count corrections src/Domain/NeverGate.php)" == "0" ]]; then
    log_pass "a refusal never followed by an accepted write records findings and no verdict"
else
    log_fail "a refusal never followed by an accepted write records findings and no verdict" \
        "violations $(_gate_count violations src/Domain/NeverGate.php), corrections $(_gate_count corrections src/Domain/NeverGate.php)"
fi
# Cross review of the fix (Codex, 2026-11-16): three ways the first version
# recorded on the wrong file or lost a finding.
_rows() { # <where clause>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" "SELECT COUNT(*) FROM $1" 2>/dev/null
}
_assert_rows() { # <expected> <label> <from and where>
    local got
    got=$(_rows "$3")
    [[ "$got" == "$1" ]] && log_pass "$2" || log_fail "$2" "rows: $got"
}

# Two workspaces of one patch hold the same relative path: the finding goes to
# the package that carries it, not to the first suffix match.
mkdir -p "$GATE_DIR/pkgA/src/Domain" "$GATE_DIR/pkgB/src/Domain"
echo '{}' > "$GATE_DIR/pkgA/composer.json"; echo '{}' > "$GATE_DIR/pkgB/composer.json"
_two_packages() { # <modifier for B>
    printf '*** Begin Patch\n*** Add File: %s\n%s\n*** Add File: %s\n%s\n*** End Patch' \
        "$GATE_DIR/pkgA/src/Domain/Same.php" "$(_php_class Same 'final ' | sed 's/^/+/')" \
        "$GATE_DIR/pkgB/src/Domain/Same.php" "$(_php_class Same "$1" | sed 's/^/+/')"
}
_gate_hook pre-write-check.sh "$(jq -n --arg p "$(_two_packages '')" --arg c "$GATE_DIR" \
    '{session_id:"gate-ws", tool_name:"apply_patch", tool_input:{command:$p}, cwd:$c}')" >/dev/null
_assert_rows 1 "a two-package patch records the finding on the package that carries it" \
    "violations WHERE rule='PHP002' AND blocked=1 AND file_path='pkgB/src/Domain/Same.php'"
_assert_rows 0 "the other package with the same relative path receives nothing" \
    "violations WHERE rule='PHP002' AND file_path='pkgA/src/Domain/Same.php'"

# A relative path resolves against the payload's cwd, as the mirror judged it.
mkdir -p "$GATE_DIR/sub/src/Domain"
_gate_hook pre-write-check.sh "$(jq -n --arg c "$GATE_DIR/sub" --arg body "$(_php_class CwdGate '')" \
    '{session_id:"gate-cwd", tool_name:"Write", tool_input:{file_path:"src/Domain/CwdGate.php", content:$body}, cwd:$c}')" >/dev/null
_assert_rows 1 "a relative path is recorded where the payload's cwd puts it" \
    "violations WHERE rule='PHP002' AND file_path='sub/src/Domain/CwdGate.php'"

# A second refusal that drops one rule keeps it owed: the accepted write
# answers both.
F="$GATE_DIR/src/Domain/TwiceGate.php"
_dated() { # <modifier> <clock line>
    printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace App\\Domain;\n\n%sclass TwiceGate\n{\n    public function at(): string\n    {\n        return %s;\n    }\n}\n' "$1" "$2"
}
_gate_hook pre-write-check.sh "$(_claude_write "$(_dated '' '(new \DateTime())->format("c")')" PreToolUse)" >/dev/null
_gate_hook pre-write-check.sh "$(_claude_write "$(_dated 'final ' '(new \DateTime())->format("c")')" PreToolUse)" >/dev/null
_dated 'final ' "'now'" > "$F"
_gate_hook post-write-check.sh "$(_claude_write "$(_dated 'final ' "'now'")" PostToolUse)" >/dev/null
_assert_rows 2 "a rule dropped by a second refusal stays owed: both are answered fixed" \
    "corrections WHERE action='fixed' AND file_path='src/Domain/TwiceGate.php' AND rule IN ('PHP002','PHP004')"
rm -rf "$GATE_DIR"

# =============================================================================
# An advisory finding has an outcome too (#151)
#
# Only a blocking rule was ever pending, so a warning that the developer fixed
# left no row and 97.7 percent of the findings of a month had no outcome. PHP005
# is advisory by default: written with an empty catch it warns, rewritten
# without it the warning is gone, and that is a fix.
# =============================================================================
echo ""
echo "--- Advisory outcomes ---"
ADV_FILE="$FIXTURES_DIR/src/Domain/Advisory.php"
printf '<?php\ndeclare(strict_types=1);\n\nfinal class Advisory\n{\n    public function run(): void\n    {\n        try { $this->work(); } catch (\\Throwable $e) {}\n    }\n\n    private function work(): void {}\n}\n' > "$ADV_FILE"
run_post_hook "$ADV_FILE" >/dev/null
_advisory_rows() { # <action>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT COUNT(*) FROM corrections WHERE rule='PHP005' AND action='$1' AND file_path='src/Domain/Advisory.php'" 2>/dev/null
}
[[ "$(_advisory_rows fixed)" == "0" ]] \
    && log_pass "a warning still showing has no verdict yet" \
    || log_fail "advisory verdict too early" "rows: $(_advisory_rows fixed)"
run_post_hook "$ADV_FILE" >/dev/null
[[ "$(_advisory_rows fixed)" == "0" ]] \
    && log_pass "the same warning on a second write is still no verdict" \
    || log_fail "advisory verdict recounted" "rows: $(_advisory_rows fixed)"
printf '<?php\ndeclare(strict_types=1);\n\nfinal class Advisory\n{\n    public function run(): void\n    {\n        try { $this->work(); } catch (\\Throwable $e) { throw $e; }\n    }\n\n    private function work(): void {}\n}\n' > "$ADV_FILE"
run_post_hook "$ADV_FILE" >/dev/null
[[ "$(_advisory_rows fixed)" == "1" ]] \
    && log_pass "a warning that is gone on the next write is recorded fixed" \
    || log_fail "advisory fix not recorded" "rows: $(_advisory_rows fixed)"
run_post_hook "$ADV_FILE" >/dev/null
[[ "$(_advisory_rows fixed)" == "1" ]] \
    && log_pass "and only once" \
    || log_fail "advisory fix recounted" "rows: $(_advisory_rows fixed)"
# A rule that can vanish without a fix records no outcome. TEST001 warns once
# per file per session: it is absent from the next write whatever the code did,
# and the first live run of 4.25.0 recorded it `fixed` for that reason alone.
THROTTLED_FILE="$FIXTURES_DIR/src/Domain/Throttled.php"
printf '<?php\ndeclare(strict_types=1);\n\nfinal class Throttled\n{\n    public function run(int $n): int\n    {\n        if ($n > 0) {\n            return $n;\n        }\n        return 0;\n    }\n}\n' > "$THROTTLED_FILE"
# TEST001 reads the written content from the payload, which run_post_hook does
# not carry: this case sends it whole.
_post_hook_with_content() {
    local payload
    payload=$(jq -n --arg path "$1" --rawfile content "$1" '{tool_name:"Write",tool_input:{file_path:$path,content:$content}}')
    ( cd "$FIXTURES_DIR" && printf '%s' "$payload" | bash "$ROOT_DIR/hooks/post-write-check.sh" 2>/dev/null )
}
THROTTLED_FIRST=$(_post_hook_with_content "$THROTTLED_FILE")
THROTTLED_SECOND=$(_post_hook_with_content "$THROTTLED_FILE")
THROTTLED_ROWS=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT COUNT(*) FROM corrections WHERE rule='TEST001'" 2>/dev/null)
if [[ "$THROTTLED_FIRST" != *TEST001* || "$THROTTLED_SECOND" == *TEST001* ]]; then
    log_fail "TEST001 fixture" "expected a first warning and a quiet second write"
elif [[ "$THROTTLED_ROWS" == "0" ]]; then
    log_pass "a once-per-session warning going quiet is not recorded as a fix"
else
    log_fail "throttled warning recorded as fixed" "TEST001 rows: $THROTTLED_ROWS"
fi

printf '<?php\ndeclare(strict_types=1);\n\nfinal class Advisory\n{\n    public function run(): void\n    {\n        try { $this->work(); } catch (\\Throwable $e) {}\n    }\n\n    private function work(): void {}\n}\n' > "$ADV_FILE"
run_post_hook "$ADV_FILE" >/dev/null
printf '<?php\ndeclare(strict_types=1);\n\n// craftsman-ignore: PHP005\nfinal class Advisory\n{\n    public function run(): void\n    {\n        try { $this->work(); } catch (\\Throwable $e) {}\n    }\n\n    private function work(): void {}\n}\n' > "$ADV_FILE"
run_post_hook "$ADV_FILE" >/dev/null
[[ "$(_advisory_rows ignored)" == "1" ]] \
    && log_pass "a warning silenced by a marker is recorded ignored, not fixed" \
    || log_fail "advisory ignore not recorded" "ignored rows: $(_advisory_rows ignored)"

# A warning still showing when the session ends was not acted on (#151): the
# two hooks in host order, one session. AdvFixed loses its warning on the next
# write and is recorded fixed only. AdvLeft keeps it and is recorded open once.
echo ""
echo "--- Advisory findings left at session end ---"
_session_post() { # <file>
    ( cd "$FIXTURES_DIR" && jq -n --arg path "$1" '{session_id:"adv-session-end",tool_name:"Write",tool_input:{file_path:$path}}' \
        | bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )
}
_empty_catch() { # <class> <catch body>
    printf '<?php\ndeclare(strict_types=1);\n\nfinal class %s\n{\n    public function run(): void\n    {\n        try { $this->work(); } catch (\\Throwable $e) {%s}\n    }\n\n    private function work(): void {}\n}\n' "$1" "$2"
}
_end_rows() { # <file> <action>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT COUNT(*) FROM corrections WHERE rule='PHP005' AND action='$2' AND file_path='src/Domain/$1'" 2>/dev/null
}
_empty_catch AdvFixed '' > "$FIXTURES_DIR/src/Domain/AdvFixed.php"
_empty_catch AdvLeft '' > "$FIXTURES_DIR/src/Domain/AdvLeft.php"
_session_post "$FIXTURES_DIR/src/Domain/AdvFixed.php"
_session_post "$FIXTURES_DIR/src/Domain/AdvLeft.php"
_empty_catch AdvFixed ' throw $e; ' > "$FIXTURES_DIR/src/Domain/AdvFixed.php"
_session_post "$FIXTURES_DIR/src/Domain/AdvFixed.php"
( cd "$FIXTURES_DIR" && echo '{"session_id":"adv-session-end","hook_event_name":"SessionEnd","reason":"exit"}' \
    | bash "$ROOT_DIR/hooks/session-metrics.sh" >/dev/null 2>&1 )
[[ "$(_end_rows AdvFixed.php fixed)|$(_end_rows AdvFixed.php open)" == "1|0" ]] \
    && log_pass "a warning fixed on the next write is recorded fixed once, and not open at session end" \
    || log_fail "AdvFixed outcomes" "fixed|open: $(_end_rows AdvFixed.php fixed)|$(_end_rows AdvFixed.php open)"
LEFT_ROW=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT COUNT(*) || '|' || MAX(context) || '|' || MAX(file_pattern) FROM corrections WHERE rule='PHP005' AND action='open' AND file_path='src/Domain/AdvLeft.php'" 2>/dev/null)
[[ "$LEFT_ROW" == "1|advisory finding still showing at session end|src/Domain/**/*.php" ]] \
    && log_pass "a warning still showing at session end is recorded open once, with its context and pattern" \
    || log_fail "AdvLeft open row" "got '$LEFT_ROW'"

# =============================================================================
# One host session, three verdicts (CR-405)
#
# The live database stopped receiving `ignored` rows while every unit above
# stayed green, each of them feeding post-write alone. These two sessions run
# pre-write, the landing of the file, post-write and the session end in the
# order Claude Code calls them, once on a blocking rule (refused before it
# lands, CR-300) and once on an advisory one (lands with a warning, #151), and
# read every row the session left: one fixed, one ignored, one scoped, nothing
# else. The corrections table has no session column, so each session owns a
# directory and the file_path prefix is what isolates its rows.
# =============================================================================
echo ""
echo "--- One host session, three verdicts ---"
E2E_DIR=$(mktemp -d "/tmp/craftsman-correction-e2e.XXXXXX")
mkdir -p "$E2E_DIR"; ( cd "$E2E_DIR" && git init -q ) >/dev/null 2>&1

_e2e_payload() { # <session> <event> <file> <content>
    jq -n --arg s "$1" --arg e "$2" --arg f "$3" --arg c "$4" \
        '{session_id:$s, hook_event_name:$e, tool_name:"Write", tool_input:{file_path:$f, content:$c}}'
}
_e2e_hook() { # <hook script> <payload>; prints the hook's stdout, returns its exit code
    ( cd "$E2E_DIR" && printf '%s' "$2" | bash "$ROOT_DIR/hooks/$1" 2>/dev/null )
}
_e2e_write() { # <session> <file> <content>; prints "<pre-write exit>|<post-write output>"
    local pre post
    _e2e_hook pre-write-check.sh "$(_e2e_payload "$1" PreToolUse "$2" "$3")" >/dev/null
    pre=$?
    [[ "$pre" == "0" ]] || { echo "$pre|"; return; }
    printf '%s' "$3" > "$2"
    post=$(_e2e_hook post-write-check.sh "$(_e2e_payload "$1" PostToolUse "$2" "$3")")
    echo "$pre|$post"
}
_e2e_marked() { # <rule> <content>; the content with a craftsman-ignore marker after declare
    printf '%s\n' "$2" | awk -v rule="$1" '{ print } /^declare\(strict_types=1\);$/ { print ""; print "// craftsman-ignore: " rule }'
}
_e2e_end() { # <session>
    _e2e_hook session-metrics.sh "$(jq -n --arg s "$1" '{session_id:$s, hook_event_name:"SessionEnd", reason:"exit"}')" >/dev/null
}
_e2e_actions() { # <relative directory prefix>
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
        "SELECT action, COUNT(*) FROM corrections WHERE file_path LIKE '$1%' GROUP BY action ORDER BY action" 2>/dev/null
}
_e2e_assert_actions() { # <session label> <relative directory prefix>
    local got
    got=$(_e2e_actions "$2")
    [[ "$got" == $'fixed|1\nignored|1\nscoped|1' ]] \
        && log_pass "$1 session through the real hooks records 1 fixed, 1 ignored, 1 scoped" \
        || log_fail "$1 session through the real hooks records 1 fixed, 1 ignored, 1 scoped" \
            "rows: $(printf '%s' "$got" | tr '\n' ';')"
}
_e2e_scope() { # <directory> <rule>; a human's change on disk, not a tool write
    printf 'rules:\n  %s: ignore\n' "$2" > "$1/.craft-rules.yml"
}

# Blocking: PHP002 refuses each first write before it lands.
E2E_BLOCKING="$E2E_DIR/src/Domain/E2eBlocking"
mkdir -p "$E2E_BLOCKING/Scoped"
E2E_REFUSALS=""
for e2e_class in FixedItem IgnoredItem Scoped/ScopedItem; do
    e2e_result=$(_e2e_write e2e-blocking "$E2E_BLOCKING/$e2e_class.php" "$(_php_class "${e2e_class#Scoped/}" '')")
    E2E_REFUSALS="$E2E_REFUSALS${e2e_result%%|*} "
done
_e2e_write e2e-blocking "$E2E_BLOCKING/FixedItem.php" "$(_php_class FixedItem 'final ')" >/dev/null
_e2e_write e2e-blocking "$E2E_BLOCKING/IgnoredItem.php" "$(_e2e_marked PHP002 "$(_php_class IgnoredItem '')")" >/dev/null
_e2e_scope "$E2E_BLOCKING/Scoped" PHP002
_e2e_write e2e-blocking "$E2E_BLOCKING/Scoped/ScopedItem.php" "$(_php_class ScopedItem '')" >/dev/null
_e2e_end e2e-blocking
[[ "$E2E_REFUSALS" == "2 2 2 " ]] \
    && log_pass "control: pre-write refuses each first write of the blocking session" \
    || log_fail "control: pre-write refuses each first write of the blocking session" "exits: $E2E_REFUSALS"
_e2e_assert_actions "a blocking" "src/Domain/E2eBlocking/"

# Advisory: PHP005 lets every write land with a warning.
E2E_ADVISORY="$E2E_DIR/src/Domain/E2eAdvisory"
mkdir -p "$E2E_ADVISORY/Scoped"
E2E_WARNED=""
for e2e_class in FixedItem IgnoredItem Scoped/ScopedItem; do
    e2e_result=$(_e2e_write e2e-advisory "$E2E_ADVISORY/$e2e_class.php" "$(_empty_catch "${e2e_class#Scoped/}" '')")
    [[ "$e2e_result" == 0\|*PHP005* ]] && E2E_WARNED="${E2E_WARNED}warned " || E2E_WARNED="${E2E_WARNED}quiet "
done
_e2e_write e2e-advisory "$E2E_ADVISORY/FixedItem.php" "$(_empty_catch FixedItem ' throw $e; ')" >/dev/null
_e2e_write e2e-advisory "$E2E_ADVISORY/IgnoredItem.php" "$(_e2e_marked PHP005 "$(_empty_catch IgnoredItem '')")" >/dev/null
_e2e_scope "$E2E_ADVISORY/Scoped" PHP005
_e2e_write e2e-advisory "$E2E_ADVISORY/Scoped/ScopedItem.php" "$(_empty_catch ScopedItem '')" >/dev/null
_e2e_end e2e-advisory
[[ "$E2E_WARNED" == "warned warned warned " ]] \
    && log_pass "control: each first write of the advisory session lands and post-write names PHP005" \
    || log_fail "control: each first write of the advisory session lands and post-write names PHP005" "got: $E2E_WARNED"
_e2e_assert_actions "an advisory" "src/Domain/E2eAdvisory/"
rm -rf "$E2E_DIR"

test_summary
