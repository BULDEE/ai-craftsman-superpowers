#!/usr/bin/env bash
# =============================================================================
# Tooling detector tests: consume the project's declared tools, suggest only
# when nothing is declared, never install.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

DETECT="$ROOT_DIR/hooks/lib/tooling_detect.py"
FIXTURE=$(mktemp -d "/tmp/craftsman-tooling-test.XXXXXX")
mkdir -p "$FIXTURE/php" "$FIXTURE/js-bare" "$FIXTURE/empty"

cat > "$FIXTURE/php/composer.json" <<'JSON'
{ "require-dev": { "phpstan/phpstan": "^1.0", "qossmic/deptrac": "^2.0", "phpunit/phpunit": "^11" } }
JSON

cat > "$FIXTURE/js-bare/package.json" <<'JSON'
{ "dependencies": { "react": "^19.0.0" } }
JSON

echo "=== Declared tooling is consumed ==="

OUT=$(python3 "$DETECT" "$FIXTURE/php")
if echo "$OUT" | grep -q "PHPStan" && echo "$OUT" | grep -q "vendor/bin/phpstan analyse"; then
    log_pass "PHP: declared PHPStan detected with its report command"
else
    log_fail "php detection" "$OUT"
fi

if echo "$OUT" | grep -q "Deptrac"; then
    log_pass "PHP: declared Deptrac detected"
else
    log_fail "deptrac detection" "$OUT"
fi

if echo "$OUT" | grep -q "Suggested"; then
    log_fail "suggestion scope" "should not suggest when tools are declared"
else
    log_pass "no suggestions when the project already declares tools"
fi

echo ""
echo "=== Suggestions only when nothing is declared ==="

OUT=$(python3 "$DETECT" "$FIXTURE/js-bare")
if echo "$OUT" | grep -q "no quality tool declared"; then
    log_pass "bare JS project: reports nothing declared"
else
    log_fail "bare project" "$OUT"
fi

if echo "$OUT" | grep -q "ESLint -> \`https://github.com/eslint/eslint\`"; then
    log_pass "bare JS project: suggests ESLint with its install page"
else
    log_fail "suggestion" "$OUT"
fi

if echo "$OUT" | grep -qi "installing\.\.\.\|installed successfully"; then
    log_fail "no-install guarantee" "detector must never install anything"
else
    log_pass "detector suggests, never installs"
fi

echo ""
echo "=== Fallback and JSON mode ==="

OUT=$(python3 "$DETECT" "$FIXTURE/empty")
if echo "$OUT" | grep -q "built-in churn ranking is the fallback"; then
    log_pass "no manifest: falls back to built-in ranking"
else
    log_fail "fallback" "$OUT"
fi

if python3 "$DETECT" "$FIXTURE/php" --json | jq -e '.languages.php.declared[0].report_command' >/dev/null 2>&1; then
    log_pass "--json emits machine-readable report commands"
else
    log_fail "json mode" "invalid JSON output"
fi

echo ""
echo "=== Security tooling is always surfaced ==="

cat > "$FIXTURE/php/composer.json" <<'JSON'
{ "require-dev": { "phpstan/phpstan": "^1.0", "roave/security-advisories": "dev-latest" } }
JSON

OUT=$(python3 "$DETECT" "$FIXTURE/php")
if echo "$OUT" | grep -q "composer audit"; then
    log_pass "security: composer audit always suggested for php"
else
    log_fail "security detection" "$OUT"
fi

if echo "$OUT" | grep -qi "gitleaks\|semgrep"; then
    log_pass "security: scanner suggestion present"
else
    log_fail "scanner suggestion" "$OUT"
fi

if echo "$OUT" | grep -q "Roave Security Advisories"; then
    log_pass "security: declared roave/security-advisories consumed"
else
    log_fail "roave detection" "$OUT"
fi

if python3 "$DETECT" "$FIXTURE/php" --json | jq -e '.security.php[0].command' >/dev/null 2>&1; then
    log_pass "--json exposes the security suggestions with their commands"
else
    log_fail "security json" "no .security.php entries"
fi

# =============================================================================
# The tables live in the packs (CR-113). Each case runs on a scratch directory
# with CRAFTSMAN_LANG_REGISTRY unset, so the detector compiles the real packs.
# =============================================================================
echo ""
echo "=== The packs declare the tooling, the detector asks the registry ==="

SCRATCH="$FIXTURE/scratch"

# detect_json <relative file> [content]: a scratch directory holding that one file
detect_json() {
    rm -rf "$SCRATCH"
    mkdir -p "$(dirname "$SCRATCH/$1")"
    printf '%s' "${2:-}" > "$SCRATCH/$1"
    env -u CRAFTSMAN_LANG_REGISTRY python3 "$DETECT" "$SCRATCH" --json
}

# assert_rows <label> <actual> <expected>
assert_rows() {
    if [[ "$2" == "$3" ]]; then
        log_pass "$1"
    else
        log_fail "$1" "got:
$2
expected:
$3"
    fi
}

OUT=$(detect_json go.mod)
assert_rows "go.mod only: go is detected from its own manifest" \
    "$(echo "$OUT" | jq -r '(.languages | keys | join(",")) + " " + .languages.go.manifest')" "go go.mod"
assert_rows "go.mod only: golangci-lint is suggested with its install page" \
    "$(echo "$OUT" | jq -r '.suggestions.go[0] | .tool + " " + .install')" \
    "golangci-lint https://golangci-lint.run/usage/install/"
assert_rows "go.mod only: govulncheck and gitleaks are the security rows" \
    "$(echo "$OUT" | jq -r '[.security.go[].tool] | join(",")')" "govulncheck,gitleaks"

OUT=$(detect_json .shellcheckrc)
assert_rows "a .shellcheckrc alone reports bash with ShellCheck declared, field for field" \
    "$(echo "$OUT" | jq -r '.languages.bash.manifest + " " + (.languages.bash.declared | length | tostring)
        + " " + (.languages.bash.declared[] | .tool + "|" + .report_command)')" \
    '.shellcheckrc 1 ShellCheck|shellcheck --format=json1 $(git ls-files "*.sh" "*.bash")'
assert_rows "a .shellcheckrc alone leaves bash without suggestions" \
    "$(echo "$OUT" | jq -r '.suggestions | has("bash")')" "false"

# The issue's project: a script and a .shellcheckrc, read in the text report.
SHELL_PROJECT="$FIXTURE/shell-project"
mkdir -p "$SHELL_PROJECT"
printf '#!/usr/bin/env bash\necho ok\n' > "$SHELL_PROJECT/run.sh"
printf 'disable=SC2034\n' > "$SHELL_PROJECT/.shellcheckrc"
OUT=$(env -u CRAFTSMAN_LANG_REGISTRY python3 "$DETECT" "$SHELL_PROJECT")
assert_rows "a shell project with .shellcheckrc reports ShellCheck under bash" \
    "$(echo "$OUT" | grep -A1 -F '### bash (.shellcheckrc)' | sed -n 2p | cut -c1-14)" "- ShellCheck: "
assert_rows "a shell project with .shellcheckrc is neither undeclared nor offered ShellCheck" \
    "$(echo "$OUT" | grep -c -e 'no quality tool declared' -e '- bash: ShellCheck ->')" "0"

OUT=$(detect_json scripts/build.sh)
assert_rows "a shell script one level down reports bash and its suggestions" \
    "$(echo "$OUT" | jq -r '.languages.bash.manifest + " " + ([.suggestions.bash[].tool] | join(","))')" \
    "scripts/build.sh ShellCheck,shfmt (formatting)"

OUT=$(detect_json a/b/deep.sh)
assert_rows "a shell script two levels down is past the bounded walk" \
    "$(echo "$OUT" | jq -r '.languages | has("bash")')" "false"

OUT=$(detect_json package.json '{"devDependencies": {"eslint": "^9"}}')
assert_rows "package.json reports once, as javascript, with ESLint declared" \
    "$(echo "$OUT" | jq -r '(.languages | keys | join(",")) + " " + ([.languages.javascript.declared[].tool] | join(","))')" \
    "javascript ESLint"

OUT=$(detect_json pyproject.toml)
assert_rows "a catches text holding commas comes back whole" \
    "$(echo "$OUT" | jq -r '.security.python[] | select(.tool == "bandit") | .catches')" \
    "eval/exec, subprocess shell, weak crypto"

# Pinned rows, as the base tables held them, in their order.
# pinned <marker> <content> <jq filter over one language, $lang>
pinned() {
    detect_json "$1" "$2" | jq -r --arg lang "$LANG_ID" "$3"
}
SUGGESTED='.suggestions[$lang][] | .tool + "|" + .install'
SECURITY='.security[$lang][] | .tool + "|" + .command + "|" + .catches'
DECLARED='.languages[$lang].declared[] | .tool + "|" + .report_command'

# check_pinned <marker> <every needle> <declared> <suggested> <security>
check_pinned() {
    assert_rows "$LANG_ID: suggestions pinned" "$(pinned "$1" "" "$SUGGESTED")" "$4"
    assert_rows "$LANG_ID: security rows pinned" "$(pinned "$1" "" "$SECURITY")" "$5"
    assert_rows "$LANG_ID: declared tools pinned" "$(pinned "$1" "$2" "$DECLARED")" "$3"
}

LANG_ID=php check_pinned composer.json 'phpstan psalm phpmetrics deptrac phpunit roave/security-advisories' \
'PHPStan|vendor/bin/phpstan analyse --error-format=json
Psalm|vendor/bin/psalm --output-format=json
PhpMetrics|vendor/bin/phpmetrics --report-json=phpmetrics.json .
Deptrac|vendor/bin/deptrac analyse --formatter=json
PHPUnit|vendor/bin/phpunit --coverage-text
Roave Security Advisories|composer audit --format=json' \
'PHPStan|https://github.com/phpstan/phpstan
PhpMetrics (complexity for hotspots)|https://github.com/phpmetrics/PhpMetrics' \
'composer audit|composer audit|known CVEs in declared dependencies, ships with Composer 2.4+
gitleaks|https://github.com/gitleaks/gitleaks|committed secrets, history included
Psalm taint analysis|https://github.com/vimeo/psalm|injection paths from input to sink, run with --taint-analysis'

LANG_ID=javascript check_pinned package.json 'eslint dependency-cruiser vitest jest typescript' \
'ESLint|node_modules/.bin/eslint . --format json
dependency-cruiser|node_modules/.bin/depcruise src --output-type json
Vitest|node_modules/.bin/vitest run --coverage
Jest|node_modules/.bin/jest --coverage --json
tsc|node_modules/.bin/tsc --noEmit' \
'ESLint|https://github.com/eslint/eslint
dependency-cruiser (layer boundaries)|https://github.com/sverweij/dependency-cruiser' \
'npm audit|npm audit|known CVEs in the dependency tree, ships with npm
gitleaks|https://github.com/gitleaks/gitleaks|committed secrets, history included
semgrep|https://github.com/semgrep/semgrep|SAST rules for injection, eval, unsafe sinks'

LANG_ID=python check_pinned pyproject.toml 'ruff radon mypy pytest' \
'Ruff|ruff check --output-format json .
Radon|radon cc -j .
mypy|mypy --json-report mypy-report .
pytest|pytest --cov' \
'Ruff|https://github.com/astral-sh/ruff
Radon (complexity)|https://github.com/rubik/radon' \
'pip-audit|https://github.com/pypa/pip-audit|known CVEs in installed packages
bandit|https://github.com/PyCQA/bandit|eval/exec, subprocess shell, weak crypto
gitleaks|https://github.com/gitleaks/gitleaks|committed secrets, history included'

LANG_ID=rust check_pinned Cargo.toml 'clippy tarpaulin' \
'Clippy|cargo clippy --message-format json
Tarpaulin|cargo tarpaulin --out Json' \
'Clippy|rustup component add clippy' \
'cargo-audit|https://github.com/rustsec/rustsec/tree/main/cargo-audit|RustSec advisories for the lockfile
gitleaks|https://github.com/gitleaks/gitleaks|committed secrets, history included'

LANG_ID=go check_pinned go.mod 'golangci-lint' \
'golangci-lint|golangci-lint run --out-format json' \
'golangci-lint|https://golangci-lint.run/usage/install/' \
'govulncheck|https://github.com/golang/vuln|vulnerabilities reachable from your call graph
gitleaks|https://github.com/gitleaks/gitleaks|committed secrets, history included'

echo ""
echo "=== The suggestion catalog, whatever the directory (CR-444) ==="

mkdir -p "$FIXTURE/shell-only"
printf '#!/usr/bin/env bash\n' > "$FIXTURE/shell-only/run.sh"
CATALOG=$(cd "$FIXTURE/shell-only" && python3 "$DETECT" --catalog --json)
if printf '%s' "$CATALOG" | python3 -c '
import json, sys
catalog = json.load(sys.stdin)
assert {"php", "python", "javascript", "go", "rust", "bash"} <= set(catalog), sorted(catalog)
assert {"tool": "PHPStan", "install": "https://github.com/phpstan/phpstan"} in catalog["php"]["suggestions"]
assert any(entry["tool"] == "gitleaks" for entry in catalog["go"]["security"])
'; then
    log_pass "--catalog --json from a shell-only directory lists every pack's catalog"
else
    log_fail "--catalog --json" "$CATALOG"
fi

CATALOG_TEXT=$(cd "$FIXTURE/shell-only" && python3 "$DETECT" --catalog)
if echo "$CATALOG_TEXT" | grep -q "PHPStan" && echo "$CATALOG_TEXT" | grep -q "Ruff"; then
    log_pass "--catalog text names PHPStan and Ruff"
else
    log_fail "--catalog text" "$CATALOG_TEXT"
fi

echo ""
echo "=== Preferred tools: offered when the project does not declare them ==="

mkdir -p "$FIXTURE/php-bare"
printf '{ "require": { "symfony/console": "^7.0" } }\n' > "$FIXTURE/php-bare/composer.json"

PREFERRED_ROWS_PY='
import json, sys
for language, offers in json.load(sys.stdin).get("preferred", {}).items():
    for offer in offers:
        print("|".join((language, offer["tool"], offer["install"])))'

preferred_rows() { # <root> <prefer args...>: language|tool|install per offer
    python3 "$DETECT" "$@" --json | python3 -c "$PREFERRED_ROWS_PY"
}

assert_rows "a case-insensitive match, the catalog label and page kept" \
    "$(preferred_rows "$FIXTURE/php-bare" --prefer php=phpstan --prefer php=PhpMetrics)" \
    'php|PHPStan|https://github.com/phpstan/phpstan
php|PhpMetrics (complexity for hotspots)|https://github.com/phpmetrics/PhpMetrics'

assert_rows "a declared tool is not offered, an undeclared one is" \
    "$(preferred_rows "$FIXTURE/php" --prefer php=PHPStan --prefer php=PhpMetrics)" \
    'php|PhpMetrics (complexity for hotspots)|https://github.com/phpmetrics/PhpMetrics'

assert_rows "a security tool is offered under the present language, once" \
    "$(preferred_rows "$FIXTURE/php-bare" --prefer security=Gitleaks --prefer php=gitleaks)" \
    'php|gitleaks|https://github.com/gitleaks/gitleaks'

assert_rows "a language absent from the repository is offered nothing" \
    "$(preferred_rows "$FIXTURE/php-bare" --prefer python=Ruff)" ''

CHECK=$(python3 "$DETECT" --check-preferences --prefer dart="dart analyze" --prefer dart=other \
    --prefer php=Deptrac --prefer php=PHPStan --prefer security=Snyk --prefer security=gitleaks)
assert_rows "--check-preferences names what nothing will act on, and nothing else" "$CHECK" \
'dart: no loaded pack declares this language. Recorded, nothing will act on it.
php: Deptrac is not in the php catalog. Recorded, nothing will act on it.
security: Snyk is not in any pack'"'"'s security_tooling. Recorded, nothing will act on it.'

rm -rf "$FIXTURE"

test_summary
