#!/usr/bin/env bash
# =============================================================================
# An advisory finding is said once per file and rule in a session (CR-471)
# post-write-check.sh sent every non-blocking finding to the model on every
# write of the file, for as long as it stood: one finding was said 4.7 times
# per session on average. It is now said on the first write that raises it,
# and again only when the file holds more findings of that rule (news), after
# a compaction (the model forgot it), or in another session. A blocking
# finding is said on every write, and every finding is still recorded.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-advisory-once.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
mkdir -p "$HOME/.claude" "$WORK/p/src" "$CLAUDE_PLUGIN_DATA"
( command git -C "$WORK/p" init -q ) >/dev/null 2>&1

# invoice <class keyword> <methods> - a PHP file clean but for PARAM001, once
# per method with four parameters. "final class" keeps PHP002 quiet, "class"
# raises it at block.
invoice() {
    local methods="" index
    for (( index = 1; index <= $2; index++ )); do
        methods="${methods}    public function total${index}(int \$first, int \$second, int \$third, int \$fourth): int
    {
        return \$first + \$second + \$third + \$fourth + \$this->cents;
    }
"
    done
    cat > "$WORK/p/src/$3" <<PHP
<?php
declare(strict_types=1);
$1 ${3%.php}
{
    private function __construct(private readonly int \$cents) {}
    public static function create(int \$cents): self
    {
        return new self(\$cents);
    }
${methods}}
PHP
}

post_write() { # <session> <file under src/> - stdout and stderr together
    jq -n --arg s "$1" --arg f "$WORK/p/src/$2" \
        '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f}}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

compact_hook() { # <session>
    jq -n --arg s "$1" '{session_id: $s, hook_event_name: "PreCompact", trigger: "auto"}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/pre-compact-save.sh" >/dev/null 2>&1 )
}

param_rows() {
    sqlite3 "$CLAUDE_PLUGIN_DATA/metrics.db" "SELECT COUNT(*) FROM violations WHERE rule = 'PARAM001';" 2>/dev/null || echo 0
}

EXPECTED_ROWS=0
said() { # <case> <output> - the PARAM001 line reached the message
    if [[ "$2" == *"WARNINGS:"*"PARAM001: line"* ]]; then
        log_pass "$1: PARAM001 is said"
    else
        log_fail "$1: PARAM001 is said" "$(printf '%s' "$2" | head -c 400)"
    fi
}
stays_silent() { # <case> <output> - nothing at all reached the message
    if [[ -z "$2" ]]; then
        log_pass "$1: no WARNINGS block, nothing printed"
    else
        log_fail "$1: no WARNINGS block" "$(printf '%s' "$2" | head -c 400)"
    fi
}

echo ""
echo "=== One file, one session ==="

invoice "final class" 1 Invoice.php
said "first write" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
stays_silent "second write, file unchanged" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
stays_silent "third write, file unchanged" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))

invoice "final class" 2 Invoice.php
OUT=$(post_write s1 Invoice.php)
EXPECTED_ROWS=$(( EXPECTED_ROWS + 2 ))
said "a write that adds one more PARAM001" "$OUT"
if [[ "$OUT" == *"total1()"* && "$OUT" == *"total2()"* ]]; then
    log_pass "the news is said with every line of the rule on the file"
else
    log_fail "news carries every line" "$(printf '%s' "$OUT" | head -c 400)"
fi
stays_silent "the same two findings again" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 2 ))

invoice "final class" 1 Invoice.php
stays_silent "one finding fixed, one left" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))

echo ""
echo "=== Another file, another session, a compaction ==="

invoice "final class" 1 Order.php
said "a second file with the same rule" "$(post_write s1 Order.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
said "the same file under another session id" "$(post_write s2 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))

compact_hook s1
said "after the PreCompact hook ran for the session" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
stays_silent "the write after that one" "$(post_write s1 Invoice.php)"
EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))

# Correction detection reads what the last write recorded: a withheld finding
# is still pending in the session state, and was never taken for a fix.
ADVISORY=$(jq -r '.advisory_violations // {} | to_entries[] | select(.key | endswith("/Invoice.php")) | .value[]' \
    "$CLAUDE_PLUGIN_DATA/session-state-s1.json" 2>/dev/null)
FIXED=$(sqlite3 "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT COUNT(*) FROM corrections WHERE rule = 'PARAM001' AND action = 'fixed';" 2>/dev/null || echo error)
if [[ "$ADVISORY" == "PARAM001" && "$FIXED" == "0" ]]; then
    log_pass "after a withheld write the session state still holds PARAM001, and no fix was recorded"
else
    log_fail "withheld finding recorded" "advisory_violations for Invoice.php: '${ADVISORY}', fixed corrections: ${FIXED}"
fi

echo ""
echo "=== A blocking finding is said on every write ==="

invoice "class" 1 Invoice.php
for attempt in 1 2 3; do
    OUT=$(post_write s1 Invoice.php)
    EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
    if [[ "$OUT" == *"BLOCKED"*"PHP002"* ]]; then
        log_pass "blocking write ${attempt}: PHP002 is said"
    else
        log_fail "blocking write ${attempt}: PHP002 is said" "$(printf '%s' "$OUT" | head -c 400)"
    fi
done

echo ""
echo "=== No session id: said on every write, as before ==="

invoice "final class" 1 Ledger.php
for attempt in 1 2; do
    OUT=$(jq -n --arg f "$WORK/p/src/Ledger.php" \
        '{hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f}}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))
    EXPECTED_ROWS=$(( EXPECTED_ROWS + 1 ))
    said "write ${attempt} with no session id" "$OUT"
done

echo ""
echo "=== Recording does not change ==="

ROWS=$(param_rows)
if [[ "$ROWS" == "$EXPECTED_ROWS" ]]; then
    log_pass "the metrics database holds one PARAM001 row per finding and per write (${ROWS}), withheld or not"
else
    log_fail "one row per finding and per write" "expected ${EXPECTED_ROWS}, found ${ROWS}"
fi

echo ""
echo "=== session_state.py take-advisory-news ==="

STATE="$WORK/data/unit-state.json"
FIRST=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-advisory-news "$STATE" /a.php PARAM001=1 LOC001=2 | tr '\n' ' ')
SECOND=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-advisory-news "$STATE" /a.php PARAM001=1 LOC001=3 | tr '\n' ' ')
THIRD=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-advisory-news "$STATE" /b.php PARAM001=1 | tr '\n' ' ')
if [[ "$FIRST" == "PARAM001 LOC001 " && "$SECOND" == "LOC001 " && "$THIRD" == "PARAM001 " ]]; then
    log_pass "take-advisory-news prints what is news per file and records it as said"
else
    log_fail "take-advisory-news" "first '$FIRST' second '$SECOND' third '$THIRD'"
fi
python3 "$ROOT_DIR/hooks/lib/session_state.py" pre-compact "$STATE" >/dev/null
if ! jq -e '.advisory_said' "$STATE" >/dev/null 2>&1; then
    log_pass "pre-compact forgets what was said"
else
    log_fail "pre-compact forgets what was said" "$(cat "$STATE")"
fi

test_summary
