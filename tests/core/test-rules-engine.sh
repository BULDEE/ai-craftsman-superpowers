#!/usr/bin/env bash
# =============================================================================
# Rules Engine Tests
# Tests rules-engine.sh: 3-level config inheritance, custom rules, directory
# overrides, strictness fallback, and validation.
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [[ "$actual" == "$expected" ]]; then
        log_pass "$label"
    else
        log_fail "$label" "expected '$expected', got '$actual'"
    fi
}

assert_contains() {
    local label="$1" needle="$2" haystack="$3"
    if echo "$haystack" | grep -qF "$needle"; then
        log_pass "$label"
    else
        log_fail "$label" "expected to contain '$needle' in '$haystack'"
    fi
}

source "$ROOT_DIR/hooks/lib/rules-engine.sh"

# Temp dirs for test isolation
TEST_DIR=$(mktemp -d "/tmp/craftsman-rules-tests.XXXXXX")
GLOBAL_DIR="$TEST_DIR/global"
PROJECT_DIR="$TEST_DIR/project"
mkdir -p "$GLOBAL_DIR" "$PROJECT_DIR"

# =============================================================================
# 1. Builtin rule defaults (strict mode)
# =============================================================================
echo ""
echo "=== 1. Builtin Rule Defaults (strict mode) ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
YAML

rules_init "$PROJECT_DIR"

assert_eq "PHP001 defaults to block in strict" "block" "$(rules_severity "PHP001")"
assert_eq "TS001 defaults to block in strict" "block" "$(rules_severity "TS001")"
assert_eq "LAYER001 defaults to block in strict" "block" "$(rules_severity "LAYER001")"
assert_eq "WARN001 defaults to warn in strict" "warn" "$(rules_severity "WARN001")"
assert_eq "PHP005 defaults to warn in strict" "warn" "$(rules_severity "PHP005")"

# =============================================================================
# 2. Project config overrides defaults
# =============================================================================
echo ""
echo "=== 2. Project Config Overrides Defaults ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  PHP001: warn
  TS001: ignore
  LAYER001: warn
YAML

rules_init "$PROJECT_DIR"

assert_eq "PHP001 overridden to warn" "warn" "$(rules_severity "PHP001")"
assert_eq "TS001 overridden to ignore" "ignore" "$(rules_severity "TS001")"
assert_eq "LAYER001 overridden to warn" "warn" "$(rules_severity "LAYER001")"
assert_eq "PHP002 still defaults to block (strict)" "block" "$(rules_severity "PHP002")"

# =============================================================================
# 3. Directory-level overrides (.craft-rules.yml)
# =============================================================================
echo ""
echo "=== 3. Directory-Level Overrides ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  PHP002: block
YAML

mkdir -p "$PROJECT_DIR/src/Infrastructure"
cat > "$PROJECT_DIR/src/Infrastructure/.craft-rules.yml" <<'YAML'
rules:
  PHP002: ignore
  LAYER001: warn
YAML

rules_init "$PROJECT_DIR"

# Project-level rule
assert_eq "PHP002 is block at project level" "block" "$(rules_severity "PHP002")"

# Directory override via file path
assert_eq "PHP002 is ignore in Infrastructure dir" "ignore" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/SomeRepo.php" "PHP002")"
assert_eq "LAYER001 is warn in Infrastructure dir" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/SomeRepo.php" "LAYER001")"

# Non-overridden rule uses project default
assert_eq "PHP001 still block in Infrastructure dir" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/SomeRepo.php" "PHP001")"

# File not in Infrastructure uses project default
assert_eq "PHP002 is block outside Infrastructure" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Domain/Entity.php" "PHP002")"

# A long setup, a six-argument fixture builder and a nested data literal are
# the normal shape of a test, and a credential in a fixture is a fixture. Those
# rules degrade to warn there, and only there.
assert_eq "SEC001 still blocks in production code" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/Client.php" "SEC001")"
assert_eq "SEC001 degrades to warn in a test path" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/tests/Unit/ClientTest.php" "SEC001")"
assert_eq "PARAM001 degrades to warn under __mocks__" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/__mocks__/api.ts" "PARAM001")"

# The case of a directory name is not semantic. `Tests/` is the PSR-4
# convention, and a case-sensitive match resolved it to block while `tests/`
# resolved to warn, so the relaxation missed the most common PHP layout.
assert_eq "SEC001 degrades under a capitalised Tests/" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/Tests/Unit/ClientTest.php" "SEC001")"
assert_eq "SEC001 degrades under Fixtures/" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/Fixtures/Client.php" "SEC001")"

# The anchors keep it from over-matching a word that merely contains one.
assert_eq "SEC001 still blocks in src/Contest/" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Contest/Client.php" "SEC001")"

# The relaxation is a list, not a blanket: a test class is still a class.
assert_eq "PHP001 still blocks in a test path" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/tests/Unit/ClientTest.php" "PHP001")"

# =============================================================================
# 4. Custom rules (pattern, message, severity, languages)
# =============================================================================
echo ""
echo "=== 4. Custom Rules ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  CUSTOM001:
    pattern: "dd\\("
    message: "No dd() in production code"
    severity: block
    languages: [php]
  CUSTOM002:
    pattern: "console\\.log"
    message: "No console.log in production"
    severity: warn
    languages: [typescript, javascript]
YAML

rules_init "$PROJECT_DIR"

assert_eq "CUSTOM001 severity is block" "block" "$(rules_severity "CUSTOM001")"
assert_eq "CUSTOM001 pattern" 'dd\(' "$(rules_pattern "CUSTOM001")"
assert_eq "CUSTOM001 message" "No dd() in production code" "$(rules_message "CUSTOM001")"

assert_eq "CUSTOM002 severity is warn" "warn" "$(rules_severity "CUSTOM002")"
assert_eq "CUSTOM002 pattern" 'console\.log' "$(rules_pattern "CUSTOM002")"
assert_eq "CUSTOM002 message" "No console.log in production" "$(rules_message "CUSTOM002")"

# Custom list for language
custom_php=$(rules_custom_list "php")
assert_contains "CUSTOM001 in php custom list" "CUSTOM001" "$custom_php"

custom_ts=$(rules_custom_list "typescript")
assert_contains "CUSTOM002 in typescript custom list" "CUSTOM002" "$custom_ts"

# CUSTOM001 should NOT be in typescript list
custom_ts_no=$(rules_custom_list "typescript")
if echo "$custom_ts_no" | grep -qF "CUSTOM001"; then
    log_fail "CUSTOM001 should NOT be in typescript list" "found it"
else
    log_pass "CUSTOM001 is not in typescript custom list"
fi

# =============================================================================
# 5. Global + project merge (project overrides global)
# =============================================================================
echo ""
echo "=== 5. Global + Project Merge ==="

_rules_reset
cat > "$GLOBAL_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: moderate
stack: symfony
rules:
  PHP001: warn
  PHP002: block
  TS001: block
YAML

cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  PHP001: block
YAML

rules_init "$PROJECT_DIR" "$GLOBAL_DIR"

# Project overrides global for strictness
assert_eq "Strictness is strict (project wins)" "block" "$(rules_severity "LAYER001")"

# PHP001: project says block, global says warn => project wins
assert_eq "PHP001: project block overrides global warn" "block" "$(rules_severity "PHP001")"

# PHP002: only global says block => inherited from global
assert_eq "PHP002: inherited from global as block" "block" "$(rules_severity "PHP002")"

# TS001: only global says block => inherited from global
assert_eq "TS001: inherited from global as block" "block" "$(rules_severity "TS001")"

# =============================================================================
# 6. Custom rule validation (bad regex skipped)
# =============================================================================
echo ""
echo "=== 6. Custom Rule Validation ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  BADREGEX:
    pattern: "[invalid("
    message: "Bad regex rule"
    severity: block
    languages: [php]
  BADSEVERITY:
    pattern: "something"
    message: "Bad severity"
    severity: fatal
    languages: [php]
  NOLANG:
    pattern: "something"
    message: "No languages"
    severity: block
    languages: []
  GOODRULE:
    pattern: "dump\\("
    message: "No dump()"
    severity: warn
    languages: [php]
YAML

_stderr_file=$(mktemp "/tmp/craftsman-rules-stderr.XXXXXX")
rules_init "$PROJECT_DIR" 2>"$_stderr_file"
stderr_output=$(cat "$_stderr_file")
rm -f "$_stderr_file"

# Bad regex => severity set to ignore
assert_eq "BADREGEX severity forced to ignore" "ignore" "$(rules_severity "BADREGEX")"

# Bad severity => severity set to ignore
assert_eq "BADSEVERITY severity forced to ignore" "ignore" "$(rules_severity "BADSEVERITY")"

# No languages => severity set to ignore
assert_eq "NOLANG severity forced to ignore" "ignore" "$(rules_severity "NOLANG")"

# Good rule should work normally
assert_eq "GOODRULE severity is warn" "warn" "$(rules_severity "GOODRULE")"

# Stderr should contain warnings
assert_contains "Stderr warns about BADREGEX" "BADREGEX" "$stderr_output"
assert_contains "Stderr warns about BADSEVERITY" "BADSEVERITY" "$stderr_output"
assert_contains "Stderr warns about NOLANG" "NOLANG" "$stderr_output"

# =============================================================================
# 7. Strictness fallback (moderate, relaxed)
# =============================================================================
echo ""
echo "=== 7. Strictness Fallback ==="

# --- moderate ---
_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: moderate
stack: fullstack
YAML

rules_init "$PROJECT_DIR"

assert_eq "moderate: LAYER001 defaults to block" "block" "$(rules_severity "LAYER001")"
assert_eq "moderate: PHP001 defaults to warn" "warn" "$(rules_severity "PHP001")"
assert_eq "moderate: TS001 defaults to warn" "warn" "$(rules_severity "TS001")"
assert_eq "moderate: WARN001 defaults to warn" "warn" "$(rules_severity "WARN001")"
assert_eq "moderate: PHP005 defaults to warn" "warn" "$(rules_severity "PHP005")"

# --- relaxed ---
_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: relaxed
stack: fullstack
YAML

rules_init "$PROJECT_DIR"

assert_eq "relaxed: PHP001 defaults to warn" "warn" "$(rules_severity "PHP001")"
assert_eq "relaxed: LAYER001 defaults to warn" "warn" "$(rules_severity "LAYER001")"
assert_eq "relaxed: TS001 defaults to warn" "warn" "$(rules_severity "TS001")"
assert_eq "relaxed: WARN001 defaults to warn" "warn" "$(rules_severity "WARN001")"

# =============================================================================
# 8. rules_severity_for_file with directory walk-up
# =============================================================================
echo ""
echo "=== 8. Directory Walk-Up ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
YAML

mkdir -p "$PROJECT_DIR/src/Infrastructure/Persistence/Doctrine"
cat > "$PROJECT_DIR/src/Infrastructure/.craft-rules.yml" <<'YAML'
rules:
  PHP002: ignore
YAML

rules_init "$PROJECT_DIR"

# File deep in Infrastructure should walk up and find .craft-rules.yml
assert_eq "Walk-up: PHP002 is ignore deep in Infrastructure" "ignore" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/Persistence/Doctrine/UserRepo.php" "PHP002")"

# A .craft-rules.yml in a deeper directory overrides the parent one
cat > "$PROJECT_DIR/src/Infrastructure/Persistence/.craft-rules.yml" <<'YAML'
rules:
  PHP002: warn
YAML

# Clear directory cache
_rules_reset_dir_cache

assert_eq "Walk-up: deeper .craft-rules.yml wins for PHP002" "warn" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Infrastructure/Persistence/Doctrine/UserRepo.php" "PHP002")"

# File outside Infrastructure uses project default
assert_eq "Walk-up: PHP002 outside Infrastructure is block" "block" \
    "$(rules_severity_for_file "$PROJECT_DIR/src/Domain/User.php" "PHP002")"

# A relative path must terminate the walk.
#
# The loop stopped on "/" or on the project directory, both absolute, so a
# relative path never reached either: dirname of "." is "." and it spun
# forever. craftsman-ci passes paths relative to the working directory, which
# is how the CI gate came to hang instead of reporting. A timeout is used
# rather than a plain call because the failure mode is a hang, and a hung
# assertion reports nothing at all.
cd "$PROJECT_DIR"
RELATIVE_SEVERITY=$(run_with_timeout 10 bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'
    rules_init '$PROJECT_DIR' >/dev/null 2>&1
    rules_severity_for_file 'src/Domain/User.php' 'PHP002'
" 2>/dev/null)
RELATIVE_CODE=$?
cd - >/dev/null

if [[ $RELATIVE_CODE -eq 124 ]]; then
    log_fail "Walk-up: relative path hangs the walk" \
        "rules_severity_for_file never returned: dirname of '.' is '.'"
elif [[ -n "$RELATIVE_SEVERITY" ]]; then
    log_pass "Walk-up: a relative path terminates and resolves ($RELATIVE_SEVERITY)"
else
    log_fail "Walk-up: relative path returned nothing" "got '$RELATIVE_SEVERITY'"
fi

# Same for the sibling walk that reports which directory supplied the override.
DEEP_DIR=$(run_with_timeout 10 bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'
    rules_init '$PROJECT_DIR' >/dev/null 2>&1
    _rules_find_override_directory 'nowhere/at/all/File.php' || true
" 2>/dev/null)
if [[ $? -eq 124 ]]; then
    log_fail "Walk-up: _rules_find_override_directory hangs on a relative path" \
        "the second walk has the same missing stop condition"
else
    log_pass "Walk-up: the override-directory walk terminates on a relative path"
fi

# =============================================================================
# 9. No config file => defaults apply
# =============================================================================
echo ""
echo "=== 9. No Config File ==="

_rules_reset
rm -f "$PROJECT_DIR/.craft-config.yml"

rules_init "$PROJECT_DIR"

# Default strictness is strict
assert_eq "No config: PHP001 defaults to block (strict)" "block" "$(rules_severity "PHP001")"
assert_eq "No config: WARN001 defaults to warn" "warn" "$(rules_severity "WARN001")"
assert_eq "No config: PHP005 defaults to warn" "warn" "$(rules_severity "PHP005")"

# =============================================================================
# 10. Custom rule pattern with special characters
# =============================================================================
echo ""
echo "=== 10. Custom Rule Patterns ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  CUSTOM_VAR:
    pattern: "\\$_(?:GET|POST|REQUEST)"
    message: "No direct superglobal access"
    severity: block
    languages: [php]
YAML

rules_init "$PROJECT_DIR" 2>/dev/null

assert_eq "CUSTOM_VAR severity" "block" "$(rules_severity "CUSTOM_VAR")"
assert_eq "CUSTOM_VAR message" "No direct superglobal access" "$(rules_message "CUSTOM_VAR")"

# =============================================================================
# 11. YAML with quoted strings containing special characters
# =============================================================================
echo ""
echo "=== 11. Quoted Strings with Special Characters ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  SPECIAL_QUOTES:
    pattern: "class\s+\w+\s*\{"
    message: "Class brace on same line (PSR-12)"
    severity: warn
    languages: [php]
  DOLLAR_SIGN:
    pattern: "\\$_SERVER"
    message: "No direct $_SERVER access"
    severity: block
    languages: [php]
YAML

rules_init "$PROJECT_DIR" 2>/dev/null

assert_eq "SPECIAL_QUOTES severity" "warn" "$(rules_severity "SPECIAL_QUOTES")"
assert_eq "SPECIAL_QUOTES message" "Class brace on same line (PSR-12)" "$(rules_message "SPECIAL_QUOTES")"
assert_eq "DOLLAR_SIGN severity" "block" "$(rules_severity "DOLLAR_SIGN")"
assert_eq "DOLLAR_SIGN message" 'No direct $_SERVER access' "$(rules_message "DOLLAR_SIGN")"

# =============================================================================
# 12. YAML with backslash regex patterns
# =============================================================================
echo ""
echo "=== 12. Backslash Regex Patterns ==="

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: strict
stack: fullstack
rules:
  BACKSLASH_PAT:
    pattern: "\\bvar_dump\\("
    message: "No var_dump()"
    severity: block
    languages: [php]
  MULTI_ESCAPE:
    pattern: "\\bnew\\s+DateTime\\b"
    message: "Use Clock abstraction"
    severity: warn
    languages: [php]
YAML

rules_init "$PROJECT_DIR" 2>/dev/null

assert_eq "BACKSLASH_PAT severity" "block" "$(rules_severity "BACKSLASH_PAT")"
assert_eq "BACKSLASH_PAT pattern parsed" '\bvar_dump\(' "$(rules_pattern "BACKSLASH_PAT")"
assert_eq "MULTI_ESCAPE severity" "warn" "$(rules_severity "MULTI_ESCAPE")"
assert_eq "MULTI_ESCAPE pattern parsed" '\bnew\s+DateTime\b' "$(rules_pattern "MULTI_ESCAPE")"

# =============================================================================
# 14. Python fallback parser (without PyYAML)
# =============================================================================
echo ""
echo "=== 14. Python Fallback Parser ==="

# Test the Python parser directly in line-parser mode
PARSER_PATH="$ROOT_DIR/hooks/lib/yaml-parser.py"

_rules_reset
cat > "$PROJECT_DIR/.craft-config.yml" <<'YAML'
version: "2.1"
strictness: moderate
stack: fullstack
rules:
  PHP001: warn
  CUSTOM_FALLBACK:
    pattern: "die\\("
    message: "No die() calls"
    severity: block
    languages: [php, python]
YAML

# Force fallback by calling the line parser function directly via Python
fallback_json=$(python3 -c "
import sys
sys.path.insert(0, '$ROOT_DIR/hooks/lib')
import importlib.util
spec = importlib.util.spec_from_file_location('yaml_parser', '$PARSER_PATH')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
raw = mod.parse_line_by_line('$PROJECT_DIR/.craft-config.yml')
output = mod.format_config(raw)
import json
print(json.dumps(output))
" 2>/dev/null)

# Verify fallback parser produces valid JSON with expected structure
fallback_strictness=$(printf '%s' "$fallback_json" | jq -r '.strictness // empty' 2>/dev/null)
assert_eq "Fallback: strictness parsed" "moderate" "$fallback_strictness"

fallback_php001=$(printf '%s' "$fallback_json" | jq -r '.rules.PHP001.severity // empty' 2>/dev/null)
assert_eq "Fallback: PHP001 severity" "warn" "$fallback_php001"

fallback_custom_sev=$(printf '%s' "$fallback_json" | jq -r '.rules.CUSTOM_FALLBACK.severity // empty' 2>/dev/null)
assert_eq "Fallback: CUSTOM_FALLBACK severity" "block" "$fallback_custom_sev"

fallback_custom_pat=$(printf '%s' "$fallback_json" | jq -r '.rules.CUSTOM_FALLBACK.pattern // empty' 2>/dev/null)
assert_eq "Fallback: CUSTOM_FALLBACK pattern" 'die\(' "$fallback_custom_pat"

fallback_custom_langs=$(printf '%s' "$fallback_json" | jq -r '.rules.CUSTOM_FALLBACK.languages // empty | join(",")' 2>/dev/null)
assert_eq "Fallback: CUSTOM_FALLBACK languages" "php,python" "$fallback_custom_langs"

# Test rules mode fallback
mkdir -p "$PROJECT_DIR/src/Legacy"
cat > "$PROJECT_DIR/src/Legacy/.craft-rules.yml" <<'YAML'
rules:
  PHP002: ignore
  TS001: warn
YAML

fallback_rules_json=$(python3 -c "
import sys
sys.path.insert(0, '$ROOT_DIR/hooks/lib')
import importlib.util
spec = importlib.util.spec_from_file_location('yaml_parser', '$PARSER_PATH')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
raw = mod.parse_line_by_line('$PROJECT_DIR/src/Legacy/.craft-rules.yml')
output = mod.format_rules(raw)
import json
print(json.dumps(output))
" 2>/dev/null)

fallback_php002=$(printf '%s' "$fallback_rules_json" | jq -r '.rules.PHP002 // empty' 2>/dev/null)
assert_eq "Fallback rules: PHP002 is ignore" "ignore" "$fallback_php002"

fallback_ts001=$(printf '%s' "$fallback_rules_json" | jq -r '.rules.TS001 // empty' 2>/dev/null)
assert_eq "Fallback rules: TS001 is warn" "warn" "$fallback_ts001"

# =============================================================================
# Cleanup
# =============================================================================
rm -rf "$TEST_DIR"

# --- moderate relaxes design, never security -----------------------------------
#
# SEC* was missing from the moderate carve-out, and nothing noticed until an
# existing project started defaulting to that strictness: a hardcoded secret
# silently became advisory on every repository with history. The doc for the
# setting even claimed the opposite. A gate that stops refusing a live
# credential because the strictness was dialled down is wrong on its own terms.
MOD_WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-moderate.XXXXXX")"
trap 'rm -rf "$MOD_WORK"; cleanup_test_env' EXIT
( cd "$MOD_WORK" && git init -q ) >/dev/null 2>&1

severity_under() {
    local strictness="$1" rule="$2"
    printf 'strictness: %s\n' "$strictness" > "$MOD_WORK/.craft-config.yml"
    ( cd "$MOD_WORK" && bash -c "source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init '$MOD_WORK' 2>/dev/null; rules_severity_for_file src/X.php $rule" )
}

for rule in SEC001 SEC002 SEC003; do
    verdict="$(severity_under moderate "$rule")"
    if [[ "$verdict" == "block" ]]; then
        log_pass "moderate keeps $rule blocking"
    else
        log_fail "moderate keeps $rule blocking" "got '$verdict'"
    fi
done

for rule in LAYER001 LAYER002; do
    verdict="$(severity_under moderate "$rule")"
    if [[ "$verdict" == "block" ]]; then
        log_pass "moderate keeps $rule blocking"
    else
        log_fail "moderate keeps $rule blocking" "got '$verdict'"
    fi
done

# And it does relax what it is for, or it would be `strict` under another name.
verdict="$(severity_under moderate PHP002)"
if [[ "$verdict" == "warn" ]]; then
    log_pass "moderate relaxes a design rule, which is what it is for"
else
    log_fail "moderate relaxes a design rule" "PHP002 came back '$verdict'"
fi

# `relaxed` is the setting for "warn about everything", and it is chosen
# explicitly, never by default.
verdict="$(severity_under relaxed SEC001)"
if [[ "$verdict" == "warn" ]]; then
    log_pass "relaxed still relaxes everything, security included"
else
    log_fail "relaxed still relaxes everything" "SEC001 came back '$verdict'"
fi

# --- The option in the spelling Claude Code exports ----------------------------
UPPER_STRICT="$( unset CLAUDE_PLUGIN_OPTION_strictness; CLAUDE_PLUGIN_OPTION_STRICTNESS=relaxed bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init '$PROJECT_DIR'; echo \"\$_RULES_STRICTNESS\"" 2>/dev/null )"
if [[ "$UPPER_STRICT" == "relaxed" ]]; then
    log_pass "CLAUDE_PLUGIN_OPTION_STRICTNESS (as Claude Code exports it) reaches rules_init"
else
    log_fail "CLAUDE_PLUGIN_OPTION_STRICTNESS (as Claude Code exports it) reaches rules_init" "got '$UPPER_STRICT'"
fi

# --- The plugin option outranks the global file, as it does in config.sh -------
#
# rules_init applied CLAUDE_PLUGIN_OPTION_strictness first and parsed
# ~/.claude/.craft-config.yml after it, so `strictness: relaxed` in the global
# file disarmed post-write under an explicit `strict` option (guardrail
# review, E9ter). config.sh resolves project file > option > global file;
# the engine now does the same.
OPT_GLOBAL=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-opt-global.XXXXXX")
mkdir -p "$OPT_GLOBAL/project"
printf 'strictness: relaxed\n' > "$OPT_GLOBAL/.craft-config.yml"
OPT_STRICT="$( unset CLAUDE_PLUGIN_OPTION_strictness; CLAUDE_PLUGIN_OPTION_STRICTNESS=strict bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init '$OPT_GLOBAL/project' '$OPT_GLOBAL'; echo \"\$_RULES_STRICTNESS\"" 2>/dev/null )"
assert_eq "an explicit strictness option outranks a relaxed global .craft-config.yml" "strict" "$OPT_STRICT"
OPT_PROJECT="$( unset CLAUDE_PLUGIN_OPTION_strictness; printf 'strictness: moderate\n' > "$OPT_GLOBAL/project/.craft-config.yml"; CLAUDE_PLUGIN_OPTION_STRICTNESS=strict bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init '$OPT_GLOBAL/project' '$OPT_GLOBAL'; echo \"\$_RULES_STRICTNESS\"" 2>/dev/null )"
assert_eq "and the project file outranks the option, as in config.sh" "moderate" "$OPT_PROJECT"
rm -rf "$OPT_GLOBAL"


# A hook runs where its host puts it, and /tmp is not always writable there:
# a Codex session under an OS sandbox got `mktemp: mkdtemp failed on
# /tmp/craftsman-rules-XXXXXX: Operation not permitted`, and that message
# became the refusal the model read (2026-09-20).
RS_TMP=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-rules-tmpdir.XXXXXX")
RS_OUT=$(env -i HOME="$HOME" PATH="$PATH" TMPDIR="$RS_TMP" bash -c "
    source '$ROOT_DIR/hooks/lib/rules-engine.sh' 2>/dev/null
    _rules_ensure_store && printf '%s' \"\$_RULES_STORE\"")
if [[ "$RS_OUT" == "$RS_TMP"/craftsman-rules-* ]]; then
    log_pass "the rules store is made under TMPDIR, not under a hardcoded /tmp"
else
    log_fail "rules store honours TMPDIR" "store=$RS_OUT tmpdir=$RS_TMP"
fi
rm -rf "$RS_TMP"

# =============================================================================
# A parsed config is kept, and an edited config is read again (CR-381)
# =============================================================================
CC_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-config-cache.XXXXXX")
mkdir -p "$CC_DIR/cache" "$CC_DIR/proj"
printf 'v: 4\nstrictness: strict\nrules:\n  PHP001: warn\n' > "$CC_DIR/proj/.craft-config.yml"
cc_severity() {
    env -i HOME="$HOME" PATH="$PATH" _CRAFTSMAN_CACHE_DIR="$CC_DIR/cache" bash -c "
        source '$ROOT_DIR/hooks/lib/rules-engine.sh' 2>/dev/null
        rules_init '$CC_DIR/proj' '$CC_DIR/none' 2>/dev/null
        rules_severity_for_file 'src/A.php' PHP001"
}
assert_eq "a config severity is read" "warn" "$(cc_severity)"
CC_KEPT=$(find "$CC_DIR/cache" -name 'config-*.json' | wc -l | tr -d ' ')
assert_eq "its parse is kept in the cache directory" "1" "$CC_KEPT"
sleep 1
printf 'v: 4\nstrictness: strict\nrules:\n  PHP001: block\n' > "$CC_DIR/proj/.craft-config.yml"
assert_eq "an edited config is read again, not served stale" "block" "$(cc_severity)"
rm -rf "$CC_DIR"

# =============================================================================
# 15. Zones: a directory declares legacy or clean (CR-439)
# =============================================================================
echo ""
echo "=== 15. Zones ==="

ZN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-zones.XXXXXX")
ZN_NOGLOBAL="$ZN_DIR/no-global"

# One engine per call, as a hook is: rules_init, then the snippet. Stdout is
# the answer, stderr lands in $ZN_DIR/err for the refusal assertions.
zone_run() { # <project> <global> <snippet>
    ( cd "$1" && bash -c "source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init '$1' '$2'; $3" 2>"$ZN_DIR/err" )
}

zone_sev() { # <project> <file> <rule>: the severity, no global config
    zone_run "$1" "$ZN_NOGLOBAL" "rules_severity_for_file $2 $3"
}

# The tree every zone case reads, built once and copied per case.
ZN_TEMPLATE="$ZN_DIR/template"
mkdir -p "$ZN_TEMPLATE/src/Legacy/Util" "$ZN_TEMPLATE/src/Other"
for zone_spec in "Legacy|zone: legacy" "Legacy/Core|zone: clean" "Legacy/Sub|rules:\n  PHP001: warn" \
    "Clean|zone: clean" "X|zone: legacyy" "Dots|zone: ../../etc" "One|zone: 1"; do
    mkdir -p "$ZN_TEMPLATE/src/${zone_spec%%|*}"
    printf '%b\n' "${zone_spec#*|}" > "$ZN_TEMPLATE/src/${zone_spec%%|*}/.craft-rules.yml"
done

zone_project() { # <dir> <strictness>
    rm -rf "$1"
    cp -R "$ZN_TEMPLATE" "$1"
    printf 'strictness: %s\n' "$2" > "$1/.craft-config.yml"
}

# Criteria 1, 2, 5 and 7: run once with whatever python3 has, and once more
# with PyYAML forced away by a yaml.py that refuses to import, first on
# PYTHONPATH: a zone the fallback parser cannot read is a zone that exists on
# one machine and not on the next.
mkdir -p "$ZN_DIR/no-pyyaml"
printf 'raise ImportError("PyYAML forced away by the test")\n' > "$ZN_DIR/no-pyyaml/yaml.py"
ZN_SAVED_PYTHONPATH="${PYTHONPATH-}"
ZC="$ZN_DIR/core"
ZR="$ZN_DIR/relaxed"
for ZN_PARSER in "default parser" "no PyYAML"; do
    [[ "$ZN_PARSER" == "no PyYAML" ]] && export PYTHONPATH="$ZN_DIR/no-pyyaml${ZN_SAVED_PYTHONPATH:+:$ZN_SAVED_PYTHONPATH}"
    zone_project "$ZC" strict
    assert_eq "[$ZN_PARSER] a legacy zone under strict resolves PHP002 as moderate does" "warn" \
        "$(zone_sev "$ZC" src/Legacy/A.php PHP002)"
    assert_eq "[$ZN_PARSER] a legacy zone keeps LAYER001 blocking" "block" "$(zone_sev "$ZC" src/Legacy/A.php LAYER001)"
    assert_eq "[$ZN_PARSER] a legacy zone keeps SEC001 blocking" "block" "$(zone_sev "$ZC" src/Legacy/A.php SEC001)"

    assert_eq "[$ZN_PARSER] an invalid zone resolves as a directory with no .craft-rules.yml" \
        "$(zone_sev "$ZC" src/Other/A.php PHP002)" "$(zone_sev "$ZC" src/X/A.php PHP002)"
    assert_contains "[$ZN_PARSER] the refusal names the file" "src/X/.craft-rules.yml" "$(cat "$ZN_DIR/err")"
    assert_contains "[$ZN_PARSER] the refusal names the value" "legacyy" "$(cat "$ZN_DIR/err")"
    assert_eq "[$ZN_PARSER] an invalid zone is no zone" "" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_for_file src/X/A.php")"
    assert_eq "[$ZN_PARSER] an invalid zone never reaches the rules store" "1" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_for_file src/X/A.php >/dev/null; grep -rq legacyy \"\$_RULES_STORE\"; echo \$?")"

    zone_project "$ZR" relaxed
    assert_eq "[$ZN_PARSER] a clean zone under relaxed resolves PHP002 as strict does" "block" \
        "$(zone_sev "$ZR" src/Clean/A.php PHP002)"
    assert_eq "[$ZN_PARSER] a file outside any zone keeps the project strictness" "warn" \
        "$(zone_sev "$ZR" src/Other/A.php PHP002)"
    printf 'strictness: relaxed\nzones:\n  legacy:\n    PHP001: block\n' > "$ZR/.craft-config.yml"
    assert_eq "[$ZN_PARSER] a project profile entry holds in its zone" "block" "$(zone_sev "$ZR" src/Legacy/A.php PHP001)"
    assert_eq "[$ZN_PARSER] and a file outside any zone is unaffected" "warn" "$(zone_sev "$ZR" src/Other/A.php PHP001)"

    # CR-440: the file whose zone decided, for a reader that needs its history.
    assert_eq "[$ZN_PARSER] the source of a legacy zone is the outer .craft-rules.yml" "src/Legacy/.craft-rules.yml" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_source_for_file src/Legacy/Util/A.php")"
    assert_eq "[$ZN_PARSER] the source of a deeper zone is its own .craft-rules.yml" "src/Legacy/Core/.craft-rules.yml" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_source_for_file src/Legacy/Core/A.php")"
    assert_eq "[$ZN_PARSER] a file in no zone has no source" "" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_source_for_file src/Other/A.php")"
    assert_eq "[$ZN_PARSER] a rules-only .craft-rules.yml is not the source" "src/Legacy/.craft-rules.yml" \
        "$(zone_run "$ZC" "$ZN_NOGLOBAL" "rules_zone_source_for_file src/Legacy/Sub/A.php")"
done
assert_eq "[no PyYAML] the stub is what the parser meets" "ImportError" \
    "$(python3 -c 'import yaml' 2>&1 | grep -o ImportError | head -1)"
export PYTHONPATH="$ZN_SAVED_PYTHONPATH"
[[ -z "$PYTHONPATH" ]] && unset PYTHONPATH

ZP="$ZN_DIR/core"
zone_project "$ZP" strict

# Criterion 3: a deeper zone wins, a sibling keeps the outer one.
assert_eq "a deeper .craft-rules.yml declares its own zone" "clean" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/Legacy/Core/A.php")"
assert_eq "a sibling directory keeps the outer zone" "legacy" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/Legacy/Util/A.php")"
assert_eq "an absolute path finds the same zone" "clean" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file '$ZP/src/Legacy/Core/A.php'")"

# Criterion 4: a .craft-rules.yml with rules and no zone does not stop the walk.
assert_eq "a rules-only .craft-rules.yml keeps the outer zone" "legacy" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/Legacy/Sub/A.php")"
assert_eq "a file outside any zone has none" "" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/Other/A.php")"

# Criterion 6: a path and a number are refused like any other value.
for zone_case in Dots One; do
    zone_out=$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/$zone_case/A.php; find \"\$_RULES_STORE\" -name '*etc*' | wc -l | tr -d ' '")
    assert_eq "src/$zone_case: the zone is refused and nothing is stored under its name" "0" "$zone_out"
    assert_contains "src/$zone_case: the refusal names the file" "src/$zone_case/.craft-rules.yml" "$(cat "$ZN_DIR/err")"
done
assert_contains "the refusal of a path names the value" 'zone "../../etc"' \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/Dots/A.php"; cat "$ZN_DIR/err")"
assert_contains "the refusal of a number names the value" 'zone "1"' \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_for_file src/One/A.php"; cat "$ZN_DIR/err")"

# Criterion 8: no profile lowers a boundary or a security rule.
printf 'strictness: strict\nzones:\n  legacy:\n    SEC001: warn\n    LAYER001: ignore\n    PHP002: block\n' > "$ZP/.craft-config.yml"
zone_out=$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_for_file src/Legacy/A.php SEC001; rules_severity_for_file src/Legacy/A.php LAYER001; rules_severity_for_file src/Legacy/A.php PHP002")
assert_eq "a profile cannot lower SEC001 or LAYER001, and may raise PHP002" "block block block" "$(echo $zone_out)"
assert_contains "the SEC001 entry is refused aloud" "SEC001" "$(cat "$ZN_DIR/err")"
assert_contains "the LAYER001 entry is refused aloud" "LAYER001" "$(cat "$ZN_DIR/err")"

# Requirement 4: an unsafe rule id or an unknown severity is refused and dropped.
printf 'strictness: strict\nzones:\n  legacy:\n    "../x": warn\n    PHP003: loud\n' > "$ZP/.craft-config.yml"
zone_out=$(zone_run "$ZP" "$ZN_NOGLOBAL" "find \"\$_RULES_STORE\" -name '*x*' -path '*zone*' | wc -l | tr -d ' '; rules_severity_for_file src/Legacy/A.php PHP003")
assert_eq "an unsafe id and an unknown severity are dropped" "0 warn" "$(echo $zone_out)"
assert_contains "the unsafe id is refused aloud" "../x" "$(cat "$ZN_DIR/err")"
assert_contains "the unknown severity is refused aloud" "loud" "$(cat "$ZN_DIR/err")"

# Criterion 9: a profile name the engine does not know never becomes a key.
printf 'strictness: strict\nzones:\n  sandbox:\n    PHP001: ignore\n' > "$ZP/.craft-config.yml"
zone_out=$(zone_run "$ZP" "$ZN_NOGLOBAL" "find \"\$_RULES_STORE\" -name '*sandbox*' | wc -l | tr -d ' '")
assert_eq "no store key holds an unknown profile name" "0" "$zone_out"
assert_contains "the unknown profile is refused aloud" "sandbox" "$(cat "$ZN_DIR/err")"

# Criterion 10: zones belong to the repository, never to the machine.
mkdir -p "$ZN_DIR/global"
printf 'zones:\n  legacy:\n    PHP001: ignore\n' > "$ZN_DIR/global/.craft-config.yml"
printf 'strictness: strict\n' > "$ZP/.craft-config.yml"
assert_eq "a global zones section is ignored" "warn" \
    "$(zone_run "$ZP" "$ZN_DIR/global" "rules_severity_for_file src/Legacy/A.php PHP001")"

# Criterion 11: directory entry, then profile, then project, then default.
printf 'strictness: strict\nrules:\n  PHP001: ignore\nzones:\n  legacy:\n    PHP001: warn\n' > "$ZP/.craft-config.yml"
printf 'zone: legacy\nrules:\n  PHP001: block\n' > "$ZP/src/Legacy/.craft-rules.yml"
assert_eq "a directory entry outranks the profile" "block" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_for_file src/Legacy/A.php PHP001")"
printf 'zone: legacy\n' > "$ZP/src/Legacy/.craft-rules.yml"
assert_eq "the profile outranks the project rules entry" "warn" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_for_file src/Legacy/A.php PHP001")"
printf 'strictness: strict\nrules:\n  PHP001: ignore\n' > "$ZP/.craft-config.yml"
assert_eq "the project rules entry outranks the zone default" "ignore" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_for_file src/Legacy/A.php PHP001")"

# Requirement 6: the test-path relaxation still applies inside a clean zone.
printf 'strictness: relaxed\n' > "$ZP/.craft-config.yml"
mkdir -p "$ZP/src/Clean/tests"
assert_eq "a test path in a clean zone still relaxes SEC001" "warn" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_for_file src/Clean/tests/ATest.php SEC001")"

# Requirement 8: a profile severity is not an explicit naming.
printf 'strictness: strict\nzones:\n  clean:\n    PHP001: block\n' > "$ZP/.craft-config.yml"
assert_eq "a profile entry is not an explicit naming" "1" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_severity_is_explicit src/Clean/A.php PHP001; echo \$?")"

# Requirement 9: the note a finding carries in each zone.
assert_eq "the legacy note" "[legacy zone: follow the local patterns and leave the file no worse]" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_note src/Legacy/A.php")"
assert_eq "the clean note" "[clean zone: hold the strict rules]" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_note src/Clean/A.php")"
assert_eq "no note outside a zone" "" \
    "$(zone_run "$ZP" "$ZN_NOGLOBAL" "rules_zone_note src/Other/A.php")"

# Criterion 16: the fallback parser reads both forms PyYAML reads.
ZN_FALLBACK_PY='
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("yaml_parser", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print(json.dumps(getattr(mod, sys.argv[3])(mod.parse_line_by_line(sys.argv[2])), sort_keys=True))'
zone_fallback() { # <file> <format function>
    python3 -c "$ZN_FALLBACK_PY" "$ROOT_DIR/hooks/lib/yaml-parser.py" "$1" "$2"
}
printf 'zone: legacy\n' > "$ZN_DIR/zone-only.yml"
assert_eq "fallback: a zone-only .craft-rules.yml" '{"zone": "legacy"}' \
    "$(zone_fallback "$ZN_DIR/zone-only.yml" format_rules)"
printf 'zones:\n  legacy:\n    PHP001: block\n' > "$ZN_DIR/zones.yml"
assert_eq "fallback: a zones section" '{"zones": {"legacy": {"PHP001": "block"}}}' \
    "$(zone_fallback "$ZN_DIR/zones.yml" format_config)"
printf 'strictness: moderate\nrules:\n  PHP001: warn\nzones:\n  clean:\n    PHP002: block\n  legacy:\n    TS001: warn\nstack: php\n' > "$ZN_DIR/both.yml"
assert_eq "fallback: rules and zones side by side" \
    '{"rules": {"PHP001": {"severity": "warn"}}, "strictness": "moderate", "zones": {"clean": {"PHP002": "block"}, "legacy": {"TS001": "warn"}}}' \
    "$(zone_fallback "$ZN_DIR/both.yml" format_config)"

rm -rf "$ZN_DIR"

test_summary
