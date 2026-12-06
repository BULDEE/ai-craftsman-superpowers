#!/usr/bin/env bash
# =============================================================================
# REUSE001: a write declares a function the project already holds (CR-358)
# The patterns come from the real packs (reuse_map_test.py); here the hook is
# fed Write and Edit payloads in a throwaway repository, and the warning must
# name the existing declaration, stay advisory, and answer to the rules engine.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo ""
echo "=== Symbol patterns, grep agreement and normalization ==="
if python3 "$SCRIPT_DIR/reuse_map_test.py" >/dev/null 2>&1; then
    log_pass "reuse_map_test.py: every fixture extracts exactly its names, grep agrees"
else
    log_fail "reuse_map_test.py" "$(python3 "$SCRIPT_DIR/reuse_map_test.py" 2>&1 | tail -5)"
fi

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-reuse.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
export CLAUDE_PLUGIN_OPTION_strictness=strict
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME/.claude" "$WORK/p/src" "$WORK/nogit/src"
git -C "$WORK/p" init -q
git -C "$WORK/p" config user.email test@example.com
git -C "$WORK/p" config user.name test

printf '<?php\n\ndeclare(strict_types=1);\n\nfunction format_money(int $cents): string\n{\n    return (string) $cents;\n}\n' > "$WORK/p/src/money.php"
printf '#!/usr/bin/env bash\nset -u\n\nhelper() {\n    :\n}\n' > "$WORK/p/src/util.sh"
printf '#!/usr/bin/env bash\nset -u\n\nhelper() {\n    :\n}\n' > "$WORK/p/src/other.sh"
printf 'def slugify_title(title: str) -> str:\n    return title.lower()\n' > "$WORK/p/src/text.py"
printf 'package money\n\nfunc ParseAmount(text string) int {\n\treturn len(text)\n}\n' > "$WORK/p/src/amount.go"
printf 'pub fn round_cents(cents: i64) -> i64 {\n    cents\n}\n' > "$WORK/p/src/cents.rs"
mkdir -p "$WORK/p/src/cmd"
printf 'package main\n\nfunc main() {\n}\n' > "$WORK/p/src/cmd/main.go"
printf 'package money\n\nimport "testing"\n\nfunc init() {\n}\n\nfunc TestParse(t *testing.T) {\n}\n\nfunc Testdata() string {\n\treturn ""\n}\n' > "$WORK/p/src/parse_test.go"
printf 'fn main() {\n}\n\nfn parse_flags() {\n}\n' > "$WORK/p/src/main.rs"
printf 'def main() -> None:\n    pass\n\n\ndef test_slug() -> None:\n    pass\n\n\ndef read_input() -> str:\n    return ""\n' > "$WORK/p/src/cli.py"
printf '#!/usr/bin/env bash\nset -u\n\nmain() {\n    :\n}\n\nmain "$@"\n' > "$WORK/p/src/run.sh"
git -C "$WORK/p" add src
git -C "$WORK/p" commit -qm init

write_file() { # <root> <relative path> <content>
    printf '%s' "$3" > "$1/$2"
    jq -n --arg f "$1/$2" --arg c "$3" \
        '{session_id: "reuse", hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f, content: $c}}' \
        | ( cd "$1" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

PRICE='export function formatMoney(cents: number): string {
  return `${cents / 100}`;
}
'

echo ""
echo "=== A new function whose name the project already holds is told so ==="

OUT=$(write_file "$WORK/p" src/Price.ts "$PRICE"); CODE=$?
if [[ "$OUT" == *"REUSE001"* && "$OUT" == *"formatMoney"* && "$OUT" == *"src/money.php:5"* && $CODE -eq 0 ]]; then
    log_pass "formatMoney in src/Price.ts names format_money at src/money.php:5, exit 0"
else
    log_fail "duplicate across languages" "exit $CODE, output: $(printf '%s' "$OUT" | head -5)"
fi

# The pre-check reads `\t` as a tab only once the library substituted it: a
# declaration indented by a tab alone reaches Python through that path or not.
OUT=$(write_file "$WORK/p" src/tabbed.sh "$(printf '#!/usr/bin/env bash\nset -u\n\nif true; then\n\tformat_money() {\n\t\t:\n\t}\nfi\n')")
if [[ "$OUT" == *"REUSE001"* && "$OUT" == *"src/money.php:5"* ]]; then
    log_pass "a tab-indented shell declaration passes the grep pre-check"
else
    log_fail "tab in the pre-check" "no REUSE001 for a tab-indented format_money: $(printf '%s' "$OUT" | head -3)"
fi

OUT=$(write_file "$WORK/p" src/Currency.ts 'export function formatCurrency(cents: number): string {
  return `${cents}`;
}
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a name the project does not hold is not flagged"
else
    log_fail "distinct name" "REUSE001 on formatCurrency"
fi

OUT=$(write_file "$WORK/p" src/twice.ts 'export function uniqueTwice(): number {
  return 1;
}
export function uniqueTwice(): number {
  return 2;
}
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a file repeating its own function is not compared with itself"
else
    log_fail "same file" "REUSE001 on a name only src/twice.ts declares"
fi

echo ""
echo "=== Python, Go and Rust are mapped (CR-396) ==="

reuse_fires() { # <relative path> <content> <expected location> <label>
    local out
    out=$(write_file "$WORK/p" "$1" "$2")
    if [[ "$out" == *"REUSE001"* && "$out" == *"$3"* ]]; then
        log_pass "$4"
    else
        log_fail "$4" "no REUSE001 naming $3: $(printf '%s' "$out" | head -3)"
    fi
}

reuse_fires src/slug.py 'async def slugify_title(title: str) -> str:
    return title.lower()
' src/text.py:1 "a Python def named like an existing one names src/text.py:1"
reuse_fires src/parse.go 'package money

func ParseAmount(text string) int {
	return 0
}
' src/amount.go:3 "a Go func named like an existing one names src/amount.go:3"
reuse_fires src/round.rs 'pub(crate) fn round_cents(cents: i64) -> i64 {
    cents
}
' src/cents.rs:1 "a Rust fn named like an existing one names src/cents.rs:1"
reuse_fires src/Round.ts 'export function roundCents(cents: number): number {
  return cents;
}
' src/cents.rs:1 "a TypeScript function named like a Rust one names src/cents.rs:1"

OUT=$(write_file "$WORK/p" src/methods.py 'class Slug:
    def slugify_title(self, title: str) -> str:
        return title
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a Python method named like an existing function is not flagged"
else
    log_fail "python method" "REUSE001 on a method: $(printf '%s' "$OUT" | head -3)"
fi

OUT=$(write_file "$WORK/p" src/receiver.go 'package money

type Ledger struct{}

func (l Ledger) ParseAmount(text string) int {
	return 0
}
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a Go method with a receiver is not flagged"
else
    log_fail "go method" "REUSE001 on a method: $(printf '%s' "$OUT" | head -3)"
fi

OUT=$(write_file "$WORK/p" src/ledger.rs 'pub struct Ledger;

impl Ledger {
    pub fn round_cents(&self, cents: i64) -> i64 {
        cents
    }
}
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a Rust fn inside an impl is not flagged"
else
    log_fail "rust method" "REUSE001 on a method: $(printf '%s' "$OUT" | head -3)"
fi

echo ""
echo "=== Conventional names are never reported (CR-401) ==="

reuse_silent() { # <relative path> <content> <label>
    local out
    out=$(write_file "$WORK/p" "$1" "$2")
    if [[ "$out" != *"REUSE001"* ]]; then
        log_pass "$3"
    else
        log_fail "$3" "REUSE001 on a conventional name: $(printf '%s' "$out" | head -3)"
    fi
}

mkdir -p "$WORK/p/src/cmd/tool"
reuse_silent src/cmd/tool/main.go 'package main

func main() {
}
' "a second Go func main is not reported"
reuse_silent src/boot.go 'package money

func init() {
}
' "a second Go func init is not reported"
reuse_silent src/other_test.go 'package money

import "testing"

func TestParse(t *testing.T) {
}
' "a second Go TestParse is not reported"
reuse_silent src/bin.rs 'fn main() {
}
' "a second Rust fn main is not reported"
reuse_silent src/tool.py 'def main() -> None:
    pass


def test_slug() -> None:
    pass
' "a second Python main and test_slug are not reported"
reuse_silent src/go.sh '#!/usr/bin/env bash
set -u

main() {
    :
}
' "a second Bash main is not reported"
reuse_silent src/entry.ts 'export function main(): void {
}
' "a TypeScript main is not reported against a Go main"

reuse_fires src/more.sh '#!/usr/bin/env bash
set -u

helper() {
    :
}
' src/other.sh:4 "a Bash function named like an existing one names src/other.sh:4"
reuse_fires src/fixture.go 'package money

func Testdata() string {
	return ""
}
' src/parse_test.go:11 "a Go Testdata, outside the go test family, names src/parse_test.go:11"

MAP=$(python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$WORK/p")
CONVENTIONAL_ROWS=$(printf '%s\n' "$MAP" | awk -F'\t' 'NF == 4 && ($2 == "main" || $2 == "init" || $2 == "TestParse" || $2 == "test_slug")' | wc -l | tr -d ' ')
ORDINARY_ROWS=$(printf '%s\n' "$MAP" | awk -F'\t' 'NF == 4 && ($2 == "parse_flags" || $2 == "read_input" || $2 == "Testdata")' | wc -l | tr -d ' ')
if [[ "$CONVENTIONAL_ROWS" == "0" && "$ORDINARY_ROWS" == "3" ]]; then
    log_pass "the map lists no conventional name and keeps the helpers of the same files"
else
    log_fail "conventional names in the map" "conventional rows $CONVENTIONAL_ROWS, ordinary rows $ORDINARY_ROWS"
fi

echo ""
echo "=== A declaration present at HEAD is not new ==="

UTIL_NEW='#!/usr/bin/env bash
set -u

helper() {
    :
}

unrelated_new() {
    :
}
'
printf '%s' "$UTIL_NEW" > "$WORK/p/src/util.sh"
OUT=$(jq -n --arg f "$WORK/p/src/util.sh" \
    '{session_id: "reuse", hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $f, old_string: "}\n", new_string: "}\n\nunrelated_new() {\n    :\n}\n"}}' \
    | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a duplicate committed before the edit is not reported on it"
else
    log_fail "committed duplicate" "REUSE001 on an edit of src/util.sh: $(printf '%s' "$OUT" | head -3)"
fi

echo ""
echo "=== A language without symbol_patterns is not mapped, and says so ==="

OUT=$(write_file "$WORK/p" src/money_copy.js 'export function format_money(cents) {
  return String(cents);
}
')
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a JavaScript write is not judged"
else
    log_fail "unmapped language" "REUSE001 on a .js file"
fi
if python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$WORK/p" | grep -qxF 'not mapped: javascript (declares no symbol_patterns)'; then
    log_pass "the map reports javascript as not mapped"
else
    log_fail "not mapped line" "$(python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$WORK/p" | tail -3)"
fi

echo ""
echo "=== Outside a git repository nothing is judged ==="

OUT=$(write_file "$WORK/nogit" src/Price.ts "$PRICE"); CODE=$?
if [[ "$OUT" != *"REUSE001"* && $CODE -eq 0 ]]; then
    log_pass "a write outside any repository is not judged, exit 0"
else
    log_fail "outside git" "exit $CODE, output: $(printf '%s' "$OUT" | head -3)"
fi
if [[ "$(python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$WORK/nogit")" == "not mapped: $WORK/nogit is not a git repository" ]]; then
    log_pass "the map says the directory is not a git repository"
else
    log_fail "map outside git" "$(python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$WORK/nogit")"
fi

echo ""
echo "=== The rules engine owns the severity ==="

if grep -A4 'id: REUSE001' "$ROOT_DIR/rules/core.yml" | grep -q 'default_severity: warn'; then
    log_pass "REUSE001 is declared warn in rules/core.yml"
else
    log_fail "REUSE001 manifest" "no warn default in rules/core.yml"
fi

printf 'rules:\n  REUSE001: ignore\n' > "$WORK/p/src/.craft-rules.yml"
OUT=$(write_file "$WORK/p" src/Price.ts "$PRICE")
if [[ "$OUT" != *"REUSE001"* ]]; then
    log_pass "a directory that ignores REUSE001 does not see it"
else
    log_fail "REUSE001 ignore" "still emitted under ignore"
fi

printf 'rules:\n  REUSE001: block\n' > "$WORK/p/src/.craft-rules.yml"
OUT=$(write_file "$WORK/p" src/Price.ts "$PRICE"); CODE=$?
if [[ "$OUT" == *"REUSE001"* && $CODE -eq 2 ]]; then
    log_pass "a directory that raises REUSE001 to block refuses the write"
else
    log_fail "REUSE001 block" "exit $CODE, output: $(printf '%s' "$OUT" | head -3)"
fi

test_summary
