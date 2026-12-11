#!/usr/bin/env bash
# =============================================================================
# Tests for the setup handoff when a config write is refused (CR-448, issue 278)
#
# Under bypassPermissions, config-protection.sh denies the write of
# .craft-config.yml and of ~/.claude/.craft-config.yml, and the setup skill had
# no next step: the model improvised a printf for the user three times, one of
# them never ran, and setup was reported done from the presence of two files.
# The skill now states the handoff once, every write step points to it, and
# the command it hands over is the real helper, run here.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

# test-helpers.sh pins the option to `strict`: the Quick Mode file must carry
# no strictness line of its own, so both spellings are cleared.
export CLAUDE_PLUGIN_OPTION_strictness=""
export CLAUDE_PLUGIN_OPTION_STRICTNESS=""

SETUP_SKILL="$ROOT_DIR/skills/setup/SKILL.md"
WALKTHROUGH="$ROOT_DIR/skills/setup/references/interactive-walkthrough.md"
SECTION_TITLE="When a config write is refused"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/setup-handoff.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"
mkdir -p "$HOME/.claude"

echo ""
echo "=== Setup handoff Tests ==="

# region_between <file> <start pattern> <end pattern>: the lines after the
# first start match, up to the next end match.
region_between() {
    awk -v start="$2" -v stop="$3" '!inside && $0 ~ start {inside=1; next}
                                    inside && $0 ~ stop {exit}
                                    inside' "$1"
}
SECTION=$(region_between "$SETUP_SKILL" "^## ${SECTION_TITLE}$" '^## ')

# --- Criterion 6: the section states the handoff and what not to do ----------
MISSING=""
[[ -n "$SECTION" ]] || MISSING+="[section absent] "
for needle in 'config_validate' 'setup-config' '> .craft-config.yml' '--accept-lower' \
              '~/.claude/.craft-config.yml' 'preferred-tools --check' \
              'printf' 'another session' 'Quick Setup Complete' 'tee' 'cat >'; do
    [[ "$SECTION" == *"$needle"* ]] || MISSING+="[$needle] "
done
grep -qiE 'read.*back' <<< "$SECTION" || MISSING+="[read back] "
if [[ -z "$MISSING" ]]; then
    log_pass "the section '${SECTION_TITLE}' states the handoff, its read-back and its do-not list"
else
    log_fail "handoff section" "missing: $MISSING"
fi

# --- Criterion 7: every write step points to the section -------------------
UNREFERENCED=""
check_region() {
    local name="$1" text="$2"
    [[ -n "$text" && "$text" == *"$SECTION_TITLE"* ]] || UNREFERENCED+="[$name] "
}
check_region "Step C" "$(region_between "$SETUP_SKILL" '^### Step C' '^### ')"
check_region "Workshop Profile" "$(region_between "$SETUP_SKILL" '^## Workshop Profile' '^## ')"
check_region "Migrating a pre-v4 file" "$(awk '/^\*\*Migrating a pre-v4 file\.\*\*/{inside=1} inside && /^$/{exit} inside' "$SETUP_SKILL")"
check_region "Quick Mode step 3" "$(awk '/^3\. \*\*Write the project file\*\*/{inside=1; print; next} inside && /^[0-9]+\. /{exit} inside' "$SETUP_SKILL")"
check_region "Full interactive walk-through" "$(region_between "$SETUP_SKILL" '^## Full interactive walk-through' '^## ')"
check_region "walk-through Step 5" "$(region_between "$WALKTHROUGH" '^### Step 5' '^### ')"
check_region "walk-through Important Notes" "$(region_between "$WALKTHROUGH" '^## Important Notes' '^## ')"
if [[ -z "$UNREFERENCED" ]]; then
    log_pass "every config write step of the skill and its walk-through points to '${SECTION_TITLE}'"
else
    log_fail "handoff references" "no reference in: $UNREFERENCED"
fi

# --- Requirement 9: the Quick Mode summary waits for the read-back -----------
QUICK_STEP_8=$(awk '/^8\. \*\*Display summary\*\*/{print; exit}' "$SETUP_SKILL")
if [[ "$QUICK_STEP_8" == *"step 5"* ]]; then
    log_pass "the Quick Mode summary runs only once step 5's read-back passed"
else
    log_fail "Quick Mode step 8" "says: $QUICK_STEP_8"
fi

# --- Requirements 3 and 5: --force over an existing file is a hand edit -----
# The Quick Mode redirection empties the file before the helper runs, so a
# `--quick --force` over an existing .craft-config.yml would drop its keys.
QUICK_STEP_3=$(awk '/^3\. \*\*Write the project file\*\*/{inside=1; print; next} inside && /^[0-9]+\. /{exit} inside' "$SETUP_SKILL")
QUICK_HANDOFF=$(awk '/^Quick Mode hands over/{inside=1} inside && /^```bash/{exit} inside' <<< "$SECTION")
FORCE_GAPS=""
[[ "$QUICK_HANDOFF" == *"--force"* && "$QUICK_HANDOFF" == *"Project file, reconfiguring"* ]] || FORCE_GAPS+="[section Quick Mode paragraph] "
[[ "$QUICK_STEP_3" == *"--force"* ]] || FORCE_GAPS+="[Quick Mode step 3] "
if [[ -z "$FORCE_GAPS" ]]; then
    log_pass "the Quick Mode redirection is limited to a first write, --force over an existing file is a hand edit"
else
    log_fail "Quick Mode --force handoff" "no --force condition in: $FORCE_GAPS"
fi

# make_composer_repo <name>: a git repository with composer.json and no config.
make_composer_repo() {
    local dir="$WORK/$1"
    mkdir -p "$dir"
    (cd "$dir" && git init -q . && touch composer.json)
    printf '%s' "$dir"
}
# run_handoff <dir> <command>: the command run as the user would, from the
# project root, then the file validated. Prints "<rc>|<validator output>".
run_handoff() {
    (cd "$1" && PATH="$ROOT_DIR/bin:$PATH" bash -c "$2" >/dev/null 2>&1)
    (cd "$1" && bash -c 'source "$1/hooks/lib/config.sh"; problems=$(config_validate .craft-config.yml 2>&1); printf "%s|%s" "$?" "$problems"' _ "$ROOT_DIR")
}

# --- Criterion 8: the project handoff command writes a valid file ------------
HANDOFF_COMMAND=$(grep -F 'setup-config' <<< "$SECTION" | grep -F '> .craft-config.yml' | grep -F '{stage}' | head -1)
FILLED=$(printf '%s' "$HANDOFF_COMMAND" | sed -e 's/{project}/existing/' -e 's/{stage}/production/' \
    -e 's/{team}/solo/' -e 's/{guidance}/short/')
REPO=$(make_composer_repo project-handoff)
VERDICT=$(run_handoff "$REPO" "$FILLED")
FIRST_LINE=$(head -1 "$REPO/.craft-config.yml" 2>/dev/null)
if [[ -n "$HANDOFF_COMMAND" && "$VERDICT" == "0|" && "$FIRST_LINE" == "v: 4" ]]; then
    log_pass "the project handoff command writes a .craft-config.yml that config_validate accepts"
else
    log_fail "project handoff command" "command '$HANDOFF_COMMAND' verdict '$VERDICT' first line '$FIRST_LINE'"
fi

# --- Criterion 9: the Quick Mode handoff command writes Quick Mode's file ----
QUICK_COMMAND=$(grep -F 'setup-config' <<< "$SECTION" | grep -F -- '--stage production' | grep -F -- '--guidance short' \
    | grep -F '> .craft-config.yml' | head -1)
REPO=$(make_composer_repo quick-handoff)
VERDICT=$(run_handoff "$REPO" "$QUICK_COMMAND")
if [[ -n "$QUICK_COMMAND" && "$VERDICT" == "0|" ]] && grep -qx 'guided: false' "$REPO/.craft-config.yml" \
    && ! grep -q '^strictness:' "$REPO/.craft-config.yml"; then
    log_pass "the Quick Mode handoff command writes guided: false and no strictness line"
else
    log_fail "Quick Mode handoff command" "command '$QUICK_COMMAND' verdict '$VERDICT' file '$(cat "$REPO/.craft-config.yml" 2>/dev/null)'"
fi

# --- Criterion 10: a handoff that did not land fails the read-back ----------
BROKEN=$(printf '%s' "$FILLED" | sed -e 's/ > \.craft-config\.yml/ --no-such-flag > .craft-config.yml/')
REPO=$(make_composer_repo broken-handoff)
VERDICT=$(run_handoff "$REPO" "$BROKEN")
if [[ -n "$HANDOFF_COMMAND" && -f "$REPO/.craft-config.yml" && ! -s "$REPO/.craft-config.yml" && "$VERDICT" == 1\|* ]]; then
    log_pass "a redirected command that fails leaves an empty file config_validate refuses"
else
    log_fail "failed handoff" "command '$BROKEN' verdict '$VERDICT'"
fi

test_summary
