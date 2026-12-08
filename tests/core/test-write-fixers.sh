#!/usr/bin/env bash
# =============================================================================
# CR-114: a pack declares the fixer of a rule, the pre-write gate runs it.
#
# The gate knows no language and no rule: a Write whose one blocking finding
# has a fixer for the file's language is refused like any other, and once the
# fixer's content judges clean, the refusal carries the fixer's sentence so
# the model makes the fix itself. Never an allow, never a rewritten input
# (CR-419): the Claude plugin directory refuses a hook that grants a
# permission or changes a tool's input, and an allow skipped the user's own
# permission prompt. A fixer that declines, errors or fixes nothing offers
# nothing (ADR-0029).
#
# The subject is a scratch pack in a temp dir, language `zed`, loaded as an
# external pack. Its validator emits ZED001 when the file lacks the line
# `zed-ok`, and ZED002 when it holds the line `zed-bad`. The control is the
# same pack without its `fixers` line: ZED001 must block there, or every
# assertion below proves nothing about the fixer.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export CLAUDE_PLUGIN_OPTION_stack="fullstack"
export CLAUDE_PLUGIN_OPTION_strictness="strict"
unset CRAFTSMAN_DISABLED_HOOKS CRAFTSMAN_HOOK_PROFILE

BASE=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-write-fixers.XXXXXX")
BASE=$(cd "$BASE" && pwd -P)
trap 'rm -rf "$BASE"' EXIT

SENTENCE="ZED001: append the line zed-ok."
FIXED_BY_APPEND='printf "%s\n" "ZED001: append the line zed-ok."; cat; printf "\nzed-ok"'

# make_case <name> <fixers line or empty> <fixer body or empty>: a pack, a
# HOME that loads it, a data dir and a git work dir, all under BASE/<name>.
make_case() {
    local dir="$BASE/$1"
    mkdir -p "$dir/pack/hooks" "$dir/home/.claude" "$dir/data" "$dir/work"
    _write_manifest "$dir/pack/pack.yml" "$2"
    cat > "$dir/pack/hooks/zed-validator.sh" <<'BASH'
#!/usr/bin/env bash
pack_validate_zed() {
    grep -qx 'zed-ok' "$1" || add_violation "ZED001" "the file lacks the line zed-ok"
    grep -qx 'zed-bad' "$1" && add_violation "ZED002" "the file holds the line zed-bad"
    return 0
}
BASH
    [[ -n "$3" ]] && printf '#!/usr/bin/env bash\ntouch "${BASH_SOURCE[0]%%/*}/../fixer-ran"\n%s\n' "$3" > "$dir/pack/hooks/fix-zed001.sh"
    printf 'stack: fullstack\npacks:\n  external:\n    - path: "%s"\n' "$dir/pack" > "$dir/home/.claude/.craft-config.yml"
    git -C "$dir/work" init -q
}

_write_manifest() { # <path> <fixers line or empty>
    cat > "$1" <<YAML
name: zedpack
version: "1.0.0"
description: "Scratch pack declaring a fixer"
compatibility:
  core: ">=4.4.0"
  stack: ["*"]
languages:
  - id: zed
    extensions: ["zed"]
    validators: ["hooks/zed-validator.sh"]
${2}
hooks:
  validators: ["hooks/zed-validator.sh"]
YAML
    _write_rules >> "$1"
}

_write_rules() {
    cat <<'YAML'
rules:
  owned:
    - id: ZED001
      group: Zed
      text: "a zed file holds the line zed-ok"
      default_severity: block
    - id: ZED002
      group: Zed
      text: "a zed file never holds the line zed-bad"
      default_severity: block
  builtin: ["ZED001", "ZED002"]
YAML
}

FIXERS_LINE='    fixers: ["ZED001=hooks/fix-zed001.sh"]'

RC=0
OUT=""
ERR=""
# _gate <case> <tool_input JSON>: runs the pre-write gate as the host would.
_gate() {
    local dir="$BASE/$1" payload
    payload=$(jq -nc --arg cwd "$dir/work" --argjson input "$2" \
        '{session_id: "s114", hook_event_name: "PreToolUse", tool_name: (if $input.content then "Write" else "Edit" end), cwd: $cwd, tool_input: $input}')
    RC=0
    OUT=$(cd "$dir/work" && printf '%s' "$payload" | HOME="$dir/home" CLAUDE_PLUGIN_DATA="$dir/data" \
        bash "$ROOT_DIR/hooks/pre-write-check.sh" 2>"$dir/stderr") || RC=$?
    ERR=$(cat "$dir/stderr")
}

_write_main() { # <case> <content>
    _gate "$1" "$(jq -nc --arg path "$BASE/$1/work/main.zed" --arg content "$2" '{file_path: $path, content: $content}')"
}

_field() { printf '%s' "$OUT" | jq -r "$1 // empty" 2>/dev/null; }
_ran() { [[ -f "$BASE/$1/pack/fixer-ran" ]]; }
_recorded() { # <case> <rule>: the blocking findings metrics.db holds for the rule
    python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$BASE/$1/data/metrics.db" \
        "SELECT COUNT(*) FROM violations WHERE rule='$2' AND blocked=1" 2>/dev/null
}

echo ""
echo "--- A pack's fixer is offered with the refusal (CR-114, CR-419) ---"

# Criterion 6, the control: the pack is loaded and ZED001 blocks.
make_case control "" ""
_write_main control $'zed\n'
if [[ "$RC" -eq 2 && "$(_field .hookSpecificOutput.permissionDecision)" == "deny" \
    && "$(_field .hookSpecificOutput.permissionDecisionReason)" == *ZED001* ]] && ! _ran control; then
    log_pass "control: without a fixers line, ZED001 refuses the write"
else
    log_fail "control: the scratch pack does not block" "rc=$RC out=$OUT err=$ERR"
fi

# Criterion 5: the declared fixer runs, its content judges clean, and the
# write is refused with its sentence: the model writes the fix, the gate
# never does. Recorded like any refusal, so the correction learning sees it.
make_case fixed "$FIXERS_LINE" "$FIXED_BY_APPEND"
_write_main fixed $'zed\n'
reason=$(_field .hookSpecificOutput.permissionDecisionReason)
if [[ "$RC" -eq 2 && "$(_field .hookSpecificOutput.permissionDecision)" == "deny" \
    && "$reason" == *ZED001* && "$reason" == *"$SENTENCE"* \
    && "$(_field .hookSpecificOutput.additionalContext)" == *"$SENTENCE"* && "$ERR" == *"$SENTENCE"* \
    && -z "$(_field .hookSpecificOutput.updatedInput)" ]] && _ran fixed; then
    log_pass "a declared fixer runs, and the refusal carries its sentence, with no rewritten input"
else
    log_fail "declared fixer" "rc=$RC ran=$(_ran fixed && echo yes || echo no) out=$OUT err=$ERR"
fi
recorded=$(_recorded fixed ZED001)
[[ "$recorded" == "1" ]] && log_pass "the refusal a fixer answers is recorded as one blocking ZED001 finding" \
    || log_fail "the refusal a fixer answers is recorded" "rows: ${recorded:-none}"

# _expect_refused <case> <label>: refused with ZED001, no fix offered, nothing
# rewritten, no crash message.
_expect_refused() {
    if [[ "$RC" -eq 2 && "$(_field .hookSpecificOutput.permissionDecisionReason)" == *ZED001* \
        && "$(_field .hookSpecificOutput.permissionDecisionReason)" != *"Fix checked"* \
        && -z "$(_field .hookSpecificOutput.updatedInput)" && "$ERR" != *"could not run"* ]]; then
        log_pass "$2"
    else
        log_fail "$2" "rc=$RC out=$OUT err=$ERR"
    fi
}

# Criterion 7: a fixer that declines is the original refusal, not a crash.
make_case declines "$FIXERS_LINE" 'exit 1'
_write_main declines $'zed\n'
_expect_refused declines "a fixer that exits 1 leaves the ZED001 refusal"

# Criterion 8: a fixer that prints nothing, or a sentence and no content.
make_case silent "$FIXERS_LINE" 'cat >/dev/null'
_write_main silent $'zed\n'
_expect_refused silent "a fixer that prints nothing leaves the ZED001 refusal"
make_case sentence_only "$FIXERS_LINE" 'cat >/dev/null; printf "%s\n" "fixed, trust me"'
_write_main sentence_only $'zed\n'
_expect_refused sentence_only "a fixer that prints only a sentence leaves the ZED001 refusal"

# Criterion 9: a fixer that leaves the rule in place fixes nothing.
make_case unchanged "$FIXERS_LINE" 'printf "%s\n" "fixed, trust me"; cat'
_write_main unchanged $'zed\n'
_expect_refused unchanged "a fixer whose content still breaks ZED001 leaves the refusal"

# Criterion 10: a fixer that brings a new finding is refused with both.
make_case new_finding "$FIXERS_LINE" 'printf "%s\n" "fixed"; cat; printf "\nzed-ok\nzed-bad"'
_write_main new_finding $'zed\n'
reason=$(_field .hookSpecificOutput.permissionDecisionReason)
if [[ "$RC" -eq 2 && "$reason" == *ZED001* && "$reason" == *ZED002* && "$reason" != *"Fix checked"* ]]; then
    log_pass "a fixer that brings a new finding is refused with the original and the new one"
else
    log_fail "new finding after the fix" "rc=$RC out=$OUT"
fi

# Criterion 11: a declared fixer that does not exist.
make_case missing '    fixers: ["ZED001=hooks/not-there.sh"]' ""
_write_main missing $'zed\n'
_expect_refused missing "a declared fixer that does not exist leaves the ZED001 refusal"

# Criterion 12: an Edit carries no whole content, so no fixer runs.
make_case edit "$FIXERS_LINE" "$FIXED_BY_APPEND"
printf 'zed\nzed-ok\n' > "$BASE/edit/work/main.zed"
_gate edit "$(jq -nc --arg path "$BASE/edit/work/main.zed" '{file_path: $path, old_string: "zed-ok", new_string: "zed-no"}')"
if [[ "$RC" -eq 2 && "$(_field .hookSpecificOutput.permissionDecisionReason)" == *ZED001* ]] && ! _ran edit; then
    log_pass "an Edit is never handed to a fixer: ZED001 refuses it"
else
    log_fail "Edit and fixer" "rc=$RC ran=$(_ran edit && echo yes || echo no) out=$OUT"
fi

# No hook approves a call or rewrites its input (CR-419). The Claude plugin
# directory refuses a hook that does (HOOK_GRANTS_PERMISSION): a hook denies a
# call or leaves the decision to the host's own permission flow. Comment lines
# are skipped, code and data files under hooks/ are not.
GRANTS=$(grep -rnE 'updatedInput|updated_input|permissionDecision"?[[:space:]]*[:=][[:space:]]*"?allow' "$ROOT_DIR/hooks" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)
if [[ -z "$GRANTS" ]]; then
    log_pass "no file under hooks/ emits an allow decision or a rewritten input"
else
    log_fail "a hook approves or rewrites a call" "$(printf '%s' "$GRANTS" | head -3 | sed "s|$ROOT_DIR/||")"
fi

test_summary
