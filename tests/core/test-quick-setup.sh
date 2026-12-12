#!/usr/bin/env bash
# =============================================================================
# Tests for /craftsman:setup --quick mode
# Validates that quick-setup content is present in setup.md.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

SETUP_CMD="$ROOT_DIR/skills/setup/SKILL.md"

echo ""
echo "=== Quick Setup Tests ==="

# --- File exists ---

if [[ -f "$SETUP_CMD" ]]; then
    log_pass "setup.md exists"
else
    log_fail "setup.md missing"
    test_summary
fi

# --- Quick mode documented ---

if grep -q '\-\-quick' "$SETUP_CMD"; then
    log_pass "--quick flag documented"
else
    log_fail "--quick flag not documented in setup.md"
fi

# --- Auto-detect stack ---

if grep -q 'composer.json' "$SETUP_CMD" && grep -q 'package.json' "$SETUP_CMD"; then
    log_pass "auto-detect uses composer.json and package.json"
else
    log_fail "auto-detect missing stack detection files"
fi

# --- Git user name extraction ---

if grep -q 'git config user.name' "$SETUP_CMD"; then
    log_pass "extracts name from git config"
else
    log_fail "missing git config user.name extraction"
fi

# --- Smart defaults ---

# `--quick` used to announce "Strictness: strict (default)" while the resolver
# answers `moderate` on an existing repository without a mark. The default is
# config_default_strictness's, so the quick path writes none and reads it back.
if grep -q 'config_default_strictness' "$SETUP_CMD" \
    && ! grep -rq 'Strictness: strict (default)' "$SETUP_CMD" "$ROOT_DIR/examples/setup"; then
    log_pass "quick mode leaves strictness to the resolver and reports what it resolved"
else
    log_fail "quick strictness" "a hardcoded 'strict (default)' is announced, or config_default_strictness is not named"
fi

if grep -q 'acceleration' "$SETUP_CMD" && grep -q 'scope_creep' "$SETUP_CMD"; then
    log_pass "all biases enabled by default"
else
    log_fail "missing default biases"
fi

# --- Config guard ---

if grep -q '\-\-force' "$SETUP_CMD"; then
    log_pass "--force override documented"
else
    log_fail "missing --force flag for existing config"
fi

# --- Summary output ---

if grep -q 'Quick Setup Complete' "$SETUP_CMD"; then
    log_pass "quick setup summary output present"
else
    log_fail "missing quick setup summary"
fi

# --- Both modes documented ---

if grep -q 'Full interactive setup' "$SETUP_CMD" && grep -q 'Zero-question' "$SETUP_CMD"; then
    log_pass "both modes documented in modes table"
else
    log_fail "missing modes documentation table"
fi

# --- Situational onboarding (v4.0) ---

SIGNALS_COMMAND=$(grep -F 'conventions signals' "$SETUP_CMD")
SIGNALS_PROJECT=$(mktemp -d)
SIGNALS_OUTPUT=$(cd "$SIGNALS_PROJECT" && PATH="$ROOT_DIR/bin:$PATH" bash -c "$SIGNALS_COMMAND" 2>/dev/null)
rm -rf "$SIGNALS_PROJECT"
if [[ -n "$SIGNALS_COMMAND" ]] && printf '%s' "$SIGNALS_OUTPUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d["existing_project"] is False and d["has_tests"] is False else 1)' 2>/dev/null; then
    log_pass "the documented native setup command reads real project signals"
else
    log_fail "signals step" "missing command or invalid observation: $SIGNALS_OUTPUT"
fi

# --- The practices measure reuses the scan of Step D (CR-438) ---
# One scan, not two: in the default flow Step D takes the mark with --report
# and the measurement folds that same report. The block is read from Step D
# and run from a PHP repository, the way the signals line above is: a block
# the skill names and the helper refuses would pass a grep and fail every
# setup. The verdict is what it prints and the mark it leaves.
STEP_D_SECTION=$(awk '/^### Step D:/{on=1;next} on && /^### /{exit} on' "$SETUP_CMD")
PRACTICES_BLOCK=$(printf '%s\n' "$STEP_D_SECTION" | awk '/^```bash/{code=1;block="";next}
    code && /^```/{code=0; if (block ~ /conventions practices/) {printf "%s", block; exit}; next}
    code {block = block $0 "\n"}')
PRACTICES_PROJECT=$(mktemp -d)
PRACTICES_GLOBAL=$(mktemp -d)
mkdir -p "$PRACTICES_PROJECT/src"
(cd "$PRACTICES_PROJECT" && git init -q . && git commit -q --allow-empty -m init) >/dev/null 2>&1
for practices_index in 1 2 3; do
    printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace App;\n\nfinal class Sample%s\n{\n}\n' \
        "$practices_index" > "$PRACTICES_PROJECT/src/Sample${practices_index}.php"
done
PRACTICES_EXIT=0
PRACTICES_OUTPUT=$(cd "$PRACTICES_PROJECT" && CRAFTSMAN_GLOBAL_CONFIG_DIR="$PRACTICES_GLOBAL" \
    PATH="$ROOT_DIR/bin:$PATH" bash -c "$PRACTICES_BLOCK" 2>/dev/null) || PRACTICES_EXIT=$?
PRACTICES_MARKED=false
[[ -f "$PRACTICES_PROJECT/.craftsman-baseline.json" ]] && PRACTICES_MARKED=true
rm -rf "$PRACTICES_PROJECT" "$PRACTICES_GLOBAL"
if [[ -n "$PRACTICES_BLOCK" && "$PRACTICES_EXIT" -eq 0 && "$PRACTICES_MARKED" == true ]] \
    && printf '%s' "$PRACTICES_OUTPUT" | grep -q 'PHP002' \
    && printf '%s' "$PRACTICES_OUTPUT" | grep -q 'No rule proposed.'; then
    log_pass "the documented Step D block takes the mark and measures from the same scan"
else
    log_fail "practices block" "missing block, exit $PRACTICES_EXIT, marked $PRACTICES_MARKED, or no measurement: ${PRACTICES_OUTPUT:0:300}"
fi

if [[ "$(printf '%s' "$PRACTICES_BLOCK" | grep -c -- '--report')" -eq 2 ]] \
    && ! grep -q '^### Step A2' "$SETUP_CMD"; then
    log_pass "the baseline keeps its report and the measure reads it: no second scan"
else
    log_fail "practices block" "expected baseline --report and practices --report in one block, no Step A2: ${PRACTICES_BLOCK}"
fi

if printf '%s' "$STEP_D_SECTION" | grep -q 'not applied'; then
    log_pass "Step D says the proposal is not applied"
else
    log_fail "practices step" "Step D does not say the proposal is not applied"
fi

grep -q -- "--global" "$SETUP_CMD" \
    && log_pass "setup documents --global workshop profile" \
    || log_fail "--global" "missing"

# --- The workshop profile reaches project setup (CR-444) ---
# `preferred_tools` was recorded by --global and read by nothing: this block
# used to grep the skill for the key. The command is read from the skill and
# run from a PHP repository that does not declare PHPStan, with the profile in
# a fixture HOME; the verdict is what it prints.
PREF_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-pref-home.XXXXXX")
PREF_REPO=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-pref-repo.XXXXXX")
mkdir -p "$PREF_HOME/.claude"
printf '{ "require": { "symfony/console": "^7.0" } }\n' > "$PREF_REPO/composer.json"

prefs_global() { # <yaml>: the fixture's global file
    printf '%s\n' "$1" > "$PREF_HOME/.claude/.craft-config.yml"
}

prefs_run() { # <command line>: run from the fixture repository, the profile global
    (cd "$PREF_REPO" && HOME="$PREF_HOME" PATH="$ROOT_DIR/bin:$PATH" \
        env -u CRAFTSMAN_GLOBAL_CONFIG_DIR bash -c "$1" 2>&1)
}

PREF_COMMAND=$(grep -F 'craftsman-helper)" preferred-tools' "$SETUP_CMD" | grep -v -- '--check' | head -1)
prefs_global $'preferred_tools:\n  php: ["PHPStan"]'
PREF_OUTPUT=$(prefs_run "$PREF_COMMAND")
if [[ -n "$PREF_COMMAND" ]] && grep -qF 'php: PHPStan -> https://github.com/phpstan/phpstan' <<< "$PREF_OUTPUT"; then
    log_pass "the documented preferred-tools step offers PHPStan with its install page"
else
    log_fail "preferred-tools step" "command '$PREF_COMMAND' printed: $PREF_OUTPUT"
fi

HELPER="bash '$ROOT_DIR/bin/craftsman-helper'"
printf '{ "require-dev": { "phpstan/phpstan": "^1.0" } }\n' > "$PREF_REPO/composer.json"
PREF_OUTPUT=$(prefs_run "$HELPER preferred-tools")
if ! grep -q PHPStan <<< "$PREF_OUTPUT"; then
    log_pass "a tool the repository already declares is not offered"
else
    log_fail "declared tool offered" "$PREF_OUTPUT"
fi

prefs_global $'preferred_tools:\n  security: ["Gitleaks"]'
PREF_OUTPUT=$(prefs_run "$HELPER preferred-tools")
if [[ "$PREF_OUTPUT" == 'php: gitleaks -> https://github.com/gitleaks/gitleaks' ]]; then
    log_pass "a security preference is offered under the language present, with the catalog's label"
else
    log_fail "security preference" "$PREF_OUTPUT"
fi

prefs_global $'preferred_tools:\n  dart: ["dart analyze"]\n  php: ["Deptrac", "PHPStan"]\n  security: ["Snyk", "gitleaks"]'
PREF_OUTPUT=$(prefs_run "$HELPER preferred-tools --check")
PREF_STATUS=$?
if [[ "$PREF_STATUS" -eq 0 && "$(grep -c . <<< "$PREF_OUTPUT")" -eq 3 ]] \
    && grep -q '^dart: no loaded pack' <<< "$PREF_OUTPUT" \
    && grep -q '^php: Deptrac is not in the php catalog' <<< "$PREF_OUTPUT" \
    && grep -q "^security: Snyk is not in any pack's security_tooling" <<< "$PREF_OUTPUT"; then
    log_pass "--check names the three entries nothing will act on, and exits 0"
else
    log_fail "--check" "exit $PREF_STATUS: $PREF_OUTPUT"
fi

PREF_EXAMPLE=$(awk '/^```yaml/{code=1;next} code && /^```/{if (seen) exit; code=0; next}
                    code && /^preferred_tools:/{seen=1} code && seen' "$SETUP_CMD")
prefs_global "$PREF_EXAMPLE"
PREF_OUTPUT=$(prefs_run "$HELPER preferred-tools --check")
if [[ -n "$PREF_EXAMPLE" && -z "$PREF_OUTPUT" ]]; then
    log_pass "the documented preferred_tools example names only what the catalog knows"
else
    log_fail "preferred_tools example" "example '$PREF_EXAMPLE' checked as: $PREF_OUTPUT"
fi
rm -rf "$PREF_HOME" "$PREF_REPO"

SITU_COUNT=0
grep -qc "AskUserQuestion" "$SETUP_CMD" >/dev/null && \
SITU_COUNT=$(grep -c "Existing project or a new one\|Prototype or heading to production\|Solo or team\|Maximum help or maximum autonomy" "$SETUP_CMD")
[[ "$SITU_COUNT" -eq 4 ]] \
    && log_pass "exactly 4 situational questions documented" \
    || log_fail "situational questions" "found $SITU_COUNT"

grep -q "guided: true" "$SETUP_CMD" \
    && log_pass "guided mode key documented" \
    || log_fail "guided" "missing"

# --- Step D takes the mark the gate reads (CR-175, M7) ---
# The step promised that inherited debt stops blocking, and ran `ratchet.py
# init`, which records structure and no rule: the next scan of an untouched
# legacy file still refused it twice. The command is read from the skill and
# run on a throwaway repository; the verdict is the next scan's.
STEP_D_COMMAND=$(awk '/^### Step D/{inside=1;next} inside && /^### /{exit}
                      inside && /^```bash/{code=1;next} code && /^```/{exit} code' "$SETUP_CMD")
STEP_D_REPO=$(mktemp -d "${TMPDIR:-/tmp}/setup-step-d.XXXXXX")
(
    cd "$STEP_D_REPO" || exit 1
    git init -q . && git commit -q --allow-empty -m init
    mkdir src && printf '<?php\nclass Legacy {}\n' > src/Legacy.php
) >/dev/null 2>&1
STEP_D_SUMMARY=$(cd "$STEP_D_REPO" && export HOME="$STEP_D_REPO/home" && mkdir -p "$HOME/.claude" \
    && PATH="$ROOT_DIR/bin:$PATH" bash -c "$STEP_D_COMMAND" >/dev/null 2>&1 \
    && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json src 2>/dev/null \
    | python3 -c 'import json,sys; s=json.load(sys.stdin)["summary"]; print(s["violations"], s["warnings"])' 2>/dev/null)
rm -rf "$STEP_D_REPO"
if [[ -n "$STEP_D_COMMAND" && "$STEP_D_SUMMARY" == "0 2" ]]; then
    log_pass "Step D takes the canonical baseline: inherited debt reports as warnings and blocks nothing"
else
    log_fail "Step D baseline" "command '${STEP_D_COMMAND}' left 'violations warnings' = '${STEP_D_SUMMARY}', expected '0 2'"
fi

# --- Every config the skill writes is read back as chosen (CR-175, M6) ---
# Both templates wrote `version: "1.0"` and a `stack:` mapping of versions. The
# resolver reads `stack` as a scalar, got nothing, answered `fullstack`, and the
# healthcheck said ok because it only tested that the file existed. Each YAML
# block that writes a config (skill and example) is filled, written to a
# throwaway project, and asked of the real reader and the real validator.
config_blocks() {
    awk '/^```yaml/{inside=1; block=""; next}
         inside && /^```/{inside=0; if (block ~ /(^|\n)(stack|v|version):/) printf "%s%c", block, 30; next}
         inside{block = block $0 "\n"}' "$@"
}
BLOCKS_CHECKED=0
BLOCK_FAILURES=""
while IFS= read -r -d $'\x1e' block; do
    BLOCKS_CHECKED=$((BLOCKS_CHECKED + 1))
    CFG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/setup-config.XXXXXX")
    mkdir -p "$CFG_DIR/home/.claude"
    printf '%s' "$block" | sed -e 's/{stack}/symfony/g' -e 's/{strictness}/moderate/g' \
        -e 's/{guided}/true/g' -e 's/{[^}]*}/x/g' > "$CFG_DIR/.craft-config.yml"
    EXPECTED="fullstack|"
    grep -q '^stack:' "$CFG_DIR/.craft-config.yml" && EXPECTED="symfony|"
    READ_BACK=$(cd "$CFG_DIR" && HOME="$CFG_DIR/home" bash -c \
        'source "$1/hooks/lib/config.sh"; problems=$(config_validate .craft-config.yml 2>&1); printf "%s|%s" "$(config_stack)" "$problems"' _ "$ROOT_DIR")
    [[ "$READ_BACK" == "$EXPECTED" ]] || BLOCK_FAILURES+="[block ${BLOCKS_CHECKED}: stack|problems = ${READ_BACK}, expected ${EXPECTED}] "
    rm -rf "$CFG_DIR"
done < <(config_blocks "$SETUP_CMD" "$ROOT_DIR"/examples/setup/*.md)
if [[ "$BLOCKS_CHECKED" -gt 0 && -z "$BLOCK_FAILURES" ]]; then
    log_pass "every config the setup writes ($BLOCKS_CHECKED blocks) is v4 and config_stack reads the chosen stack"
else
    log_fail "setup config read back" "checked=${BLOCKS_CHECKED} ${BLOCK_FAILURES}"
fi

# The validator and the healthcheck row go RED on the file setup used to write.
V1_DIR=$(mktemp -d "${TMPDIR:-/tmp}/setup-v1.XXXXXX")
mkdir -p "$V1_DIR/home/.claude"
printf 'version: "1.0"\nstack:\n  php_version: "8.4"\n  symfony_version: "7.4"\n' > "$V1_DIR/.craft-config.yml"
V1_VERDICT=$(cd "$V1_DIR" && HOME="$V1_DIR/home" bash -c \
    'source "$1/hooks/lib/config.sh"; source "$1/hooks/lib/healthcheck.sh"; config_validate .craft-config.yml >/dev/null; rc=$?; hc_check_config; printf "%s|%s|%s" "$rc" "${_HC_STATUSES[0]}" "${_HC_MESSAGES[0]}"' _ "$ROOT_DIR" 2>/dev/null)
printf 'v: 4\nstack: react\n' > "$V1_DIR/.craft-config.yml"
V4_VERDICT=$(cd "$V1_DIR" && HOME="$V1_DIR/home" bash -c \
    'source "$1/hooks/lib/config.sh"; source "$1/hooks/lib/healthcheck.sh"; hc_check_config; printf "%s" "${_HC_STATUSES[0]}"' _ "$ROOT_DIR" 2>/dev/null)
printf 'v: 4\nstack: angular\n' > "$V1_DIR/.craft-config.yml"
V4_BAD_VERDICT=$(cd "$V1_DIR" && HOME="$V1_DIR/home" bash -c \
    'source "$1/hooks/lib/config.sh"; source "$1/hooks/lib/healthcheck.sh"; hc_check_config; printf "%s" "${_HC_STATUSES[0]}"' _ "$ROOT_DIR" 2>/dev/null)
rm -rf "$V1_DIR"
# A pre-v4 file is every user's config before they rerun setup: the row says
# which keys the resolver ignores and how to migrate, as a warning. An error
# is for a v4 file whose values are wrong, which no upgrade explains.
if [[ "$V1_VERDICT" == 1\|warn\|*stack* && "$V1_VERDICT" == *"v: 4"* && "$V4_VERDICT" == ok && "$V4_BAD_VERDICT" == error ]]; then
    log_pass "a pre-v4 config is refused by the validator and warned by the healthcheck, an invalid v4 one is an error, a valid v4 one is ok"
else
    log_fail "config validation" "pre-v4: '${V1_VERDICT}', v4: '${V4_VERDICT}', invalid v4: '${V4_BAD_VERDICT}'"
fi

grep -q "committed" "$SETUP_CMD" \
    && log_pass "baseline commit instruction present" \
    || log_fail "baseline commit instruction" "missing"

# --- The read-back shows the derived default, after the mark (CR-445) ---------
# Step C validated and read the file back before Step D took the mark, so the
# value shown was never the one the plugin used afterwards. The command is read
# from the skill and run; its position is read from the skill too.
READ_BACK_COMMAND=$(grep -F 'config_validate .craft-config.yml && echo "stack=' "$SETUP_CMD" | head -1)
READ_BACK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/setup-read-back.XXXXXX")
mkdir -p "$READ_BACK_DIR/home/.claude"
printf 'v: 4\nstack: symfony\nguided: false\n' > "$READ_BACK_DIR/.craft-config.yml"
READ_BACK_LINE=$(cd "$READ_BACK_DIR" && HOME="$READ_BACK_DIR/home" PATH="$ROOT_DIR/bin:$PATH" bash -c "$READ_BACK_COMMAND" 2>&1)
rm -rf "$READ_BACK_DIR"
if [[ "$READ_BACK_LINE" =~ ^stack=[a-z]+\ strictness=[a-z]+\ default=[a-z]+$ ]]; then
    log_pass "the read-back prints the effective strictness and the derived default"
else
    log_fail "read-back" "command '${READ_BACK_COMMAND}' printed '${READ_BACK_LINE}'"
fi

# skill_line_of <pattern> [after_line]: the first line number matching, past after_line.
skill_line_of() {
    awk -v pattern="$1" -v after="${2:-0}" 'NR > after && $0 ~ pattern {print NR; exit}' "$SETUP_CMD"
}
STEP_C_LINE=$(skill_line_of '^### Step C')
STEP_D_LINE=$(skill_line_of '^### Step D')
STEP_E_LINE=$(skill_line_of '^### Step E')
FLOW_READ_BACK=$(skill_line_of '[Vv]alidate.*read( it)? back' "$STEP_C_LINE")
QUICK_LINE=$(skill_line_of '^## Quick Mode')
QUICK_BASELINE=$(skill_line_of 'Take the baseline' "$QUICK_LINE")
QUICK_READ_BACK=$(skill_line_of 'Validate and read back' "$QUICK_LINE")
if [[ -n "$FLOW_READ_BACK" && "$FLOW_READ_BACK" -gt "$STEP_D_LINE" && "$FLOW_READ_BACK" -lt "$STEP_E_LINE" \
    && -n "$QUICK_READ_BACK" && "$QUICK_READ_BACK" -gt "${QUICK_BASELINE:-999999}" ]]; then
    log_pass "the read-back comes after the mark, in the default flow and in --quick"
else
    log_fail "read-back position" "Step D at ${STEP_D_LINE}, flow read-back at ${FLOW_READ_BACK}, quick baseline at ${QUICK_BASELINE}, quick read-back at ${QUICK_READ_BACK}"
fi

# --- The mapping no longer writes the strictness the mark would buy back ------
STALE=""
grep -q 'cap strictness at' "$SETUP_CMD" && STALE+="[cap strictness at] "
grep -qE '^\| [^|]*production[^|]*\| `strictness: moderate` \|$' "$SETUP_CMD" && STALE+="[production row writes moderate] "
grep -qF 'Raising an existing project to `strict` is a deliberate later step' "$SETUP_CMD" && STALE+="[raising is a later step] "
grep -q '98%' "$SETUP_CMD" || STALE+="[98% measurement gone] "
grep -q 'config_default_strictness' "$SETUP_CMD" || STALE+="[config_default_strictness not named] "
if [[ -z "$STALE" ]]; then
    log_pass "the mapping leaves strictness to the command and keeps the measured reason"
else
    log_fail "mapping wording" "$STALE"
fi

# --- Setup asks nothing whose answer nothing reads (CR-447) -------------------
# The DISC type changed no output, and the detector has no dispersion category.
WALKTHROUGH="$ROOT_DIR/skills/setup/references/interactive-walkthrough.md"
QUICK_EXAMPLE="$ROOT_DIR/examples/setup/01-quick-setup.md"
stale_disc=$(grep -nE 'DISC|disc_type|[Dd]ispersion' "$SETUP_CMD" "$WALKTHROUGH" "$QUICK_EXAMPLE")
if [[ -z "$stale_disc" ]]; then
    log_pass "setup asks no DISC type and offers no dispersion bias"
else
    log_fail "setup still names DISC or dispersion" "$stale_disc"
fi

if ! grep -qF 'add or replace the `profile:` block' "$WALKTHROUGH"; then
    log_pass "setup sets profile biases and leaves the rest of the block alone"
else
    log_fail "setup still replaces the whole profile block" "$WALKTHROUGH"
fi

CONCEPTS="$ROOT_DIR/docs/getting-started/concepts.md"
stale_concepts=$(grep -nE 'DISC|Dispersion' "$CONCEPTS")
if [[ -z "$stale_concepts" ]] && grep -qF '~/.claude/.craft-config.yml' "$CONCEPTS"; then
    log_pass "concepts: the bias section names the global file and no DISC profiling"
else
    log_fail "concepts bias section" "stale: ${stale_concepts:-none}, global file named: $(grep -cF '~/.claude/.craft-config.yml' "$CONCEPTS")"
fi

# --- The default flow starts from an existing project file (CR-450) -----------
# Situational Init went straight to Step A and its four questions with no look
# at a `.craft-config.yml` already there, so a re-run asked everything again and
# a rewrite dropped the rule overrides. The Step A example also showed a commit
# count the command cannot print: it reads at most LOG_LIMIT commits.
EXISTING_REGION=$(awk '/^## Situational Init/ {on=1} /^### Step A/ {exit} on' "$SETUP_CMD")
if grep -q '^### ' <<< "$EXISTING_REGION"; then
    log_pass "the default flow starts with a step for an existing project file"
else
    log_fail "existing project file step" "no ### heading between '## Situational Init' and '### Step A'"
fi

MISSING=""
for needle in '.craft-config.yml' 'v: 4' '](#the-configuration-file-v4)' 'AskUserQuestion' 'rules:' \
              '.craftsman-baseline.json' 'already taken' '](#when-a-config-write-is-refused)' 'Step A' 'migrat'; do
    [[ "$EXISTING_REGION" == *"$needle"* ]] || MISSING+="[$needle] "
done
grep -qi 'nothing is written' <<< "$EXISTING_REGION" || MISSING+="[nothing is written] "
if [[ -z "$MISSING" ]]; then
    log_pass "that step validates, reads back, asks what changes, keeps untouched keys and the baseline"
else
    log_fail "existing project file step" "missing: $MISSING"
fi

NOTHING_BULLET=$(grep -F -- '- **Nothing**' <<< "$EXISTING_REGION")
if grep -qi 'no project file is written' <<< "$NOTHING_BULLET" && grep -qF 'only write' <<< "$NOTHING_BULLET"; then
    log_pass "the nothing answer writes no project file and names the baseline as its only write"
else
    log_fail "nothing answer" "the bullet does not scope 'nothing is written' against the baseline: $NOTHING_BULLET"
fi

UNMAPPED=""
for value in 'strictness: strict' 'strictness: relaxed' 'no `guided` line'; do
    [[ "$EXISTING_REGION" == *"$value"* ]] || UNMAPPED+="[$value] "
done
if [[ -z "$UNMAPPED" ]]; then
    log_pass "every strictness and guided value of the current file maps to a flag"
else
    log_fail "flag derivation" "no mapping for: $UNMAPPED"
fi

# --- A stage nobody asked about opens no exchange (CR-459) -------------------
# The bullet mapped a `strictness: moderate` line to `--stage prototype` even
# when question 2 was not asked. Once a baseline is taken, setup-config ranks
# `moderate` below the derived `strict` and prints `lowers strictness:`, so a
# re-run changing only the guidance asked to lower a line item 4 keeps as is.
STAGE_SENTENCES=$(grep -F -- '- **Question 2 or 4**' <<< "$EXISTING_REGION" | sed 's/\. /.\n/g')
PRODUCTION_SENTENCE=$(grep -F -- '--stage production' <<< "$STAGE_SENTENCES")
LOWERS_SENTENCE=$(grep -F 'lowers strictness:' <<< "$STAGE_SENTENCES")
if ! grep -qF -- '--stage prototype' <<< "$STAGE_SENTENCES" \
    && grep -qF 'strictness: moderate' <<< "$PRODUCTION_SENTENCE" \
    && grep -qF 'question 2 is not asked' <<< "$PRODUCTION_SENTENCE" \
    && grep -qF 'question 2 is asked' <<< "$LOWERS_SENTENCE"; then
    log_pass "a stage not asked is always production, and only question 2 opens the lowers strictness exchange"
else
    log_fail "stage not asked" "production: '${PRODUCTION_SENTENCE}' exchange: '${LOWERS_SENTENCE}'"
fi

LOG_LIMIT=$(sed -n 's/^LOG_LIMIT = \([0-9][0-9]*\).*/\1/p' "$ROOT_DIR/hooks/lib/conventions.py")
STEP_A_REGION=$(awk '/^### Step A/ {on=1} /^### Step B/ {exit} on' "$SETUP_CMD")
STEP_A_JSON=$(awk '/^```json/ {on=1; next} on && /^```/ {exit} on' <<< "$STEP_A_REGION")
if printf '%s' "$STEP_A_JSON" | python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin)["commit_count"] <= int(sys.argv[1]) else 1)' "${LOG_LIMIT:-0}" 2>/dev/null; then
    log_pass "the commit_count example is a value the command can print"
else
    log_fail "commit_count example" "example '$STEP_A_JSON' against LOG_LIMIT '${LOG_LIMIT}'"
fi

STEP_A_PROSE=$(awk '/^```/ {fence=!fence; next} !fence' <<< "$STEP_A_REGION")
if [[ -n "$LOG_LIMIT" ]] && grep 'commit_count' <<< "$STEP_A_PROSE" | grep -qw "$LOG_LIMIT"; then
    log_pass "Step A says the count stops at the log limit"
else
    log_fail "Step A count limit" "no prose line names commit_count and ${LOG_LIMIT}"
fi

test_summary
