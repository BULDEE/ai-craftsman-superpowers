#!/usr/bin/env bash
# =============================================================================
# TEST001: new logic written while no test was touched (CR-350, CG-6)
# Logic with no test that fails when it breaks is the commonest silent
# regression. The warning reaches the model at the write, while it still
# works, once per file per session, and never blocks: a refactor under
# existing coverage is a legitimate case, so the rule informs.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-untested.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
export CLAUDE_PLUGIN_OPTION_strictness=strict
mkdir -p "$HOME/.claude" "$WORK/p/src" "$WORK/p/tests"
( command git -C "$WORK/p" init -q ) >/dev/null 2>&1

SOURCE='<?php
declare(strict_types=1);
final class Price
{
    private function __construct(private readonly int $cents) {}
    public static function create(int $cents): self
    {
        if ($cents < 0) {
            throw new \InvalidArgumentException("negative");
        }
        return new self($cents);
    }
}
'
printf '%s' "$SOURCE" > "$WORK/p/src/Price.php"
printf '%s' "$SOURCE" > "$WORK/p/src/Cart.php"
printf '%s' "$SOURCE" > "$WORK/p/src/Tax.php"
printf '%s' "$SOURCE" > "$WORK/p/src/Fee.php"
printf '<?php\ndeclare(strict_types=1);\nfinal class PriceTest {}\n' > "$WORK/p/tests/PriceTest.php"

edit() { # <session> <file> <old> <new>
    jq -n --arg s "$1" --arg f "$WORK/p/$2" --arg o "$3" --arg n "$4" \
        '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $f, old_string: $o, new_string: $n}}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

echo ""
echo "=== New logic with no test touched gets one advisory ==="

OUT=$(edit s1 src/Price.php 'return new self($cents);' 'if ($cents > 100000) { return new self(100000); }
        return new self($cents);')
if [[ "$OUT" == *"TEST001"* ]]; then
    log_pass "an edit that adds a branch, no test touched this session, is flagged"
else
    log_fail "new branch without a test" "no TEST001 in: $(printf '%s' "$OUT" | head -3)"
fi

OUT=$(edit s1 src/Fee.php 'return new self($cents);' 'return new self($cents + 1);')
if [[ "$OUT" != *"TEST001"* ]]; then
    log_pass "an edit that adds no branch is not flagged"
else
    log_fail "no new branch" "TEST001 on a constant change"
fi

OUT=$(edit s1 src/Price.php 'return new self(100000);' 'if ($cents === 7) { return new self(7); }
        return new self(100000);')
if [[ "$OUT" != *"TEST001"* ]]; then
    log_pass "the same file is flagged once per session"
else
    log_fail "once per file" "TEST001 a second time on src/Price.php"
fi

OUT=$(edit s3 tests/PriceTest.php 'final class PriceTest {}' 'final class PriceTest { public function testCaps(): void { foreach ([1] as $n) {} } }')
if [[ "$OUT" != *"TEST001"* ]]; then
    log_pass "logic written in a test file is not flagged"
else
    log_fail "test file" "TEST001 on tests/PriceTest.php"
fi

echo ""
echo "=== A test touched this session silences it ==="

edit s1 tests/PriceTest.php 'final class PriceTest {}' 'final class PriceTest { public function testCaps(): void { if (true) {} } }' >/dev/null
OUT=$(edit s1 src/Cart.php 'return new self($cents);' 'if ($cents > 5) { return new self(5); }
        return new self($cents);')
if [[ "$OUT" != *"TEST001"* ]]; then
    log_pass "once a test file was written this session, new logic is not flagged"
else
    log_fail "test touched" "TEST001 after tests/PriceTest.php was written"
fi

echo ""
echo "=== The rules engine owns the severity ==="

if grep -A3 'id: TEST001' "$ROOT_DIR/rules/core.yml" | grep -q 'default_severity: warn'; then
    log_pass "TEST001 is declared warn in rules/core.yml"
else
    log_fail "TEST001 manifest" "no warn default in rules/core.yml"
fi

printf 'rules:\n  TEST001: ignore\n' > "$WORK/p/.craft-config.yml"
OUT=$(edit s2 src/Tax.php 'return new self($cents);' 'if ($cents > 5) { return new self(5); }
        return new self($cents);')
if [[ "$OUT" != *"TEST001"* ]]; then
    log_pass "a project that ignores TEST001 does not see it"
else
    log_fail "TEST001 ignore" "still emitted under ignore"
fi

test_summary
