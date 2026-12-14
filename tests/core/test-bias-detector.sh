#!/usr/bin/env bash
# =============================================================================
# Bias Detector Tests (data-driven, ADR-0030)
# Behavior cases live in tests/fixtures/bias/<lang>.cases; adding a language
# to the detector means adding a conf file and a cases file, no code here.
# Fixture grammar:
#   expect|<CATEGORY>|curated|<prompt>   JSON systemMessage carries the label
#   expect|<CATEGORY>|signal|<prompt>    plain-stdout note carries the slug
#   silent|<prompt>                      hook prints nothing
# Prompts must not contain | " or \ (field separator and JSON framing).
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
FIXTURES_DIR="$ROOT_DIR/tests/fixtures/bias"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

# The global file can carry a `profile: biases` block that filters categories
# (CR-447). The data-driven cases below assume every category runs, so they
# read an empty global layer, never the developer's real file.
EMPTY_GLOBAL_DIR="$CLAUDE_PLUGIN_DATA/empty-global"
mkdir -p "$EMPTY_GLOBAL_DIR"
export CRAFTSMAN_GLOBAL_CONFIG_DIR="$EMPTY_GLOBAL_DIR"

run_bias() {
    local prompt="$1"
    local output
    output=$(echo "{\"prompt\":\"$prompt\"}" | bash "$ROOT_DIR/hooks/bias-detector.sh" 2>/dev/null)
    local exit_code=$?
    echo "$exit_code|$output"
}

label_for() {
    case "$1" in
        ACCELERATION)    printf 'Acceleration' ;;
        SCOPE_CREEP)     printf 'Scope Creep' ;;
        OVER_OPT)        printf 'Over-Optimization' ;;
        DOMAIN_MODELING) printf 'Domain Modeling' ;;
        *)               printf 'UNKNOWN' ;;
    esac
}

slug_for() {
    case "$1" in
        ACCELERATION)    printf 'acceleration' ;;
        SCOPE_CREEP)     printf 'scope_creep' ;;
        OVER_OPT)        printf 'over_optimization' ;;
        DOMAIN_MODELING) printf 'domain_modeling' ;;
        *)               printf 'unknown' ;;
    esac
}

assert_curated_case() {
    local category="$1" prompt="$2" lang="$3"
    local result exit_code output label
    result=$(run_bias "$prompt")
    exit_code="${result%%|*}"
    output="${result#*|}"
    label=$(label_for "$category")
    if [[ "$exit_code" == "0" ]] \
        && echo "$output" | jq -e .systemMessage >/dev/null 2>&1 \
        && echo "$output" | grep -qi "$label"; then
        log_pass "$lang curated $category: '$prompt'"
    else
        log_fail "$lang curated $category: '$prompt'" "exit=$exit_code output=$output"
    fi
}

assert_signal_case() {
    local category="$1" prompt="$2" lang="$3"
    local result exit_code output slug
    result=$(run_bias "$prompt")
    exit_code="${result%%|*}"
    output="${result#*|}"
    slug=$(slug_for "$category")
    if [[ "$exit_code" == "0" ]] \
        && echo "$output" | grep -q "Bias signal (${slug}" \
        && ! echo "$output" | jq -e . >/dev/null 2>&1; then
        log_pass "$lang signal $category: '$prompt'"
    else
        log_fail "$lang signal $category: '$prompt'" "exit=$exit_code output=$output"
    fi
}

assert_silent_case() {
    local prompt="$1" lang="$2"
    local result exit_code output
    result=$(run_bias "$prompt")
    exit_code="${result%%|*}"
    output="${result#*|}"
    if [[ "$exit_code" == "0" && -z "$output" ]]; then
        log_pass "$lang silent: '$prompt'"
    else
        log_fail "$lang silent: '$prompt'" "exit=$exit_code output=$output"
    fi
}

dispatch_expect_line() {
    local category="$1" tier="$2" prompt="$3" lang="$4"
    case "$tier" in
        curated) assert_curated_case "$category" "$prompt" "$lang" ;;
        signal)  assert_signal_case "$category" "$prompt" "$lang" ;;
        *)       log_fail "$lang fixture line" "unknown tier '$tier'" ;;
    esac
}

run_case_file() {
    local cases_file="$1"
    local lang kind f2 f3 f4
    lang=$(basename "$cases_file" .cases)
    while IFS='|' read -r kind f2 f3 f4; do
        [[ -z "$kind" ]] && continue
        case "$kind" in
            \#*)    continue ;;
            expect) dispatch_expect_line "$f2" "$f3" "$f4" "$lang" ;;
            silent) assert_silent_case "$f2" "$lang" ;;
            *)      log_fail "$lang fixture line" "unknown kind '$kind'" ;;
        esac
    done < "$cases_file"
}

echo ""
echo "=== Bias Detector Tests (data-driven) ==="

found_any=false
for cases_file in "$FIXTURES_DIR"/*.cases; do
    [[ -f "$cases_file" ]] || continue
    found_any=true
    echo ""
    echo "--- $(basename "$cases_file") ---"
    run_case_file "$cases_file"
done

if [[ "$found_any" == "false" ]]; then
    log_fail "fixture discovery" "no .cases file under $FIXTURES_DIR; a silent suite proves nothing"
fi

# =============================================================================
# Signal tier behavior (controlled pattern dir via CRAFTSMAN_BIAS_PATTERNS_DIR)
# =============================================================================
echo ""
echo "--- Signal tier ---"

SIGNAL_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bias-signal-fixtures.XXXXXX")
trap 'rm -rf "$SIGNAL_DIR"; cleanup_test_env' EXIT

cat > "$SIGNAL_DIR/en.conf" <<'EOF'
BIAS_REGISTERED_LANGS+=("en")
BIAS_EN_MODE="curated"
BIAS_EN_ACCELERATION="just do it"
EOF

cat > "$SIGNAL_DIR/xx.conf" <<'EOF'
BIAS_REGISTERED_LANGS+=("xx")
BIAS_XX_MODE="signal"
BIAS_XX_ACCELERATION="xx-hurry|Xx-hurry"
BIAS_XX_DOMAIN_MODELING="xx-entity"
EOF

run_bias_dir() {
    local prompt="$1"
    local output
    output=$(echo "{\"prompt\":\"$prompt\"}" \
        | CRAFTSMAN_BIAS_PATTERNS_DIR="$SIGNAL_DIR" bash "$ROOT_DIR/hooks/bias-detector.sh" 2>/dev/null)
    echo "$?|$output"
}

result=$(run_bias_dir "please xx-hurry with this task")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | grep -q 'Bias signal (acceleration): lexeme "xx-hurry"' \
    && ! echo "$output" | jq -e . >/dev/null 2>&1; then
    log_pass "signal hit emits plain-stdout note with slug and lexeme"
else
    log_fail "signal hit should emit adjudication note" "exit=$exit_code output=$output"
fi

# The note names ONE lexeme: the first match of the first matching line. A
# line with two hits must not leak the second one into the note, line break
# included.
result=$(run_bias_dir "a calm first line\\nthen xx-hurry, and Xx-hurry again")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | grep -q 'lexeme "xx-hurry" suggests' \
    && ! echo "$output" | grep -q 'Xx-hurry'; then
    log_pass "signal note names only the first lexeme of the first matching line"
else
    log_fail "signal note should name one lexeme" "exit=$exit_code output=$output"
fi

result=$(run_bias_dir "just do it and also xx-hurry")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | jq -e .systemMessage >/dev/null 2>&1 \
    && ! echo "$output" | grep -q "Bias signal ("; then
    log_pass "curated warning wins: JSON only, no signal note (exclusive formats)"
else
    log_fail "curated must suppress every signal note" "exit=$exit_code output=$output"
fi

result=$(run_bias_dir "a perfectly clean prompt")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" && -z "$output" ]]; then
    log_pass "clean prompt emits nothing from either tier"
else
    log_fail "clean prompt should be silent" "exit=$exit_code output=$output"
fi

result=$(run_bias_dir "we should xx-entity here")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | grep -q "Bias signal (domain_modeling)"; then
    log_pass "signal domain_modeling emits note when design_used flag is absent"
else
    log_fail "signal domain_modeling should note without design session" "exit=$exit_code output=$output"
fi

# =============================================================================
# French acceleration and the product name (CR-477). "Claude Code directement"
# compares the plugin with the bare host and asks for no shortcut, yet the
# alternative `[Cc]ode direct` matched inside it. Each phrase below is checked
# for its lexeme, not only its slug: "on code direct, pas le temps" also hits
# through "pas le temps", which would prove nothing about "code direct".
# =============================================================================
echo ""
echo "--- French acceleration: the product name (CR-477) ---"

PRODUCT_NAME_PROMPTS=(
    "Claude Code directement"
    "Claude Code direct"
    "que le plugin sait mieux que Claude Code directement agir dans du legacy code"
)

# Red control: the alternative this CR replaced fires on the product name, so
# the silent assertions below can fail.
OLD_FR_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bias-fr-old.XXXXXX")
cat > "$OLD_FR_DIR/fr.conf" <<'EOF'
BIAS_REGISTERED_LANGS+=("fr")
BIAS_FR_MODE="signal"
BIAS_FR_ACCELERATION="[Cc]ode direct"
EOF
result=$(echo '{"prompt":"Claude Code directement"}' \
    | CRAFTSMAN_BIAS_PATTERNS_DIR="$OLD_FR_DIR" bash "$ROOT_DIR/hooks/bias-detector.sh" 2>/dev/null)
rm -rf "$OLD_FR_DIR"
if echo "$result" | grep -q 'Bias signal (acceleration): lexeme "Code direct"'; then
    log_pass "red control: the former [Cc]ode direct fires on 'Claude Code directement'"
else
    log_fail "red control: the former pattern should fire on the product name" "output=$result"
fi

for prompt in "${PRODUCT_NAME_PROMPTS[@]}"; do
    assert_silent_case "$prompt" "fr product name"
done

assert_code_direct_signal() {
    local prompt="$1" lexeme="$2" result exit_code output
    result=$(run_bias "$prompt")
    exit_code="${result%%|*}"
    output="${result#*|}"
    if [[ "$exit_code" == "0" ]] \
        && echo "$output" | grep -q "Bias signal (acceleration): lexeme \"${lexeme}\""; then
        log_pass "fr acceleration on '${lexeme}': '$prompt'"
    else
        log_fail "fr acceleration on '${lexeme}': '$prompt'" "exit=$exit_code output=$output"
    fi
}

assert_code_direct_signal "code direct" "code direct"
assert_code_direct_signal "on code direct, pas le temps" "code direct"
assert_code_direct_signal "code direct sans tests" "code direct"
assert_code_direct_signal "le code direct" "code direct"
assert_code_direct_signal "Code direct sans tests" "Code direct"

# =============================================================================
# Profile filter (CR-447): `profile: biases` in the global file selects the
# categories. Each silent case has its listed twin, so the filter is seen
# both ways.
# =============================================================================
echo ""
echo "--- Profile filter ---"

PROFILE_DIR="$CLAUDE_PLUGIN_DATA/profile-global"
mkdir -p "$PROFILE_DIR"

run_bias_profile() { # <global file content> <prompt>: exit|stdout, stderr in $PROFILE_DIR/stderr
    local output
    printf '%b' "$1" > "$PROFILE_DIR/.craft-config.yml"
    output=$(echo "{\"prompt\":\"$2\"}" \
        | CRAFTSMAN_GLOBAL_CONFIG_DIR="$PROFILE_DIR" CRAFTSMAN_BIAS_PATTERNS_DIR="$SIGNAL_DIR" \
            bash "$ROOT_DIR/hooks/bias-detector.sh" 2>"$PROFILE_DIR/stderr")
    echo "$?|$output"
}

result=$(run_bias_profile 'profile:\n  biases:\n    - scope_creep\n' "just do it")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" && -z "$output" ]]; then
    log_pass "profile filter: a curated bias left out of the list is silent"
else
    log_fail "profile filter: deselected curated bias should be silent" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases:\n    - scope_creep\n    - acceleration\n' "just do it")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | jq -e '.systemMessage | test("Acceleration")' >/dev/null 2>&1; then
    log_pass "profile filter: the curated warning comes back once the bias is listed"
else
    log_fail "profile filter: listed curated bias should warn" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases:\n    - scope_creep\n' "please xx-hurry with this task")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && ! echo "$output" | grep -q 'Bias signal (acceleration'; then
    log_pass "profile filter: a signal bias left out of the list adds no note"
else
    log_fail "profile filter: deselected signal bias should add no note" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases:\n    - acceleration\n' "please xx-hurry with this task")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | grep -q 'Bias signal (acceleration): lexeme "xx-hurry"'; then
    log_pass "profile filter: the signal note comes back once the bias is listed"
else
    log_fail "profile filter: listed signal bias should add its note" "exit=$exit_code output=$output"
fi

PROFILE_PROJECT="$CLAUDE_PLUGIN_DATA/profile-project"
mkdir -p "$PROFILE_PROJECT"
printf 'profile:\n  biases: [scope_creep]\n' > "$PROFILE_PROJECT/.craft-config.yml"
output=$(cd "$PROFILE_PROJECT" && echo '{"prompt":"just do it"}' \
    | CRAFTSMAN_GLOBAL_CONFIG_DIR="$EMPTY_GLOBAL_DIR" CRAFTSMAN_BIAS_PATTERNS_DIR="$SIGNAL_DIR" \
        bash "$ROOT_DIR/hooks/bias-detector.sh" 2>/dev/null)
if echo "$output" | jq -e '.systemMessage | test("Acceleration")' >/dev/null 2>&1; then
    log_pass "profile filter: a project file cannot deselect a bias"
else
    log_fail "profile filter: the project file must change nothing" "output=$output"
fi

result=$(run_bias_profile 'hooks:\n  disabled: []\n' "just do it")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | jq -e '.systemMessage | test("Acceleration")' >/dev/null 2>&1; then
    log_pass "profile filter: a global file without a profile block keeps every category"
else
    log_fail "profile filter: no profile block keeps every category" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases:\n    - acceleration\n' "we should xx-entity here")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" ]] && echo "$output" | grep -q 'Bias signal (domain_modeling)'; then
    log_pass "profile filter: the domain-modeling check is never filtered"
else
    log_fail "profile filter: domain modeling must not be filtered" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases: [scope_creep]\n' "just do it")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" && -z "$output" ]]; then
    log_pass "profile filter: the inline list form filters too"
else
    log_fail "profile filter: inline list should filter" "exit=$exit_code output=$output"
fi

result=$(run_bias_profile 'profile:\n  biases:\n    - dispersion\n' "just do it")
exit_code="${result%%|*}"; output="${result#*|}"
if [[ "$exit_code" == "0" && -z "$output" && ! -s "$PROFILE_DIR/stderr" ]]; then
    log_pass "profile filter: an id the detector does not know is ignored, never an error"
else
    log_fail "profile filter: unknown id should be ignored quietly" "exit=$exit_code output=$output stderr=$(cat "$PROFILE_DIR/stderr")"
fi

# =============================================================================
# Exit code must ALWAYS be 0 (non-blocking hook), whatever the prompt
# =============================================================================
echo ""
echo "--- Exit Code Safety ---"

for prompt in "fais ça vite" "et aussi" "abstraire" "crée une entité User" "normal prompt"; do
    result=$(run_bias "$prompt")
    exit_code="${result%%|*}"
    if [[ "$exit_code" == "0" ]]; then
        log_pass "Exit 0 for: '$prompt'"
    else
        log_fail "Must always exit 0" "got exit $exit_code for '$prompt'"
    fi
done

test_summary
