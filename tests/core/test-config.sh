#!/usr/bin/env bash
# =============================================================================
# Config Resolution Library Tests
# Tests config.sh with TDD: default values, env var overrides, .craft-config.yml
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

source "$ROOT_DIR/hooks/lib/config.sh"

# Use temp dir for isolation
TEST_DIR=$(mktemp -d "/tmp/craftsman-config-tests.XXXXXX")
mkdir -p "$TEST_DIR"
ORIGINAL_PWD="$PWD"
cd "$TEST_DIR"

# Sandbox HOME so a developer's real ~/.claude/.craft-config.yml can never
# leak into these tests (config.sh reads ${HOME}/.claude/.craft-config.yml)
ORIGINAL_HOME="$HOME"
export HOME="$TEST_DIR/home"
mkdir -p "$HOME/.claude"

# Clean env before each test section
unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true

# Sections run as plain functions called in the original order: state is
# shared on purpose (exports and files carry between sections exactly as
# they did when the file was one linear script).

# =============================================================================
# 1. Default values (no config, no env vars)
# =============================================================================
test_default_values() {
    echo ""
    echo "=== Default Values ==="

    # Ensure no config file and no env vars
    rm -f "$TEST_DIR/.craft-config.yml"
    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true

    result=$(config_strictness)
    if [[ "$result" == "strict" ]]; then
        log_pass "Default strictness is 'strict'"
    else
        log_fail "Default strictness should be 'strict'" "got '$result'"
    fi

    result=$(config_stack)
    if [[ "$result" == "fullstack" ]]; then
        log_pass "Default stack is 'fullstack'"
    else
        log_fail "Default stack should be 'fullstack'" "got '$result'"
    fi
}

# =============================================================================
# 2. CLAUDE_PLUGIN_OPTION env var overrides defaults
# =============================================================================
# Claude Code exports the option key UPPERCASED (CLAUDE_PLUGIN_OPTION_STRICTNESS);
# the lowercase form below is what this suite and CI's internal export use.
# Both must reach the reader, the exported one first.
test_env_var_uppercase() {
    echo ""
    echo "=== Env Var, the spelling Claude Code exports ==="

    rm -f "$TEST_DIR/.craft-config.yml"
    unset CLAUDE_PLUGIN_OPTION_strictness CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
    export CLAUDE_PLUGIN_OPTION_STRICTNESS="moderate"
    export CLAUDE_PLUGIN_OPTION_STACK="python"

    result=$(config_strictness)
    if [[ "$result" == "moderate" ]]; then
        log_pass "CLAUDE_PLUGIN_OPTION_STRICTNESS (uppercased, as exported) reaches config_strictness"
    else
        log_fail "uppercase strictness option" "got '$result', expected 'moderate'"
    fi
    result=$(config_stack)
    if [[ "$result" == "python" ]]; then
        log_pass "CLAUDE_PLUGIN_OPTION_STACK reaches config_stack"
    else
        log_fail "uppercase stack option" "got '$result', expected 'python'"
    fi
    unset CLAUDE_PLUGIN_OPTION_STRICTNESS CLAUDE_PLUGIN_OPTION_STACK 2>/dev/null || true
}

test_env_var_overrides() {
    echo ""
    echo "=== Env Var Overrides ==="

    rm -f "$TEST_DIR/.craft-config.yml"

    export CLAUDE_PLUGIN_OPTION_strictness="relaxed"
    export CLAUDE_PLUGIN_OPTION_stack="react"

    result=$(config_strictness)
    if [[ "$result" == "relaxed" ]]; then
        log_pass "CLAUDE_PLUGIN_OPTION_strictness=relaxed overrides default"
    else
        log_fail "Env var strictness override" "got '$result', expected 'relaxed'"
    fi

    result=$(config_stack)
    if [[ "$result" == "react" ]]; then
        log_pass "CLAUDE_PLUGIN_OPTION_stack=react overrides default"
    else
        log_fail "Env var stack override" "got '$result', expected 'react'"
    fi

    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
}

# =============================================================================
# 3. .craft-config.yml overrides env var (highest priority)
# =============================================================================
test_project_config_precedence() {
    echo ""
    echo "=== .craft-config.yml Overrides Env Var ==="

    export CLAUDE_PLUGIN_OPTION_strictness="relaxed"
    export CLAUDE_PLUGIN_OPTION_stack="react"

    cat > "$TEST_DIR/.craft-config.yml" <<'YAML'
strictness: moderate
stack: symfony
YAML

    result=$(config_strictness)
    if [[ "$result" == "moderate" ]]; then
        log_pass ".craft-config.yml strictness overrides env var"
    else
        log_fail ".craft-config.yml should override env var strictness" "got '$result', expected 'moderate'"
    fi

    result=$(config_stack)
    if [[ "$result" == "symfony" ]]; then
        log_pass ".craft-config.yml stack overrides env var"
    else
        log_fail ".craft-config.yml should override env var stack" "got '$result', expected 'symfony'"
    fi

    rm -f "$TEST_DIR/.craft-config.yml"
    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
}

# =============================================================================
# 3b. Global config fallback (~/.claude/.craft-config.yml)
# =============================================================================
test_global_config_applies() {
    echo ""
    echo "=== Global Config Fallback ==="

    GLOBAL_CONFIG="$HOME/.claude/.craft-config.yml"

    # Global-only value resolves (no PWD file, no env var)
    rm -f "$TEST_DIR/.craft-config.yml"
    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true

    cat > "$GLOBAL_CONFIG" <<'YAML'
strictness: moderate
stack: symfony
YAML

    result=$(config_strictness)
    if [[ "$result" == "moderate" ]]; then
        log_pass "Global config strictness applies when nothing else is set"
    else
        log_fail "Global config strictness should apply" "got '$result', expected 'moderate'"
    fi

    result=$(config_stack)
    if [[ "$result" == "symfony" ]]; then
        log_pass "Global config stack applies when nothing else is set"
    else
        log_fail "Global config stack should apply" "got '$result', expected 'symfony'"
    fi
}

# Continues on the state test_global_config_applies left behind: the global
# file is still in place, which is exactly what the precedence checks need.
test_global_config_overridden() {
    # Env var overrides global config (explicit plugin config wins)
    export CLAUDE_PLUGIN_OPTION_strictness="relaxed"

    result=$(config_strictness)
    if [[ "$result" == "relaxed" ]]; then
        log_pass "Env var overrides global config"
    else
        log_fail "Env var should override global config" "got '$result', expected 'relaxed'"
    fi

    # PWD config overrides global config
    cat > "$TEST_DIR/.craft-config.yml" <<'YAML'
strictness: strict
YAML

    result=$(config_strictness)
    if [[ "$result" == "strict" ]]; then
        log_pass "PWD config overrides global config and env var"
    else
        log_fail "PWD config should override global config" "got '$result', expected 'strict'"
    fi
}

test_global_config_fills_missing_keys() {
    # Global fills only the keys the higher sources leave unset
    result=$(config_stack)
    if [[ "$result" == "symfony" ]]; then
        log_pass "Global config fills keys missing from PWD config"
    else
        log_fail "Global config should fill missing keys" "got '$result', expected 'symfony'"
    fi

    rm -f "$TEST_DIR/.craft-config.yml" "$GLOBAL_CONFIG"
    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
}

test_default_values
test_env_var_overrides
test_env_var_uppercase
test_project_config_precedence
test_global_config_applies
test_global_config_overridden
test_global_config_fills_missing_keys

# =============================================================================
# 4. Stack helpers
# =============================================================================
test_stack_resolution() {
    echo ""
    echo "=== Stack Helpers ==="

    # The stack resolves; it no longer decides which language is checked.
    # `config_php_enabled` and `config_ts_enabled` answered "PHP checks off"
    # for stack=react while PHP files were being refused (#35), so they are
    # gone rather than kept as a helper waiting for a caller to mislead.
    export CLAUDE_PLUGIN_OPTION_stack="react"
    unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
    rm -f "$TEST_DIR/.craft-config.yml"
    if [[ "$(config_stack)" == "react" ]]; then
        log_pass "config_stack resolves the plugin option"
    else
        log_fail "config_stack resolves the plugin option" "got '$(config_stack)'"
    fi
    if ! type config_php_enabled >/dev/null 2>&1 && ! type config_ts_enabled >/dev/null 2>&1; then
        log_pass "no helper claims a language is switched off by the stack"
    else
        log_fail "no helper claims a language is switched off by the stack" \
            "config_php_enabled or config_ts_enabled still defined"
    fi
    unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
}

# =============================================================================




test_stack_resolution
# =============================================================================
# =============================================================================
# =============================================================================
# 7. Sentry config (config_sentry_org): the plugin option, else the GLOBAL
#    file, never the project file (CR-453)
# =============================================================================
_sentry_reset() {
    rm -f "$TEST_DIR/.craft-config.yml" "$HOME/.claude/.craft-config.yml"
    unset CLAUDE_PLUGIN_OPTION_SENTRY_ORG CLAUDE_PLUGIN_OPTION_sentry_org CRAFTSMAN_GLOBAL_CONFIG_DIR 2>/dev/null || true
}

_sentry_expect() { # <expected> <case>: config_sentry_org prints <expected>
    local result
    result=$(config_sentry_org)
    if [[ "$result" == "$1" ]]; then
        log_pass "config_sentry_org, $2: '${1}'"
    else
        log_fail "config_sentry_org, $2" "expected '${1}', got '$result'"
    fi
}

test_sentry_defaults() {
    echo ""
    echo "=== Sentry Config ==="
    _sentry_reset
    _sentry_expect "" "no option, no file"
}

test_sentry_option_spellings() {
    _sentry_reset
    export CLAUDE_PLUGIN_OPTION_SENTRY_ORG="my-org"
    _sentry_expect "my-org" "exported (uppercase) option"
    _sentry_reset
    export CLAUDE_PLUGIN_OPTION_sentry_org="low-org"
    _sentry_expect "low-org" "lowercase option alone"
    _sentry_reset
}

test_sentry_project_file_ignored() {
    _sentry_reset
    printf 'sentry_org: yml-org\n' > "$TEST_DIR/.craft-config.yml"
    _sentry_expect "" "a project .craft-config.yml turns nothing on"
    _sentry_reset
}

test_sentry_global_file() {
    _sentry_reset
    printf 'sentry_org: global-org\n' > "$HOME/.claude/.craft-config.yml"
    _sentry_expect "global-org" "global file, no option"
    export CLAUDE_PLUGIN_OPTION_SENTRY_ORG="opt-org"
    _sentry_expect "opt-org" "the option wins over the global file"
    unset CLAUDE_PLUGIN_OPTION_SENTRY_ORG
    export CRAFTSMAN_GLOBAL_CONFIG_DIR=""
    _sentry_expect "" "global layer cleared (CRAFTSMAN_GLOBAL_CONFIG_DIR empty)"
    _sentry_reset
}

test_sentry_defaults
test_sentry_option_spellings
test_sentry_project_file_ignored
test_sentry_global_file

# =============================================================================
# Cleanup
# =============================================================================
cd "$ORIGINAL_PWD"
export HOME="$ORIGINAL_HOME"
unset CLAUDE_PLUGIN_OPTION_strictness 2>/dev/null || true
unset CLAUDE_PLUGIN_OPTION_stack 2>/dev/null || true
unset CLAUDE_PLUGIN_OPTION_sentry_org CLAUDE_PLUGIN_OPTION_SENTRY_ORG 2>/dev/null || true
# --- The one key that consents to running a cloned repository's code ---------
#
# `trust_project_tools` lets Level 2 run vendor/bin/phpstan and an eslint flat
# config, which is executable JavaScript by design. The parser was rewritten
# in-shell for speed, and three shapes had to be DECIDED rather than inherited
# from whatever a pipeline happened to do. Each is asserted, because a silent
# change here is a change to who may execute code on this machine.
CONSENT_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-consent.XXXXXX")
mkdir -p "$CONSENT_HOME/.claude"

_consent_says() {
    printf '%s' "$1" > "$CONSENT_HOME/.claude/.craft-config.yml"
    if HOME="$CONSENT_HOME" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_trust_project_tools"; then
        printf 'trusted'
    else
        printf 'inert'
    fi
}

for case_line in \
    'trust_project_tools: true|trusted|the canonical form' \
    'trust_project_tools: false|inert|an explicit false' \
    'trust_project_tools:true|inert|no space after the colon is not a YAML mapping' \
    'trust_project_tools: true # I trust this machine|trusted|a comment is not part of the value' \
    'trust_project_tools: "true"|trusted|a quoted value' \
    'other_key: true|inert|another key entirely'
do
    IFS='|' read -r line expected why <<< "$case_line"
    got=$(_consent_says "$line
")
    if [[ "$got" == "$expected" ]]; then
        log_pass "consent: $why ($expected)"
    else
        log_fail "consent: $why" "expected $expected, got $got"
    fi
done

# CRLF is the one shape that deliberately CHANGED. A CRLF file is valid YAML
# and the machine owner wrote it; the pipeline this replaced ignored the whole
# line, which is a user's own declaration silently dropped.
printf 'trust_project_tools: true\r\n' > "$CONSENT_HOME/.claude/.craft-config.yml"
if HOME="$CONSENT_HOME" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_trust_project_tools"; then
    log_pass "consent: a CRLF file is honoured, and this is a deliberate change"
else
    log_fail "consent: a CRLF file is honoured" "still ignored"
fi

# The same question for the external pack list, where the value is a path this
# plugin then loads code from.
EXTERNAL_PACK=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-extpack.XXXXXX")
printf 'packs:\r\n  external:\r\n    - path: %s\r\n' "$EXTERNAL_PACK" \
    > "$CONSENT_HOME/.claude/.craft-config.yml"
crlf_path=$(HOME="$CONSENT_HOME" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_external_packs")
if [[ "$crlf_path" == "$EXTERNAL_PACK" ]]; then
    log_pass "an external pack path survives CRLF without a stray carriage return"
else
    log_fail "an external pack path survives CRLF" "got '$crlf_path'"
fi

printf 'packs:\n  external:\n    - path: %s # my pack\n' "$EXTERNAL_PACK" \
    > "$CONSENT_HOME/.claude/.craft-config.yml"
commented_path=$(HOME="$CONSENT_HOME" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_external_packs")
if [[ "$commented_path" == "$EXTERNAL_PACK" ]]; then
    log_pass "and a trailing comment is not part of the path"
else
    log_fail "and a trailing comment is not part of the path" "got '$commented_path'"
fi

rm -rf "$CONSENT_HOME" "$EXTERNAL_PACK"

# --- preferred_tools: the workshop profile, read from the global file only ----
#
# A project file that could set it would put install pages of a cloned
# repository's choosing in front of the developer (CR-444).
PREF_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-prefs.XXXXXX")
PREF_PROJECT=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-prefs-project.XXXXXX")
mkdir -p "$PREF_HOME/.claude"

_prefs_read() { # <function> [key]: what the reader prints from the project directory
    (cd "$PREF_PROJECT" && HOME="$PREF_HOME" env -u CRAFTSMAN_GLOBAL_CONFIG_DIR \
        bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; $1 ${2:-}")
}

printf 'preferred_tools:\n  php: ["PHPStan", "composer audit"]\n' > "$PREF_HOME/.claude/.craft-config.yml"
got=$(_prefs_read config_preferred_tools php)
if [[ "$got" == $'PHPStan\ncomposer audit' ]]; then
    log_pass "preferred_tools: one tool per line, a space inside a name kept"
else
    log_fail "preferred_tools: one tool per line" "got '$got'"
fi

rm -f "$PREF_HOME/.claude/.craft-config.yml"
printf 'preferred_tools:\n  php: ["PHPStan"]\n' > "$PREF_PROJECT/.craft-config.yml"
got="$(_prefs_read config_preferred_tools php)$(_prefs_read config_preferred_tool_keys)"
if [[ -z "$got" ]]; then
    log_pass "preferred_tools: a project file alone is never read"
else
    log_fail "preferred_tools: a project file alone is never read" "got '$got'"
fi

printf 'preferred_tools:\n  php: ["Psalm"]\n' > "$PREF_PROJECT/.craft-config.yml"
printf 'preferred_tools:\n  php: ["PHPStan"]\n' > "$PREF_HOME/.claude/.craft-config.yml"
got=$(_prefs_read config_preferred_tools php)
if [[ "$got" == "PHPStan" ]]; then
    log_pass "preferred_tools: the global file wins, the project file is ignored"
else
    log_fail "preferred_tools: the global file wins" "got '$got'"
fi

got=$(cd "$PREF_PROJECT" && HOME="$PREF_HOME" CRAFTSMAN_GLOBAL_CONFIG_DIR='' \
    bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_preferred_tools php; config_preferred_tool_keys")
if [[ -z "$got" ]]; then
    log_pass "preferred_tools: a cleared global layer reads nothing"
else
    log_fail "preferred_tools: a cleared global layer reads nothing" "got '$got'"
fi

printf "preferred_tools:\r\n  php: [\"PHPStan\", 'PhpMetrics'] # mine\r\n  security: [gitleaks]\r\nhooks:\r\n  disabled: []\r\n" \
    > "$PREF_HOME/.claude/.craft-config.yml"
got=$(_prefs_read config_preferred_tools php)
if [[ "$got" == $'PHPStan\nPhpMetrics' ]]; then
    log_pass "preferred_tools: CRLF, quotes and a trailing comment are not part of a tool"
else
    log_fail "preferred_tools: CRLF, quotes and a trailing comment" "got '$(printf '%s' "$got" | od -c | head -3)'"
fi

got=$(_prefs_read config_preferred_tool_keys)
if [[ "$got" == $'php\nsecurity' ]]; then
    log_pass "preferred_tools: the keys of the block, in file order, and no key after it"
else
    log_fail "preferred_tools: the keys of the block" "got '$got'"
fi

rm -rf "$PREF_HOME" "$PREF_PROJECT"

# --- profile: biases, the categories the bias detector checks (CR-447) --------
#
# Global file only: a cloned repository may not decide which warnings its
# developer sees.
BIAS_HOME=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-biases.XXXXXX")
BIAS_PROJECT=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-biases-project.XXXXXX")
mkdir -p "$BIAS_HOME/.claude"

_biases_read() { # what config_profile_biases prints, then its status, from the project directory
    (cd "$BIAS_PROJECT" && HOME="$BIAS_HOME" env -u CRAFTSMAN_GLOBAL_CONFIG_DIR \
        bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_profile_biases; echo \"rc=\$?\"")
}

printf 'profile:\n  name: "A"\n  disc_type: "DI"\n  biases:\n    - acceleration\n    - "scope_creep" # mine\nhooks:\n  disabled: []\n' \
    > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(_biases_read)
if [[ "$got" == $'acceleration\nscope_creep\nrc=0' ]]; then
    log_pass "profile biases: a block sequence, one id per line, quotes and comment removed"
else
    log_fail "profile biases: a block sequence" "got '$got'"
fi

printf "profile:\r\n  biases: ['acceleration', over_optimization]\r\n" > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(_biases_read)
if [[ "$got" == $'acceleration\nover_optimization\nrc=0' ]]; then
    log_pass "profile biases: an inline list with CRLF line ends"
else
    log_fail "profile biases: an inline list with CRLF" "got '$(printf '%s' "$got" | od -c | head -3)'"
fi

printf 'profile:\n  biases: []\n' > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(_biases_read)
if [[ "$got" == "rc=0" ]]; then
    log_pass "profile biases: an empty list prints nothing and still answers found"
else
    log_fail "profile biases: an empty list answers found" "got '$got'"
fi

printf 'profile:\n  name: "A"\n  disc_type: "DI"\n' > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(_biases_read)
if [[ "$got" == "rc=1" ]]; then
    log_pass "profile biases: a profile block without biases answers not found"
else
    log_fail "profile biases: no biases key answers not found" "got '$got'"
fi

rm -f "$BIAS_HOME/.claude/.craft-config.yml"
printf 'profile:\n  biases:\n    - acceleration\n' > "$BIAS_PROJECT/.craft-config.yml"
got=$(_biases_read)
if [[ "$got" == "rc=1" ]]; then
    log_pass "profile biases: a project file alone is never read"
else
    log_fail "profile biases: a project file alone is never read" "got '$got'"
fi

printf 'profile:\n  biases:\n    - acceleration\n' > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(cd "$BIAS_PROJECT" && HOME="$BIAS_HOME" CRAFTSMAN_GLOBAL_CONFIG_DIR='' \
    bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_profile_biases; echo \"rc=\$?\"")
if [[ "$got" == "rc=1" ]]; then
    log_pass "profile biases: a cleared global layer reads nothing"
else
    log_fail "profile biases: a cleared global layer reads nothing" "got '$got'"
fi

printf 'v: 4\nprofile:\n  name: "A"\n  disc_type: "DI"\n  biases:\n    - acceleration\n    - scope_creep\n    - over_optimization\n    - dispersion\n' \
    > "$BIAS_HOME/.claude/.craft-config.yml"
got=$(bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_validate '$BIAS_HOME/.claude/.craft-config.yml'; echo \"rc=\$?\"")
if [[ "$got" == "rc=0" ]]; then
    log_pass "profile biases: config_validate accepts an existing block, name, disc_type and dispersion kept"
else
    log_fail "profile biases: config_validate accepts the legacy block" "got '$got'"
fi

if jq -e '.properties.profile.properties.biases.items.enum == ["acceleration","scope_creep","over_optimization"] and .properties.profile["$comment"] == "global config only"' \
    "$ROOT_DIR/schemas/craft-config.schema.json" >/dev/null 2>&1; then
    log_pass "profile biases: the schema declares the three ids, global config only"
else
    log_fail "profile biases: the schema declares profile" "schemas/craft-config.schema.json"
fi

printf 'v: 4\nreview:\n  backend: codex-cli\n' > "$BIAS_PROJECT/review.craft-config.yml"
got=$(bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_validate '$BIAS_PROJECT/review.craft-config.yml'; echo \"rc=\$?\"")
if [[ "$got" == "rc=0" ]]; then
    log_pass "review backend: config_validate accepts a review block (CR-454)"
else
    log_fail "review backend: config_validate accepts a review block (CR-454)" "got '$got'"
fi

if jq -e '.properties.review.properties.backend.enum == ["auto","claude-cli","codex-cli","grok-cli","none"] and .properties.review.properties.backend.default == "auto" and .properties.review.additionalProperties == false and .properties.review["$comment"] == "global config only"' \
    "$ROOT_DIR/schemas/craft-config.schema.json" >/dev/null 2>&1; then
    log_pass "review backend: the schema declares the five backends, auto by default, global config only"
else
    log_fail "review backend: the schema declares review" "schemas/craft-config.schema.json"
fi

if jq -e '([.properties.zones.properties.legacy, .properties.zones.properties.clean] | all(.additionalProperties.enum == ["block","warn","ignore"])) and .properties.zones.additionalProperties == false and .properties.zones["$comment"] == "project config only"' \
    "$ROOT_DIR/schemas/craft-config.schema.json" >/dev/null 2>&1; then
    log_pass "zones: the schema declares legacy and clean, project config only"
else
    log_fail "zones: the schema declares zones" "schemas/craft-config.schema.json"
fi

rm -rf "$BIAS_HOME" "$BIAS_PROJECT"

rm -rf "$TEST_DIR"

test_summary
