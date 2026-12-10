#!/usr/bin/env bash
# =============================================================================
# Tests for `craftsman-helper setup-config` (CR-445, issue 275)
#
# The default setup flow mapped "it already exists" plus "it is going to
# production" to an explicit `strictness: moderate`, written before Step D took
# the mark. That line outranks config_default_strictness, which answers
# `strict` once the mark exists, so the promise "taking the mark buys strict
# back" never held after setup. The file is now printed by one command, and
# the verdict is config_strictness read in a real repository after a real
# `craftsman-ci baseline`.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

# test-helpers.sh pins the option to `strict`, and a pinned option answers
# `strict` with no project line: criterion 1 would pass whatever the command
# printed. Every case here reads the default, so both spellings are cleared.
export CLAUDE_PLUGIN_OPTION_strictness=""
export CLAUDE_PLUGIN_OPTION_STRICTNESS=""

HELPER="$ROOT_DIR/bin/craftsman-helper"
SETUP_SKILL="$ROOT_DIR/skills/setup/SKILL.md"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/setup-config.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"
mkdir -p "$HOME/.claude"

echo ""
echo "=== setup-config Tests ==="

# make_history_repo <name> <commits>: a git repository with that many empty commits.
make_history_repo() {
    local dir="$WORK/$1" count="$2" index
    mkdir -p "$dir"
    (
        cd "$dir" || exit 1
        git init -q .
        for index in $(seq 1 "$count"); do git commit -q --allow-empty -m "c$index"; done
    ) >/dev/null 2>&1
    printf '%s' "$dir"
}

# make_legacy <name>: criterion 1's fixture, 25 commits, composer.json, a violation.
make_legacy() {
    local dir
    dir=$(make_history_repo "$1" 25)
    printf '{}\n' > "$dir/composer.json"
    mkdir -p "$dir/src"
    printf '<?php\nclass Old { public function setX($v) { $this->x = $v; } }\n' > "$dir/src/Old.php"
    printf '%s' "$dir"
}

# run_setup <dir> <args...>: OUT, ERR and RC of the command run from <dir>.
run_setup() {
    local dir="$1"
    shift
    OUT=$(cd "$dir" && bash "$HELPER" setup-config "$@" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}

read_strictness() {
    (cd "$1" && bash -c 'source "$1/hooks/lib/config.sh"; config_strictness' _ "$ROOT_DIR")
}

VALIDATE_FAILURES=""
# check_valid <label>: config_validate on the last printed file (criterion 10).
check_valid() {
    local dir="$WORK/validate" problems status
    mkdir -p "$dir"
    printf '%s\n' "$OUT" > "$dir/.craft-config.yml"
    problems=$(cd "$dir" && bash -c 'source "$1/hooks/lib/config.sh"; config_validate .craft-config.yml' _ "$ROOT_DIR")
    status=$?
    [[ $status -eq 0 && -z "$problems" ]] || VALIDATE_FAILURES+="[$1: status=$status $problems] "
    rm -rf "$dir"
}

has_strictness_line() {
    printf '%s\n' "$OUT" | grep -q '^strictness:'
}

PRODUCTION=(--project existing --stage production --team solo --guidance short)
PROTOTYPE=(--project existing --stage prototype --team solo --guidance short)

# --- Criterion 1: existing plus production reads `strict` after the mark ------
LEGACY=$(make_legacy legacy)
run_setup "$LEGACY" "${PRODUCTION[@]}"
FIRST_OUT="$OUT"
check_valid "existing production"
printf '%s\n' "$OUT" > "$LEGACY/.craft-config.yml"
(cd "$LEGACY" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src) >/dev/null 2>&1
AFTER_MARK=$(read_strictness "$LEGACY")
if [[ $RC -eq 0 && "$AFTER_MARK" == "strict" ]]; then
    log_pass "existing plus production, written then marked, reads strict"
else
    log_fail "existing plus production after the mark" "rc=$RC strictness=$AFTER_MARK file: $FIRST_OUT"
fi

# --- Criterion 3: a re-run on the marked repository prints the same file ------
run_setup "$LEGACY" "${PRODUCTION[@]}"
check_valid "re-run after the mark"
if [[ "$OUT" == "$FIRST_OUT" && -z "$ERR" ]]; then
    log_pass "a re-run after the mark prints the same file and no notice"
else
    log_fail "re-run after the mark" "first: $FIRST_OUT | again: $OUT | stderr: $ERR"
fi

# --- Criterion 4: production before the mark prints no strictness line --------
UNMARKED=$(make_legacy unmarked)
run_setup "$UNMARKED" "${PRODUCTION[@]}"
check_valid "production before the mark"
if [[ $RC -eq 0 ]] && ! has_strictness_line && [[ -z "$ERR" ]]; then
    log_pass "production on an unmarked existing repository prints no strictness line"
else
    log_fail "production before the mark" "rc=$RC stdout: $OUT | stderr: $ERR"
fi

# --- Criterion 5: prototype lowers the gate and says so -----------------------
run_setup "$UNMARKED" "${PROTOTYPE[@]}"
check_valid "prototype without consent"
NOTICE=$(printf '%s\n' "$ERR" | grep '^lowers strictness:')
if [[ $RC -eq 0 ]] && ! has_strictness_line && [[ "$NOTICE" == *strict* && "$NOTICE" == *moderate* ]]; then
    log_pass "prototype without consent prints no strictness line and names the lowering"
else
    log_fail "prototype without consent" "rc=$RC stdout: $OUT | stderr: $ERR"
fi

# --- Criterion 6: with consent the lower line is printed ----------------------
run_setup "$UNMARKED" "${PROTOTYPE[@]}" --accept-lower
check_valid "prototype with consent"
if [[ $RC -eq 0 ]] && printf '%s\n' "$OUT" | grep -qx 'strictness: moderate' && [[ -z "$ERR" ]]; then
    log_pass "prototype with --accept-lower prints strictness: moderate and no notice"
else
    log_fail "prototype with consent" "rc=$RC stdout: $OUT | stderr: $ERR"
fi

# --- Criterion 7: a new repository going to production ------------------------
FRESH=$(make_history_repo fresh 1)
run_setup "$FRESH" --project new --stage production --team several --guidance explain
check_valid "new production"
if [[ $RC -eq 0 ]] && ! has_strictness_line && [[ -z "$ERR" ]]; then
    log_pass "a new repository going to production prints no strictness line"
else
    log_fail "new production" "rc=$RC stdout: $OUT | stderr: $ERR"
fi

# --- Criterion 8: raising a relaxed file is not a lowering --------------------
RELAXED=$(make_legacy relaxed)
printf 'v: 4\nstack: symfony\nstrictness: relaxed\nguided: false\n' > "$RELAXED/.craft-config.yml"
run_setup "$RELAXED" "${PRODUCTION[@]}"
check_valid "raising a relaxed file"
if [[ $RC -eq 0 && -z "$ERR" ]]; then
    log_pass "production over a relaxed file raises the gate and prints no notice"
else
    log_fail "raising a relaxed file" "rc=$RC stderr: $ERR"
fi

# --- Criterion 9: stack and guidance ------------------------------------------
STACK_FAILURES=""
for case_spec in "composer:symfony" "package:react" "both:fullstack" "none:other"; do
    STACK_DIR=$(make_history_repo "stack-${case_spec%%:*}" 1)
    case "${case_spec%%:*}" in
        composer) printf '{}\n' > "$STACK_DIR/composer.json" ;;
        package) printf '{}\n' > "$STACK_DIR/package.json" ;;
        both) printf '{}\n' > "$STACK_DIR/composer.json"; printf '{}\n' > "$STACK_DIR/package.json" ;;
    esac
    run_setup "$STACK_DIR" --project new --stage production --team solo --guidance explain
    check_valid "stack ${case_spec}"
    printf '%s\n' "$OUT" | grep -qx "stack: ${case_spec#*:}" || STACK_FAILURES+="[${case_spec}: $OUT] "
    printf '%s\n' "$OUT" | grep -qx 'guided: true' || STACK_FAILURES+="[explain: $OUT] "
done
run_setup "$FRESH" --project new --stage production --team solo --guidance short
check_valid "guidance short"
printf '%s\n' "$OUT" | grep -qx 'guided: false' || STACK_FAILURES+="[short: $OUT] "
printf '%s\n' "$OUT" | head -1 | grep -qx 'v: 4' || STACK_FAILURES+="[no v: 4 first: $OUT] "
if [[ -z "$STACK_FAILURES" ]]; then
    log_pass "stack follows composer.json and package.json, guidance gives guided"
else
    log_fail "stack and guidance" "$STACK_FAILURES"
fi

# --- Criterion 10: every printed file is a valid v4 file ----------------------
if [[ -z "$VALIDATE_FAILURES" ]]; then
    log_pass "config_validate accepts every printed file"
else
    log_fail "printed files validate" "$VALIDATE_FAILURES"
fi

# --- Criterion 11: bad usage --------------------------------------------------
USAGE_FAILURES=""
run_setup "$FRESH" --project new --stage production --team solo
[[ $RC -eq 2 && -z "$OUT" && "$ERR" == "Usage: craftsman-helper setup-config"* ]] || USAGE_FAILURES+="[missing flag: rc=$RC out=$OUT err=$ERR] "
run_setup "$FRESH" --project new --stage beta --team solo --guidance short
[[ $RC -eq 2 && -z "$OUT" && "$ERR" == "Usage: craftsman-helper setup-config"* ]] || USAGE_FAILURES+="[stage beta: rc=$RC out=$OUT err=$ERR] "
run_setup "$FRESH" --project new --stage production --team solo --guidance short --colour blue
[[ $RC -eq 2 && -z "$OUT" && "$ERR" == "Usage: craftsman-helper setup-config"* ]] || USAGE_FAILURES+="[unknown flag: rc=$RC out=$OUT err=$ERR] "
if [[ -z "$USAGE_FAILURES" ]]; then
    log_pass "a missing flag, an unknown flag or an unknown value exits 2 with the usage line"
else
    log_fail "bad usage" "$USAGE_FAILURES"
fi

# --- Criterion 12: the helper's catch-all names the command -------------------
CATCH_ALL=$(bash "$HELPER" 2>&1 >/dev/null)
CATCH_ALL_RC=$(bash "$HELPER" >/dev/null 2>&1; echo $?)
if [[ "$CATCH_ALL_RC" -eq 2 && "$CATCH_ALL" == *setup-config* ]]; then
    log_pass "craftsman-helper with no argument lists setup-config"
else
    log_fail "helper usage" "rc=$CATCH_ALL_RC usage: $CATCH_ALL"
fi

# --- Criterion 13: the command the skill runs is this one ---------------------
STEP_C_COMMAND=$(awk '/^### Step C/{inside=1;next} inside && /^### /{exit}
                      inside && /setup-config/ && /^bash /' "$SETUP_SKILL" | head -1)
FILLED=$(printf '%s' "$STEP_C_COMMAND" | sed -e 's/{project}/existing/' -e 's/{stage}/production/' \
    -e 's/{team}/solo/' -e 's/{guidance}/short/')
SKILL_DIR=$(make_legacy from-skill)
SKILL_OUT=$(cd "$SKILL_DIR" && PATH="$ROOT_DIR/bin:$PATH" bash -c "$FILLED" 2>/dev/null)
SKILL_RC=$?
if [[ -n "$STEP_C_COMMAND" && $SKILL_RC -eq 0 && "$SKILL_OUT" == "v: 4"* ]]; then
    log_pass "the setup-config command written in Step C runs and prints the file"
else
    log_fail "Step C command" "command '$STEP_C_COMMAND' rc=$SKILL_RC out=$SKILL_OUT"
fi

test_summary
