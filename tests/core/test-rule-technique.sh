#!/usr/bin/env bash
# =============================================================================
# A finding carries the technique that fixes it (CR-436, #264)
# The hook message is the one channel that reaches the agent while it writes,
# and it stated the rule and stopped. A rule may now declare a technique and
# the knowledge file it comes from: the first time the rule reaches the
# message in a session, the technique rides along, once.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-technique.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
mkdir -p "$HOME/.claude" "$WORK/p/src" "$CLAUDE_PLUGIN_DATA"
( command git -C "$WORK/p" init -q ) >/dev/null 2>&1

# Clean but for PARAM001: the one finding on this file that declares a technique.
cat > "$WORK/p/src/Invoice.php" <<'PHP'
<?php
declare(strict_types=1);
final class Invoice
{
    private function __construct(private readonly int $cents) {}
    public static function create(int $cents): self
    {
        return new self($cents);
    }
    public function total(int $first, int $second, int $third, int $fourth): int
    {
        return $first + $second + $third + $fourth + $this->cents;
    }
}
PHP

write_hook() { # <session> <file under the project> - stdout and stderr together
    jq -n --arg s "$1" --arg f "$WORK/p/$2" \
        '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f}}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

techniques_shown() { # <session> - the rules the session state lists as shown
    jq -r '.techniques_shown // [] | .[]' "$CLAUDE_PLUGIN_DATA/session-state-$1.json" 2>/dev/null
}

echo ""
echo "=== The first fire of a rule in a session carries its technique ==="

OUT=$(write_hook s1 src/Invoice.php)
if [[ "$OUT" == *"Technique for PARAM001:"* && "$OUT" == *"knowledge/refactoring-techniques.md"* ]]; then
    log_pass "the first PARAM001 of session s1 carries its technique and source"
else
    log_fail "first fire carries the technique" "$(printf '%s' "$OUT" | head -5)"
fi

if techniques_shown s1 | grep -qx PARAM001; then
    log_pass "session-state-s1.json lists PARAM001 under techniques_shown"
else
    log_fail "techniques_shown in the session's own state" "$(cat "$CLAUDE_PLUGIN_DATA/session-state-s1.json" 2>/dev/null | head -c 300)"
fi
if ! jq -e '.techniques_shown' "$CLAUDE_PLUGIN_DATA/session-state.json" >/dev/null 2>&1; then
    log_pass "the shared session-state.json gained no techniques_shown"
else
    log_fail "shared state written" "techniques_shown landed in session-state.json"
fi

# Another file: the same file again says nothing in this session (CR-471).
sed 's/class Invoice/class Order/' "$WORK/p/src/Invoice.php" > "$WORK/p/src/Order.php"
OUT=$(write_hook s1 src/Order.php)
if [[ "$OUT" == *"PARAM001"* && "$OUT" != *"Technique for PARAM001:"* ]]; then
    log_pass "a later PARAM001 in the same session carries the finding alone"
else
    log_fail "second fire repeats nothing" "$(printf '%s' "$OUT" | head -5)"
fi

OUT=$(write_hook s2 src/Invoice.php)
if [[ "$OUT" == *"Technique for PARAM001:"* ]]; then
    log_pass "a new session s2 gets the technique again"
else
    log_fail "per session" "no technique in s2: $(printf '%s' "$OUT" | head -3)"
fi

echo ""
echo "=== A finding that does not reach the message is not a fire ==="

printf 'rules:\n  PARAM001: ignore\n' > "$WORK/p/.craft-config.yml"
OUT=$(write_hook s3 src/Invoice.php)
if [[ "$OUT" != *"Technique for PARAM001"* ]] && ! techniques_shown s3 | grep -qx PARAM001; then
    log_pass "an ignored PARAM001 prints no technique and is not marked seen"
else
    log_fail "ignored rule marked seen" "$(printf '%s' "$OUT" | head -3) / shown: $(techniques_shown s3)"
fi
rm -f "$WORK/p/.craft-config.yml"
OUT=$(write_hook s3 src/Invoice.php)
if [[ "$OUT" == *"Technique for PARAM001:"* ]]; then
    log_pass "the next write with PARAM001 at warn prints the technique in that session"
else
    log_fail "first real fire after ignore" "$(printf '%s' "$OUT" | head -3)"
fi

echo ""
echo "=== A blocking finding carries it on stderr and in additionalContext ==="

# fake_pack <dir> [technique lines] - an external pack whose validator always
# emits FAKE001, at block.
fake_pack() {
    mkdir -p "$1/hooks"
    {
        printf 'name: fake\nversion: "1.0.0"\ndescription: "technique fixture"\n'
        printf 'compatibility:\n  core: ">=4.4.0"\n  stack: ["*"]\n'
        printf 'languages:\n  - id: fake\n    extensions: ["fake"]\n'
        printf '    validators: ["hooks/fake-validator.sh"]\n'
        printf 'rules:\n  owned:\n    - id: FAKE001\n      group: Fake\n'
        printf '      text: "a fixture rule that always fires"\n'
        printf '      default_severity: block\n'
        [[ -n "${2:-}" ]] && printf '%s\n' "$2"
        printf '  builtin: ["FAKE001"]\nhooks:\n  validators: ["hooks/fake-validator.sh"]\n'
    } > "$1/pack.yml"
    printf '#!/usr/bin/env bash\npack_validate_fake() { add_violation "FAKE001" "the fixture fired"; return 0; }\n' \
        > "$1/hooks/fake-validator.sh"
    printf 'stack: fullstack\npacks:\n  external:\n    - path: "%s"\n' "$1" > "$HOME/.claude/.craft-config.yml"
}

# technique_printed <stderr file> <stdout file> - FAKE001's technique reached
# both the human channel and the model's.
technique_printed() {
    grep -q "Technique for FAKE001: Write the failing test first. (source: knowledge/tdd.md)" "$1" \
        && jq -r '.hookSpecificOutput.additionalContext' "$2" 2>/dev/null \
            | grep -q "Technique for FAKE001: Write the failing test first."
}

block_hook() { # <session> <stderr file> <stdout file> - exit status of the hook
    jq -n --arg s "$1" --arg f "$WORK/p/src/thing.fake" \
        '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f}}' \
        | ( cd "$WORK/p" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>"$2" >"$3" )
}

printf 'anything\n' > "$WORK/p/src/thing.fake"
fake_pack "$WORK/ext-technique" $'      technique: "Write the failing test first."\n      technique_source: knowledge/tdd.md'
block_hook s4 "$WORK/s4.err" "$WORK/s4.out"
BLOCK_STATUS=$?
if [[ $BLOCK_STATUS -eq 2 ]] && technique_printed "$WORK/s4.err" "$WORK/s4.out"; then
    log_pass "a blocked write prints the technique on stderr and in additionalContext"
else
    log_fail "blocking technique" "exit $BLOCK_STATUS, stderr: $(head -c 400 "$WORK/s4.err")"
fi

# The same check, the keys removed: it has to go red, or it proves nothing.
fake_pack "$WORK/ext-plain"
block_hook s5 "$WORK/s5.err" "$WORK/s5.out"
BLOCK_STATUS=$?
if [[ $BLOCK_STATUS -eq 2 ]] && ! technique_printed "$WORK/s5.err" "$WORK/s5.out"; then
    log_pass "control: the same check reports the technique absent when the pack declares none"
else
    log_fail "control: technique check never goes red" "exit $BLOCK_STATUS, stderr: $(head -c 400 "$WORK/s5.err")"
fi
rm -f "$HOME/.claude/.craft-config.yml"

echo ""
echo "=== Every declared technique is printed by rule_technique_line ==="

REGISTRY_ROWS=$(python3 "$ROOT_DIR/hooks/lib/rule_registry.py" "$ROOT_DIR/rules/core.yml" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
    | awk -F'\t' '$1 != "__group__" && $9 != ""')
LINE_RESULTS=$(bash -c '
    source "$1/hooks/lib/rule-registry.sh"
    rule_registry_init "$1/rules/core.yml" "$1"/packs/*/pack.yml
    while IFS=$'"'"'\t'"'"' read -r id _ _ _ _ _ _ _ text source; do
        [[ -z "$id" ]] && continue
        printed=$(rule_technique_line "$id")
        expected="Technique for ${id}: ${text} (source: ${source})"
        [[ "$printed" == "$expected" ]] && echo "ok $id" || echo "missing $id: got [$printed]"
    done <<< "$2"
    [[ -z "$(rule_technique_line PHP001)" ]] && echo "ok none" || echo "missing none: PHP001 printed a line"
' _ "$ROOT_DIR" "$REGISTRY_ROWS")
if [[ -n "$REGISTRY_ROWS" && "$LINE_RESULTS" != *missing* ]]; then
    log_pass "rule_technique_line prints each of the $(grep -c . <<< "$REGISTRY_ROWS") declared techniques, and nothing for a rule with none"
else
    log_fail "a declared technique no front-end prints" "${LINE_RESULTS:-no technique declared at all}"
fi

EM_DASH=$(printf '\xe2\x80\x94')
TECHNIQUE_TEXT=$(cut -f9 <<< "$REGISTRY_ROWS")
if [[ -n "$TECHNIQUE_TEXT" ]] && ! grep -qF -e "$EM_DASH" -e ' ; ' -e '#' <<< "$TECHNIQUE_TEXT"; then
    log_pass "no shipped technique holds an em-dash, a ' ; ' or a '#'"
else
    log_fail "technique wording" "$(grep -F -e "$EM_DASH" -e ' ; ' -e '#' <<< "$TECHNIQUE_TEXT" | head -2)"
fi

echo ""
echo "=== session_state.py take-unseen-techniques ==="

STATE="$WORK/unit-state.json"
FIRST=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-unseen-techniques "$STATE" PARAM001 LOC001 | tr '\n' ' ')
SECOND=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-unseen-techniques "$STATE" PARAM001 LOC001 | tr '\n' ' ')
THIRD=$(python3 "$ROOT_DIR/hooks/lib/session_state.py" take-unseen-techniques "$STATE" NEST001 PARAM001 | tr '\n' ' ')
if [[ "$FIRST" == "PARAM001 LOC001 " && -z "$SECOND" && "$THIRD" == "NEST001 " ]]; then
    log_pass "unseen rules are printed in argument order, once per state"
else
    log_fail "take-unseen-techniques" "first '$FIRST' second '$SECOND' third '$THIRD'"
fi

test_summary
