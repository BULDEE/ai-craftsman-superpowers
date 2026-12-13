#!/usr/bin/env bash
# =============================================================================
# Language registry tests - the file-to-validator routing must come from the
# loaded packs, never from a literal in the engine.
#
# Every assertion here is paired with a known-good control that exercises the
# same harness on a language the engine already knows. Without the control, a
# red result cannot be told apart from a broken fixture, and a green one cannot
# be told apart from a test that never ran the tool.
#
# These are expected to FAIL until the registry lands. That is the point: a
# guard never seen red proves nothing.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
setup_test_env
backup_home_bridges

TMPDIR_BASE=$(mktemp -d "/tmp/craftsman-lang-registry.XXXXXX")
PROJECT_DIR="$TMPDIR_BASE/project/src"
mkdir -p "$PROJECT_DIR"

_ORIG_HOME="$HOME"
export HOME="$TMPDIR_BASE/home"
mkdir -p "$HOME/.claude"

cleanup() {
    cd "$ROOT_DIR" || true
    export HOME="$_ORIG_HOME"
    restore_home_bridges
    cleanup_test_env
    rm -rf "$TMPDIR_BASE"
}
trap cleanup EXIT

# hook_exit <file> - run post-write-check against a path, return its exit code
hook_exit() {
    local target="$1"
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$target" \
        | bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1
    echo $?
}

# hook_output <file> - run post-write-check against a path, return its stdout
hook_output() {
    local target="$1"
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$target" \
        | bash "$ROOT_DIR/hooks/post-write-check.sh" 2>/dev/null
}

echo "=== Language Registry Tests ==="

# --- Fixtures -----------------------------------------------------------------
# A deliberately non-compliant PHP file: no strict_types, non-final class with a
# public setter. It is the control subject, so it must stay in breach of a rule
# the engine blocks on today.
cat > "$PROJECT_DIR/Dirty.php" <<'PHP'
<?php

class Dirty
{
    public $name;

    public function setName($name)
    {
        $this->name = $name;
    }
}
PHP

# Clean PHP: present only to make FILES_DISCOVERED non-zero, so the CI parity
# test reproduces the dangerous case (a mixed repository) rather than the benign
# one where the "no source file was found" guard already speaks up.
cat > "$PROJECT_DIR/Clean.php" <<'PHP'
<?php

declare(strict_types=1);

final class Clean
{
    private function __construct(private readonly string $name)
    {
    }

    public static function create(string $name): self
    {
        return new self($name);
    }
}
PHP

cat > "$PROJECT_DIR/bad.py" <<'PY'
def collect(items=[]):
    try:
        return items
    except:
        return None
PY

cat > "$PROJECT_DIR/bad.sh" <<'SH'
#!/usr/bin/env bash
echo "no safety options set"
SH

cat > "$PROJECT_DIR/service.go" <<'GO'
package main

func main() {
	panic("deliberately in breach of GO001")
}
GO

# --- External pack declaring a language ---------------------------------------
EXT_PACK_DIR="$TMPDIR_BASE/ext-go"
mkdir -p "$EXT_PACK_DIR/hooks"
cat > "$EXT_PACK_DIR/pack.yml" <<'YAML'
name: go
version: "1.0.0"
description: "Go craftsman pack"
compatibility:
  core: ">=2.6.0"
  stack: ["*"]
languages:
  - id: go
    extensions: ["go"]
    entry_markers: ["go.mod"]
    protected_configs: ["golangci.yml"]
    # Deliberately not `go test`: that string is already in the hook's literal
    # list, so it would pass whether or not the registry is consulted.
    test_commands: ["gotestsum"]
    lsp: "gopls"
    validators: ["hooks/go-validator.sh"]
    metrics_dialect: c-like
rules:
  builtin: ["GO001"]
hooks:
  validators: ["hooks/go-validator.sh"]
commands:
  scaffold_types: []
YAML

cat > "$EXT_PACK_DIR/hooks/go-validator.sh" <<'BASH'
#!/usr/bin/env bash
pack_validate_go() {
    local file="$1"
    if grep -q 'panic(' "$file" 2>/dev/null; then
        add_violation "GO001" "panic() in production code - return an error"
    fi
}
BASH

cat > "$HOME/.claude/.craft-config.yml" <<YAML
stack: fullstack
packs:
  external:
    - path: "$EXT_PACK_DIR"
YAML

cd "$TMPDIR_BASE/project" || exit 1

# =============================================================================
# Group A - a language contributed by a pack is routed to its validator
# =============================================================================
echo ""
echo "--- A. Pack-contributed language reaches its validator ---"

php_code=$(hook_exit "$PROJECT_DIR/Dirty.php")
if [[ "$php_code" == "2" ]]; then
    log_pass "control: the hook blocks a non-compliant PHP file (exit 2)"

    go_code=$(hook_exit "$PROJECT_DIR/service.go")
    if [[ "$go_code" == "2" ]]; then
        log_pass "a .go file reaches pack_validate_go and blocks on GO001"
    else
        log_fail "pack-contributed language routed" \
            "expected exit 2 on service.go, got $go_code - the engine's extension list does not include a language its loaded packs declare"
    fi
else
    log_fail "control: hook does not block a non-compliant PHP file" \
        "expected exit 2, got $php_code - the routing assertion below is undetermined, not green"
fi

# The validator being callable is not the same as it being called. The old test
# asserted only the former, which is why it stayed green while the feature was
# dead.
source "$ROOT_DIR/hooks/lib/config.sh"
source "$ROOT_DIR/hooks/lib/pack-loader.sh"
_pack_reset
pack_loader_init "$TMPDIR_BASE/no-internal-packs"
if type pack_validate_go &>/dev/null; then
    log_pass "control: pack_validate_go is defined after loading (necessary, not sufficient)"
else
    log_fail "control: external pack did not load" "pack_validate_go undefined"
fi

# =============================================================================
# Group B - the pipeline sees every file the hook sees
# =============================================================================
echo ""
echo "--- B. Hook and CI agree on which files are validated ---"

ci_output=$(bash "$ROOT_DIR/ci/craftsman-ci.sh" src 2>&1)

if assert_produced_output "craftsman-ci" "$ci_output"; then
    if echo "$ci_output" | grep -qiE 'PHP[0-9]{3}|LAYER[0-9]{3}'; then
        log_pass "control: CI reports violations on the non-compliant PHP file"

        py_hook_code=$(hook_exit "$PROJECT_DIR/bad.py")
        if [[ "$py_hook_code" == "2" ]]; then
            log_pass "control: the hook blocks bad.py (PY004/PY005)"

            if echo "$ci_output" | grep -qE 'PY00[0-9]'; then
                log_pass "CI reports the same Python violations the hook blocks on"
            else
                log_fail "hook/CI parity on Python" \
                    "hook exits 2 on bad.py, CI reports no PY rule - the pipeline never discovered the file"
            fi
        else
            log_fail "control: hook does not block bad.py" \
                "expected exit 2, got $py_hook_code - the parity assertion is undetermined"
        fi

        # A single PHP file must not silence the empty-gate guard for the other
        # languages present. FILES_DISCOVERED counting only php|ts|tsx is what
        # turns a mixed repository into a silent pass.
        # Take the number immediately before "file(s)". Reading the first
        # integer on the line picks up the violation count instead, which made
        # this assertion pass for the wrong reason the first time it went green.
        scanned_line=$(echo "$ci_output" | grep -iE '[0-9]+ file\(s\)' | head -1)
        scanned_count=$(echo "$scanned_line" \
            | grep -oE '[0-9]+ file\(s\)' | grep -oE '^[0-9]+')
        if [[ -n "$scanned_count" && "$scanned_count" -ge 5 ]]; then
            log_pass "CI counts every file a loaded pack claims (got $scanned_count)"
        else
            log_fail "CI file discovery covers loaded packs" \
                "reported '${scanned_line:-nothing}' for 5 claimed files - Python, Bash and Go were never discovered"
        fi
    else
        log_fail "control: CI reports nothing on a non-compliant PHP file" \
            "the CI harness itself is not working, so the parity assertions below are undetermined"
    fi
fi

# =============================================================================
# Group C - severity is resolved by the rules engine, for every rule
# =============================================================================
echo ""
echo "--- C. Rule severity honours project configuration ---"

# Control: a rule that already flows through add_violation must obey an
# `ignore` override. This proves the rules engine is wired into the hook.
cat > "$TMPDIR_BASE/project/.craft-rules.yml" <<'YAML'
rules:
  PHP001: ignore
  PHP002: ignore
  PHP003: ignore
  PHP004: ignore
  PHP005: ignore
  LAYER001: ignore
  LAYER002: ignore
  LAYER003: ignore
  LAYER004: ignore
YAML

php_ignored_code=$(hook_exit "$PROJECT_DIR/Dirty.php")
if [[ "$php_ignored_code" == "0" ]]; then
    log_pass "control: an 'ignore' override in .craft-rules.yml suppresses a blocking rule"
else
    log_fail "control: rules engine override has no effect" \
        "expected exit 0 with every PHP rule ignored, got $php_ignored_code - Group C assertions are undetermined"
fi

# SH001 is declared a blocking rule in ci/doctrine-export.sh but emitted through
# add_warning, which never consults the rules engine. Promoting it must work.
cat > "$TMPDIR_BASE/project/.craft-rules.yml" <<'YAML'
rules:
  SH001: block
YAML

sh_block_code=$(hook_exit "$PROJECT_DIR/bad.sh")
if [[ "$sh_block_code" == "2" ]]; then
    log_pass "SH001 promoted to block by .craft-rules.yml actually blocks"
else
    log_fail "warning-severity rules are configurable" \
        "expected exit 2 with SH001: block, got $sh_block_code - add_warning bypasses rules_severity_for_file, so user configuration has no purchase on it"
fi

cat > "$TMPDIR_BASE/project/.craft-rules.yml" <<'YAML'
rules:
  SH001: ignore
YAML

sh_ignore_output=$(hook_output "$PROJECT_DIR/bad.sh")
if echo "$sh_ignore_output" | grep -q 'SH001'; then
    log_fail "warning-severity rules honour ignore" \
        "SH001 still reported after being set to ignore - the same bypass, in the other direction"
else
    log_pass "SH001 set to ignore is no longer reported"
fi

# =============================================================================
# Group D - capabilities a manifest declares are actually consumed
#
# A capability that is parsed and indexed but that no consumer reads is not a
# feature, it is a field. These assertions are written against the consumer.
# =============================================================================
echo ""
echo "--- D. Declared capabilities reach their consumer ---"

export CLAUDE_PLUGIN_DATA="$TMPDIR_BASE/plugin-data"
mkdir -p "$CLAUDE_PLUGIN_DATA"
# The verification loop's own record of a red run: failed_test_runs in the
# session state, what the end-of-turn and dismissal gates read.
recorded_failures() {
    cat "$CLAUDE_PLUGIN_DATA"/session-state*.json 2>/dev/null | jq -r '.failed_test_runs // [] | .[].command' 2>/dev/null
}
reset_failures() { rm -f "$CLAUDE_PLUGIN_DATA"/session-state*.json; }

# run_failing_test <command> - feed a failed Bash run to the verification hook,
# in the shape Claude Code sends one (a PostToolUseFailure whose `error` names
# the exit code; tests/fixtures/hosts/claude-code). The `tool_result.exit_code`
# this used to send is a field no host sends.
run_failing_test() {
    printf '{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"%s"},"error":"Exit code 1\\nFAILED","is_interrupt":false}' "$1" \
        | bash "$ROOT_DIR/hooks/post-bash-test-verify.sh" >/dev/null 2>&1
    return 0
}

reset_failures
run_failing_test "pytest tests/"
if recorded_failures | grep -q 'pytest'; then
    log_pass "control: a failing known test command is recorded (ADR-0023 loop is live)"

    reset_failures
    run_failing_test "gotestsum ./..."
    if recorded_failures | grep -q 'gotestsum'; then
        log_pass "test_commands declared by a pack drive the verification loop"

        reset_failures
        run_failing_test "poetry run pytest tests/"
        if recorded_failures | grep -q 'pytest'; then
            log_pass "test_launchers declared by a pack reach the verification loop (poetry run from the python pack)"
        else
            log_fail "test_launchers is consumed" \
                "the python pack declares poetry run and the hook did not recognise 'poetry run pytest tests/' as a test run"
        fi
        # The Claude directory refuses a plugin that names a package runner,
        # data included (CR-422): a React runner is recognised through its
        # project path (node_modules/.bin/vitest) or the package script.
        named=$(grep -nE '\b(npx|bunx|uvx|pipx)\b' "$ROOT_DIR"/packs/*/pack.yml)
        [[ -z "$named" ]] && log_pass "no pack names a package runner" \
            || log_fail "a pack names a package runner" "$named"
        if ! grep -qE '\b(npx|bunx|poetry|pipenv)\b' "$ROOT_DIR/hooks/post-bash-test-verify.sh"; then
            log_pass "the hook names no language's launcher: the packs do"
        else
            log_fail "launcher literal in the hook" "$(grep -nE '\b(npx|bunx|poetry|pipenv)\b' "$ROOT_DIR/hooks/post-bash-test-verify.sh" | head -2)"
        fi
    else
        log_fail "test_commands is consumed" \
            "a pack declares 'gotestsum' and the hook ignored it - the deterministic verification loop is blind to every language whose runner is not in its literal list"
    fi
else
    log_fail "control: the verification hook records nothing" \
        "even for pytest - the Group D assertions are undetermined"
fi

# protected_configs: relaxing a quality gate's own config must be refused, and
# which files those are is the packs' knowledge, not the hook's.
run_config_protection() {
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$1" \
        | bash "$ROOT_DIR/hooks/config-protection.sh" >/dev/null 2>&1
    echo $?
}

touch "$PROJECT_DIR/phpstan.neon" "$PROJECT_DIR/golangci.yml"
php_cfg_code=$(run_config_protection "$PROJECT_DIR/phpstan.neon")
if [[ "$php_cfg_code" == "2" ]]; then
    log_pass "control: writing phpstan.neon is refused (config protection is live)"

    go_cfg_code=$(run_config_protection "$PROJECT_DIR/golangci.yml")
    if [[ "$go_cfg_code" == "2" ]]; then
        log_pass "protected_configs declared by a pack are refused too"
    else
        log_fail "protected_configs is consumed" \
            "a pack declares golangci.yml protected and the write was allowed (exit $go_cfg_code)"
    fi
else
    log_fail "control: config protection does not refuse phpstan.neon" \
        "got exit $php_cfg_code - the assertion below is undetermined"
fi

# test_skip_markers: what a skipped test looks like is the packs' knowledge.
# Its consumer is the factory's gate (packs/factory), which reads the manifests
# of the installed packs; the assertion runs that reader, and
# tests/packs/factory_test.py checks that a skip a branch adds reaches the
# gate's report and the review confidence.
skip_languages=$(PYTHONPATH="$ROOT_DIR/packs/factory/scripts" python3 -c '
from factorylib import gate
print(" ".join(sorted(language for language, patterns in gate.skip_markers().items() if patterns)))' 2>/dev/null)
declared_languages=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
    | awk -F'\t' '$2 == "test_skip_markers" {print $1}' | sort -u | tr '\n' ' ')
if [[ -n "$declared_languages" && "$skip_languages " == "$declared_languages" ]]; then
    log_pass "test_skip_markers declared by the packs reach the factory's gate (${skip_languages})"
else
    log_fail "test_skip_markers is consumed" \
        "declared for '${declared_languages}', the gate compiled '${skip_languages}'"
fi

# =============================================================================
# The manifest reader without PyYAML must agree with the one with it.
#
# lang_registry.py carries a hand-rolled fallback, so the manifest format has
# two implementations, and the divergence is silent by construction: a wrong
# registry does not raise, it routes files to the wrong language or to none,
# and the validators simply stop running.
#
# Where the comparison runs, as measured: `scripts/ci-local.sh --ubuntu`
# (scripts/ci-local.Dockerfile pins PyYAML there and the leg sets
# CRAFTSMAN_REQUIRE_PYYAML=1, so its absence fails), and any machine that has
# PyYAML. The host leg and a machine without PyYAML run the fallback only,
# and report the comparison as not run (tests/lib/yaml-parity.sh), which the
# runner counts as skipped and names in its summary.
#
# A trailing block sequence followed by another entry is the case that broke:
# both real packs and fixtures are compared, so the next manifest to use the
# `supersedes:` form documented in CLAUDE.md cannot lose a language quietly.
# =============================================================================
echo ""
echo "=== The fallback manifest reader agrees with PyYAML ==="

NOYAML_DIR="$TMPDIR_BASE/noyaml"
mkdir -p "$NOYAML_DIR"
yaml_parity_blocker "$NOYAML_DIR"

registry_of() {
    python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1" 2>/dev/null
}

# craftsman-ignore: WARN-SH001 - PYTHONPATH here is a one-command environment
# prefix, not a function-scoped variable: `local` would change what it means.
registry_without_pyyaml() {
    PYTHONPATH="$NOYAML_DIR" python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1" 2>/dev/null
}

# Control, decided once. Every comparison below needs two readers: when PyYAML
# is not blocked they are the same reader, and when it is absent there is only
# one. The gate reports either case once, and each comparison reads its verdict.
PARITY_GATE=closed
yaml_parity_gate "$NOYAML_DIR" && PARITY_GATE=open

if [[ "$PARITY_GATE" == open ]]; then
    MULTI_MANIFEST="$TMPDIR_BASE/multi-pack.yml"
    cat > "$MULTI_MANIFEST" <<'YAML'
name: multi
languages:
  - id: first
    extensions: ["one"]
    supersedes:
      - tools/first-check=ONE001
  - id: second
    extensions: ["two"]
    validators: ["hooks/second.sh"]
YAML

    PARITY_BROKEN=""
    for manifest in "$MULTI_MANIFEST" "$ROOT_DIR"/packs/*/pack.yml; do
        if [[ "$(registry_of "$manifest")" != "$(registry_without_pyyaml "$manifest")" ]]; then
            PARITY_BROKEN="${PARITY_BROKEN} ${manifest#$ROOT_DIR/}"
        fi
    done

    if [[ -z "$PARITY_BROKEN" ]]; then
        log_pass "every manifest compiles to the same registry with and without PyYAML"
    else
        log_fail "the two manifest readers disagree" \
            "on:${PARITY_BROKEN} - on a machine without PyYAML those languages are routed wrongly or not at all, and no validator says so"
    fi
fi

# --- literal_syntax has a consumer, and the engine holds no extension table ---
#
# The capability exists so the ratchet blanks comments and strings by the
# grammar a pack declares, never by an extension list in the core. A pack
# fixture declaring `literal_syntax: hash` on an invented extension proves the
# consumer reads it: `# if for while` measures complexity 0 with the
# declaration and 3 without.
LS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-literal-syntax.XXXXXX")"
mkdir -p "$LS_DIR/packs/zed" "$LS_DIR/project"
cat > "$LS_DIR/packs/zed/pack.yml" <<'YML'
name: zed
version: 1.0.0
description: literal syntax fixture
compatibility:
  stack: ["*"]
languages:
  - id: zed
    extensions: [zed]
    literal_syntax: hash
YML
printf 'fn go(a) {\n  # if for while\n  return a\n}\n' > "$LS_DIR/project/main.zed"

_measure_zed() {
    ( cd "$LS_DIR/project" && CLAUDE_PLUGIN_DATA="$LS_DIR/data-$1" bash -c "
        source '$ROOT_DIR/hooks/lib/lang-registry.sh'
        lang_registry_init '$LS_DIR/packs/zed/pack.yml' >/dev/null 2>&1
        python3 '$ROOT_DIR/hooks/lib/ratchet.py' measure main.zed
    " 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["complexity"])' 2>/dev/null )
}
with_syntax=$(_measure_zed with)
sed -i.bak '/literal_syntax/d' "$LS_DIR/packs/zed/pack.yml"
without_syntax=$(_measure_zed without)
if [[ "$with_syntax" == "0" && "$without_syntax" == "3" ]]; then
    log_pass "literal_syntax is read by the ratchet (0 with the declaration, 3 without)"
else
    log_fail "literal_syntax is read by the ratchet" "with=$with_syntax without=$without_syntax"
fi

# A capability key the engine does not know is refused at compile time, by
# name, and the whole language entry is dropped: `lang_registry.py` used to
# skip it silently, so a pack could declare `fake_cap: [x]` and every test in
# this file stayed green while CLAUDE.md claimed the opposite (architecture
# review, MUST-FIX). A typo in `extensions` would have been a language that
# validates nothing, with no word said.
printf '    fake_cap: [x]\n' >> "$LS_DIR/packs/zed/pack.yml"
unknown_key=$( python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$LS_DIR/packs/zed/pack.yml" 2>&1 >/dev/null )
assert_contains "an unknown capability key is refused by name" "$unknown_key" "fake_cap"
unknown_compiled=$( python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$LS_DIR/packs/zed/pack.yml" 2>/dev/null | grep -c "^zed" || true )
if [[ "${unknown_compiled:-0}" -eq 0 ]]; then
    log_pass "and the language entry carrying it is not compiled"
else
    log_fail "and the language entry carrying it is not compiled" "$unknown_compiled row(s) for zed"
fi
sed -i.bak '/fake_cap/d' "$LS_DIR/packs/zed/pack.yml"

# An unknown grammar name is refused at compile time, by name, and the entry
# is dropped rather than passed through. The compiler is asked directly: the
# shell wrapper discards its stderr on purpose (a repository's manifest must
# not corrupt a hook's output), so the refusal is read where it is written.
printf '    literal_syntax: klingon\n' >> "$LS_DIR/packs/zed/pack.yml"
refusal=$( python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$LS_DIR/packs/zed/pack.yml" 2>&1 >/dev/null )
assert_contains "an unknown literal_syntax is refused by name" "$refusal" "klingon"
compiled=$( python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$LS_DIR/packs/zed/pack.yml" 2>/dev/null | grep -c "literal_syntax" || true )
if [[ "${compiled:-0}" -eq 0 ]]; then
    log_pass "and the refused entry never reaches the registry"
else
    log_fail "and the refused entry never reaches the registry" "$compiled row(s) emitted"
fi

# No Python helper in the core may carry an extension table. The ratchet had
# one for a single commit; this is the third-recurrence guard.
literal_tables=$(grep -lE '"\.(py|ts|tsx|js|jsx|php|sh|go|rs)":' "$ROOT_DIR"/hooks/lib/*.py 2>/dev/null || true)
if [[ -z "$literal_tables" ]]; then
    log_pass "no core Python helper carries an extension table"
else
    log_fail "no core Python helper carries an extension table" "$literal_tables"
fi
rm -rf "$LS_DIR"

# CR-362: twelve hooks fire on one write and compile the same registry at once.
# They used to share one temporary file, so one truncated what another was
# about to rename, and the loser said "could not be compiled" (CR-349 canary).

_race_one() {
    export CLAUDE_PLUGIN_DATA="$1" CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
    source "$ROOT_DIR/hooks/lib/config.sh"; source "$ROOT_DIR/hooks/lib/pack-loader.sh"
    pack_loader_init >/dev/null
    lang_for_file /tmp/x/Order.php
}
_registry_race() { # <rounds>: prints "<messages> <answers that are not php>"
    local round n data messages=0 wrong=0
    for (( round = 0; round < $1; round++ )); do
        data=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-reg-race.XXXXXX")
        for n in 1 2 3 4 5 6 7 8 9 10 11 12; do ( _race_one "$data" > "$data/out.$n" 2> "$data/err.$n" ) & done
        wait
        messages=$(( messages + $(cat "$data"/err.* | grep -c "could not be compiled") ))
        for n in "$data"/out.*; do [[ "$(cat "$n")" == php ]] || wrong=$(( wrong + 1 )); done
        rm -rf "$data"
    done
    echo "$messages $wrong"
}
read -r RACE_MESSAGES RACE_WRONG <<< "$(_registry_race 5)"
if [[ "$RACE_MESSAGES" == 0 && "$RACE_WRONG" == 0 ]]; then
    log_pass "twelve hooks compiling one registry at once: no failure message, every one knows PHP (5 rounds)"
else
    log_fail "registry race" "${RACE_MESSAGES} 'could not be compiled', ${RACE_WRONG} wrong answers over 60 hooks"
fi

# =============================================================================
# metrics_dialect is the thing consumed
# =============================================================================
# The extractor accepted "php" and "ts" as spellings of a dialect, the two
# validators passed their language name, and the `metrics_dialect` every pack
# declares was read by nobody: the manifest could say anything. The extractor
# now takes a dialect only, and structural_check_file asks the registry.


echo ""
echo "=== metrics_dialect is the thing consumed ==="
dialect_refusal=$(python3 "$ROOT_DIR/hooks/lib/structural_metrics.py" "$ROOT_DIR/hooks/lib/structural.sh" php 2>&1 >/dev/null; echo "rc=$?")
if echo "$dialect_refusal" | grep -q "rc=2" && echo "$dialect_refusal" | grep -q "not a metrics dialect"; then
    log_pass "structural_metrics.py refuses a language name in place of a dialect (exit 2, named)"
else
    log_fail "structural_metrics.py refuses a language name in place of a dialect" "$dialect_refusal"
fi
if grep -qE 'structural_check_file "\$file" "(php|ts)"' "$ROOT_DIR"/packs/*/hooks/*.sh; then
    log_fail "no validator names its language to the extractor" \
        "$(grep -lE 'structural_check_file "\$file" "(php|ts)"' "$ROOT_DIR"/packs/*/hooks/*.sh | tr '\n' ' ')"
else
    log_pass "no validator names its language to the extractor: the registry decides the dialect"
fi
DIALECT_DIR="$(mktemp -d)"
mkdir -p "$DIALECT_DIR/src"
{
    printf '<?php\nfinal class Big {\n    public function run(): void {\n'
    for _ in $(seq 1 60); do printf '        $x = 1;\n'; done
    printf '    }\n}\n'
} > "$DIALECT_DIR/src/Big.php"
dialect_findings=$(cd "$DIALECT_DIR" && CLAUDE_PLUGIN_DATA="$DIALECT_DIR/data" bash -c "
    source '$ROOT_DIR/hooks/lib/config.sh'
    source '$ROOT_DIR/hooks/lib/pack-loader.sh'
    source '$ROOT_DIR/hooks/lib/structural.sh'
    pack_loader_init >/dev/null 2>&1
    add_violation() { printf '%s\n' \"\$1\"; }
    structural_check_file '$DIALECT_DIR/src/Big.php'" 2>/dev/null)
rm -rf "$DIALECT_DIR"
if echo "$dialect_findings" | grep -q "LOC001"; then
    log_pass "a 60-line PHP method reaches LOC001 through the dialect the symfony pack declares"
else
    log_fail "a 60-line PHP method reaches LOC001 through the dialect the symfony pack declares" "got '$dialect_findings'"
fi

echo ""
echo "--- E. A poisoned cache is rebuilt, a failed compile leaves the previous one ---"
# Independent verification (2026-09-15) found zero-line lang-known-*.tsv caches
# from a compile that failed a month earlier and disabled every pack validator
# for any hook reading them: pre-write saw no language and exited 0.
REG_DATA=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-reg-poison.XXXXXX")
( export CLAUDE_PLUGIN_DATA="$REG_DATA" CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
  source "$ROOT_DIR/hooks/lib/config.sh"; source "$ROOT_DIR/hooks/lib/pack-loader.sh"; pack_loader_init >/dev/null 2>&1
  for f in "$REG_DATA"/lang-known-*.tsv; do : > "$f"; done   # poison: keep the files, empty them
  pack_loader_init >/dev/null 2>&1
  lang_for_file /tmp/x/Order.php )
if [[ "$( cd "$REG_DATA" && export CLAUDE_PLUGIN_DATA="$REG_DATA" CLAUDE_PLUGIN_ROOT="$ROOT_DIR"; source "$ROOT_DIR/hooks/lib/config.sh"; source "$ROOT_DIR/hooks/lib/pack-loader.sh"; pack_loader_init >/dev/null 2>&1; lang_for_file /tmp/x/Order.php )" == "php" ]] \
    && [[ -s "$(ls "$REG_DATA"/lang-known-*.tsv | head -1)" ]]; then
    log_pass "an empty registry cache is treated as stale and rebuilt; the language is known again"
else
    log_fail "poisoned cache" "$(ls -la "$REG_DATA" | grep lang-known | head -2 | tr '\n' ' ')"
fi
# a compile that fails must not replace the cache with nothing
GOOD=$(ls "$REG_DATA"/lang-known-*.tsv | head -1); BEFORE=$(wc -l < "$GOOD" | tr -d ' ')
( export CLAUDE_PLUGIN_DATA="$REG_DATA" CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
  source "$ROOT_DIR/hooks/lib/config.sh"; source "$ROOT_DIR/hooks/lib/lang-registry.sh"
  touch "$ROOT_DIR/packs/python/pack.yml" 2>/dev/null   # a manifest newer than the cache: rebuild wanted
  _LANG_REGISTRY_BUILDER=/bin/false _lang_registry_build_cache known "$ROOT_DIR"/packs/*/pack.yml >/dev/null 2>"$REG_DATA/err" )
AFTER=$(wc -l < "$GOOD" | tr -d ' ')
if [[ "$AFTER" == "$BEFORE" && "$AFTER" -gt 0 ]] && grep -q "could not be compiled" "$REG_DATA/err"; then
    log_pass "a compile that fails leaves the previous registry in place and says so"
else
    log_fail "failed compile" "before=$BEFORE after=$AFTER err=$(cat "$REG_DATA/err" | head -1)"
fi
rm -rf "$REG_DATA"

# --- debt_function_lines has a consumer, and a bad value is refused ---
echo ""
echo "--- debt_function_lines is read by the debt gate ---"
DEBT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-debt-cap.XXXXXX")
declared_bash=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR/packs/bash/pack.yml" | awk -F'\t' '$1 == "bash" && $2 == "debt_function_lines" {print $3}')
declared_python=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR/packs/python/pack.yml" | awk -F'\t' '$1 == "python" && $2 == "debt_function_lines" {print $3}')
if [[ "$declared_bash" == "30" && "$declared_python" == "25" ]]; then
    log_pass "bash and python declare the limits their rules state (30 and 25)"
else
    log_fail "debt_function_lines declared" "bash='$declared_bash' python='$declared_python'"
fi
printf 'name: fake\nversion: "1"\nlanguages:\n  - id: fake\n    extensions: [fk]\n    debt_function_lines: abc\n' > "$DEBT_DIR/pack.yml"
refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$DEBT_DIR/pack.yml" 2>&1 >/dev/null)
bad_rows=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$DEBT_DIR/pack.yml" 2>/dev/null | grep -c debt_function_lines)
if [[ "$refused" == *"debt_function_lines 'abc'"* && "$bad_rows" == "0" ]]; then
    log_pass "a limit that is not a whole number is refused, by name, and not compiled"
else
    log_fail "bad debt limit" "stderr='$refused' rows=$bad_rows"
fi
rm -rf "$DEBT_DIR"

# --- symbol_patterns has a consumer, and a pattern outside the dialect is refused ---
echo ""
echo "--- symbol_patterns is read by the reuse map ---"
# The languages the map reports as mapped are the ones the packs declare for.
symbol_patterns_reach_the_map() { # <empty git repository>
    local declared_symbols all_languages not_mapped mapped_symbols
    declared_symbols=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
        | awk -F'\t' '$2 == "symbol_patterns" {print $1}' | sort -u | tr '\n' ' ')
    all_languages=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
        | awk -F'\t' '{print $1}' | sort -u)
    not_mapped=$(env -u CRAFTSMAN_LANG_REGISTRY python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$1" \
        | sed -n 's/^not mapped: \([^ ]*\) (declares no symbol_patterns)$/\1/p' | sort -u)
    mapped_symbols=$(comm -23 <(printf '%s\n' "$all_languages") <(printf '%s\n' "$not_mapped") | tr '\n' ' ')
    if [[ "$declared_symbols" == "bash go php python rust typescript " && "$mapped_symbols" == "$declared_symbols" ]]; then
        log_pass "symbol_patterns declared by the packs reach the reuse map (${mapped_symbols})"
    else
        log_fail "symbol_patterns is consumed" "declared for '${declared_symbols}', mapped '${mapped_symbols}'"
    fi
}

# A pattern outside the shared dialect is refused by name and never compiled.
symbol_patterns_refused() { # <scratch directory>
    local refused bad_rows
    cat > "$1/pack.yml" <<'YAML'
name: fake
version: "1"
languages:
  - id: perlish
    extensions: [pl1]
    symbol_patterns:
      - '^function\s+(x)'
  - id: nogroup
    extensions: [pl2]
    symbol_patterns:
      - '^function [a-z]+'
  - id: unclosed
    extensions: [pl3]
    symbol_patterns:
      - '(unclosed'
YAML
    refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack.yml" 2>&1 >/dev/null)
    bad_rows=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack.yml" 2>/dev/null | grep -c symbol_patterns)
    if [[ "$refused" == *"'^function\s+(x)'"* && "$refused" == *"'^function [a-z]+'"* \
        && "$refused" == *"'(unclosed'"* && "$bad_rows" == "0" ]]; then
        log_pass "a pattern grep -E reads differently, with no group or that does not compile is refused, by name"
    else
        log_fail "bad symbol patterns" "stderr='$refused' rows=$bad_rows"
    fi
}

# The fallback reader compiles the refusal manifest as PyYAML does, where both run.
symbol_patterns_parity() { # <scratch directory holding pack.yml>
    [[ "$PARITY_GATE" == open ]] || return 0
    if [[ "$(registry_of "$1/pack.yml")" == "$(registry_without_pyyaml "$1/pack.yml")" ]]; then
        log_pass "the refused patterns compile identically without PyYAML"
    else
        log_fail "symbol_patterns parity" "the fallback reader compiles the refusal manifest differently"
    fi
}

SYMBOL_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-symbol-cap.XXXXXX")
git -C "$SYMBOL_DIR" init -q
symbol_patterns_reach_the_map "$SYMBOL_DIR"
symbol_patterns_refused "$SYMBOL_DIR"
symbol_patterns_parity "$SYMBOL_DIR"
rm -rf "$SYMBOL_DIR"

# --- conventional_names has a consumer, and an entry that does not compile is refused ---
echo ""
echo "--- conventional_names is read by the reuse map ---"
# The witness: a scratch language declares `main` conventional, and the map
# built from that registry keeps both helpers and drops both mains. A test on
# the compiled rows alone would pass with nothing reading them.
conventional_fixture() { # <scratch directory>: a registry and a repository
    mkdir -p "$1/pack" "$1/repo"
    cat > "$1/pack/pack.yml" <<'YAML'
name: conv
version: "1"
languages:
  - id: conv
    extensions: [cv1]
    symbol_patterns:
      - '^def[ \t]+([a-z_]+)'
    conventional_names:
      - 'main'
YAML
    python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack/pack.yml" > "$1/registry.tsv" 2>/dev/null
    printf 'def main\ndef helper\n' > "$1/repo/one.cv1"
    printf 'def main\ndef helper\n' > "$1/repo/two.cv1"
    git -C "$1/repo" init -q
    git -C "$1/repo" add one.cv1 two.cv1
    git -C "$1/repo" -c user.email=t@example.com -c user.name=t commit -qm init
}

conventional_names_reach_the_map() { # <scratch directory>
    local map helpers mains
    conventional_fixture "$1"
    map=$(CRAFTSMAN_LANG_REGISTRY="$1/registry.tsv" python3 "$ROOT_DIR/hooks/lib/reuse_map.py" map "$1/repo")
    helpers=$(printf '%s\n' "$map" | awk -F'\t' 'NF == 4 && $2 == "helper"' | wc -l | tr -d ' ')
    mains=$(printf '%s\n' "$map" | awk -F'\t' 'NF == 4 && $2 == "main"' | wc -l | tr -d ' ')
    if [[ "$helpers" == "2" && "$mains" == "0" ]]; then
        log_pass "conventional_names reaches the reuse map: both helpers mapped, no main"
    else
        log_fail "conventional_names is consumed" "helper rows $helpers, main rows $mains"
    fi
}

# The languages the real packs declare conventional names for.
conventional_names_declared() {
    local declared
    declared=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
        | awk -F'\t' '$2 == "conventional_names" {print $1}' | sort -u | tr '\n' ' ')
    if [[ "$declared" == "bash go python rust " ]]; then
        log_pass "the packs declare conventional_names for bash go python rust"
    else
        log_fail "conventional_names declared set" "got '${declared}'"
    fi
}

conventional_rows() { # <manifest> <value>
    registry_of "$1" | awk -F'\t' -v value="$2" '$2 == "conventional_names" && $3 == value' | wc -l | tr -d ' '
}

# An entry Python does not compile is refused by name, and the others still compile.
conventional_names_refused() { # <scratch directory>
    local refused
    cat > "$1/refused.yml" <<'YAML'
name: fake
version: "1"
languages:
  - id: unclosedconv
    extensions: [cv2]
    conventional_names:
      - '(unclosed'
      - 'main'
YAML
    refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/refused.yml" 2>&1 >/dev/null)
    if [[ "$refused" == *"conventional_names '(unclosed'"* \
        && "$(conventional_rows "$1/refused.yml" '(unclosed')" == "0" \
        && "$(conventional_rows "$1/refused.yml" main)" == "1" ]]; then
        log_pass "a conventional name that does not compile is refused, by name, and the others compile"
    else
        log_fail "bad conventional names" "stderr='$refused' rows: $(registry_of "$1/refused.yml")"
    fi
}

# The fallback reader compiles the refusal manifest as PyYAML does, where both run.
conventional_names_parity() { # <scratch directory holding refused.yml>
    [[ "$PARITY_GATE" == open ]] || return 0
    if [[ "$(registry_of "$1/refused.yml")" == "$(registry_without_pyyaml "$1/refused.yml")" ]]; then
        log_pass "the refused conventional names compile identically without PyYAML"
    else
        log_fail "conventional_names parity" "the fallback reader compiles the refusal manifest differently"
    fi
}

CONV_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-conv-cap.XXXXXX")
conventional_names_reach_the_map "$CONV_DIR"
conventional_names_declared
conventional_names_refused "$CONV_DIR"
conventional_names_parity "$CONV_DIR"
rm -rf "$CONV_DIR"

# --- domain_type_patterns and scalar_member_patterns have a consumer ---
echo ""
echo "--- domain_type_patterns and scalar_member_patterns are read by the domain primitive check ---"
# The languages the real packs declare both for: PHP and TypeScript only.
domain_patterns_declared() {
    local capability declared
    for capability in domain_type_patterns scalar_member_patterns; do
        declared=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null \
            | awk -F'\t' -v cap="$capability" '$2 == cap {print $1}' | sort -u | tr '\n' ' ')
        if [[ "$declared" == "php typescript " ]]; then
            log_pass "the packs declare $capability for php typescript"
        else
            log_fail "$capability declared set" "got '${declared}'"
        fi
    done
}

# An entry that does not compile, or that lacks a group its reader names, is
# refused by name, and the valid entry beside it still compiles.
domain_patterns_refused() { # <scratch directory>
    local refused rows
    cat > "$1/refused.yml" <<'YAML'
name: fake
version: "1"
languages:
  - id: badprim
    extensions: [bp1]
    domain_type_patterns:
      - '(unclosed'
      - '^type ([A-Z][a-z]+)'
      - '^type (?P<type>[A-Z][a-z]+)'
    scalar_member_patterns:
      - '(?P<member>[a-z]+): int'
      - '(?P<scalar>int) (?P<other>[a-z]+)'
YAML
    refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/refused.yml" 2>&1 >/dev/null)
    rows=$(registry_of "$1/refused.yml" | awk -F'\t' '$2 ~ /^(domain_type|scalar_member)_patterns$/ {print $2 "=" $3}')
    if [[ "$refused" == *"domain_type_patterns '(unclosed'"* \
        && "$refused" == *"domain_type_patterns '^type ([A-Z][a-z]+)', which has no named group type"* \
        && "$refused" == *"scalar_member_patterns '(?P<member>[a-z]+): int', which has no named group scalar"* \
        && "$refused" == *"scalar_member_patterns '(?P<scalar>int) (?P<other>[a-z]+)', which has no named group member"* \
        && "$rows" == "domain_type_patterns=^type (?P<type>[A-Z][a-z]+)" ]]; then
        log_pass "a domain pattern that does not compile or lacks its named group is refused, by name, and the valid one compiles"
    else
        log_fail "bad domain patterns" "stderr='$refused' rows='$rows'"
    fi
}

domain_patterns_parity() { # <scratch directory holding refused.yml>
    [[ "$PARITY_GATE" == open ]] || return 0
    if [[ "$(registry_of "$1/refused.yml")" == "$(registry_without_pyyaml "$1/refused.yml")" ]]; then
        log_pass "the refused domain patterns compile identically without PyYAML"
    else
        log_fail "domain patterns parity" "the fallback reader compiles the refusal manifest differently"
    fi
}

# The witness: a scratch language declares both, and the helper reading that
# registry reports a new bare member beside the domain's own type. A test on
# the compiled rows alone would pass with nothing reading them.
domain_patterns_reach_the_check() { # <scratch directory>
    local found
    mkdir -p "$1/pack" "$1/repo/src/domain"
    cat > "$1/pack/pack.yml" <<'YAML'
name: prim
version: "1"
languages:
  - id: prim
    extensions: [pm1]
    domain_type_patterns:
      - '^type (?P<type>[A-Z][a-z]+) wraps int$'
    scalar_member_patterns:
      - '(?P<member>[a-z]+): (?P<scalar>int)'
YAML
    python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack/pack.yml" > "$1/registry.tsv" 2>/dev/null
    printf 'type Cents wraps int\n' > "$1/repo/src/domain/money.pm1"
    printf 'total: int\n' > "$1/repo/src/domain/order.pm1"
    git -C "$1/repo" init -q
    git -C "$1/repo" add src
    found=$(jq -n '{tool_input: {content: "total: int\n"}}' \
        | CRAFTSMAN_LANG_REGISTRY="$1/registry.tsv" python3 "$ROOT_DIR/hooks/lib/domain_primitive.py" check "$1/repo/src/domain/order.pm1")
    if [[ "$found" == "$(printf '1\ttotal\tint\tCents\tsrc/domain/money.pm1:1')" ]]; then
        log_pass "the domain primitive check reads both capabilities: total beside Cents is reported"
    else
        log_fail "domain patterns are consumed" "helper printed '$found'"
    fi
}

PRIM_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-prim-cap.XXXXXX")
domain_patterns_declared
domain_patterns_refused "$PRIM_DIR"
domain_patterns_parity "$PRIM_DIR"
domain_patterns_reach_the_check "$PRIM_DIR"
rm -rf "$PRIM_DIR"

# --- fixers has a consumer, and a malformed entry is refused ---
echo ""
echo "--- fixers has a consumer, and a malformed entry is refused ---"
# The consumer is hooks/pre-write-check.sh, through lang_fixer: the end-to-end
# witness is tests/core/test-write-fixers.sh. Here, the compile and the lookup.
fixers_manifest() { # <scratch directory> <fixers entry>...
    local dir="$1"
    shift
    printf 'name: fix\nversion: "1"\nlanguages:\n  - id: zed\n    extensions: [zed]\n    fixers:\n' > "$dir/pack.yml"
    printf "      - '%s'\n" "$@" >> "$dir/pack.yml"
}

FIXERS_REFUSED=('ZED001' '=hooks/x.sh' 'ZED001=' 'ZED001=/tmp/x.sh' 'ZED001=../x.sh')

fixers_not_named() { # <stderr>: the refused entries it does not name
    local entry
    for entry in "${FIXERS_REFUSED[@]}"; do
        [[ "$1" == *"fixers '${entry}'"* ]] || printf " '%s'" "$entry"
    done
}

fixers_refused() { # <scratch directory>
    local refused rows missing
    fixers_manifest "$1" "${FIXERS_REFUSED[@]}"
    refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack.yml" 2>&1 >/dev/null)
    rows=$(registry_of "$1/pack.yml")
    missing=$(fixers_not_named "$refused")
    if [[ -z "$missing" && "$rows" != *$'\tfixers\t'* && "$rows" == "zed"$'\t'"extensions"$'\t'"zed"* ]]; then
        log_pass "a malformed fixer entry is refused, by name, and the language still compiles"
    else
        log_fail "bad fixers" "not named:${missing} stderr='$refused' rows='$rows'"
    fi
}

fixers_accepted() { # <scratch directory>
    local rows expected
    fixers_manifest "$1" 'ZED001=hooks/fix.sh'
    rows=$(registry_of "$1/pack.yml" | awk -F'\t' '$2 == "fixers"')
    expected="zed"$'\t'"fixers"$'\t'"ZED001=hooks/fix.sh"$'\t'"$(cd "$1" && pwd)"
    if [[ "$rows" == "$expected" ]]; then
        log_pass "an accepted fixer compiles to one row <lang> fixers <RULE>=<script> <pack_dir>"
    else
        log_fail "fixers row" "got '$rows', expected '$expected'"
    fi
}

fixers_lookup() { # <scratch directory holding the accepted pack.yml>
    local found other dir
    dir=$(cd "$1" && pwd)
    found=$(CLAUDE_PLUGIN_DATA="$1/data" bash -c "
        source '$ROOT_DIR/hooks/lib/lang-registry.sh'
        lang_registry_init '$dir/pack.yml' >/dev/null 2>&1
        lang_fixer zed ZED001" 2>/dev/null)
    other=$(CLAUDE_PLUGIN_DATA="$1/data" bash -c "
        source '$ROOT_DIR/hooks/lib/lang-registry.sh'
        lang_registry_init '$dir/pack.yml' >/dev/null 2>&1
        lang_fixer zed OTHER001" 2>/dev/null)
    if [[ "$found" == "$dir/hooks/fix.sh" && -z "$other" ]]; then
        log_pass "lang_fixer names the fixer's absolute path, and nothing for a rule without one"
    else
        log_fail "lang_fixer" "ZED001 -> '$found' (expected '$dir/hooks/fix.sh'), OTHER001 -> '$other'"
    fi
}

fixers_parity() { # <scratch directory holding pack.yml>
    [[ "$PARITY_GATE" == open ]] || return 0
    fixers_manifest "$1" "${FIXERS_REFUSED[@]}" 'ZED001=hooks/fix.sh'
    if [[ "$(registry_of "$1/pack.yml")" == "$(registry_without_pyyaml "$1/pack.yml")" ]]; then
        log_pass "the fixers manifest compiles identically without PyYAML"
    else
        log_fail "fixers parity" "the fallback reader compiles the fixers manifest differently"
    fi
}

FIX_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-fixers-cap.XXXXXX")
fixers_refused "$FIX_DIR"
fixers_accepted "$FIX_DIR"
fixers_lookup "$FIX_DIR"
fixers_parity "$FIX_DIR"
rm -rf "$FIX_DIR"

# --- quality_tooling, quality_suggestions and security_tooling are read by the tooling detector ---
echo ""
echo "--- quality_tooling, quality_suggestions and security_tooling are read by the tooling detector ---"
# The witness: a scratch language declares one row of each, and the detector
# run on that registry hands them back field for field. A test on the compiled
# rows alone would pass with nothing reading them.
tooling_fixture() { # <scratch directory>: a registry and a project
    mkdir -p "$1/pack" "$1/project"
    cat > "$1/pack/pack.yml" <<'YAML'
name: zedtools
version: "1"
languages:
  - id: zed
    extensions: [zd1]
    entry_markers: [zed.mod]
    quality_tooling:
      - 'zedlint|ZedLint|zedlint --json'
    quality_suggestions:
      - 'ZedLint|zed get zedlint'
    security_tooling:
      - 'zedaudit|zed audit|known CVEs, history included'
    quality_configs:
      - '.zedrc|ZedLint|zedlint --json'
YAML
    python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/pack/pack.yml" > "$1/registry.tsv" 2>/dev/null
}

zed_detect() { # <scratch directory> <jq filter>
    CRAFTSMAN_LANG_REGISTRY="$1/registry.tsv" python3 "$ROOT_DIR/hooks/lib/tooling_detect.py" "$1/project" --json | jq -r "$2"
}

tooling_reaches_the_detector() { # <scratch directory>
    local suggested security declared
    tooling_fixture "$1"
    : > "$1/project/zed.mod"
    suggested=$(zed_detect "$1" '.suggestions.zed[] | .tool + "|" + .install')
    security=$(zed_detect "$1" '.security.zed[] | .tool + "|" + .command + "|" + .catches')
    printf 'require zedlint\n' > "$1/project/zed.mod"
    declared=$(zed_detect "$1" '.languages.zed.declared[0].report_command')
    if [[ "$suggested" == "ZedLint|zed get zedlint" \
        && "$security" == "zedaudit|zed audit|known CVEs, history included" \
        && "$declared" == "zedlint --json" ]]; then
        log_pass "the three tooling capabilities reach the detector, field for field"
    else
        log_fail "tooling capabilities are consumed" \
            "suggested='$suggested' security='$security' declared='$declared'"
    fi
}

# A quality_configs file at the project root declares its tool: the
# detector reports it and suggests nothing. Without the file, nothing is declared.
quality_configs_reach_the_detector() { # <scratch directory>
    local declared suggested absent
    tooling_fixture "$1"
    : > "$1/project/zed.mod"
    : > "$1/project/.zedrc"
    declared=$(zed_detect "$1" '.languages.zed.declared[0] | .tool + "|" + .report_command')
    suggested=$(zed_detect "$1" '.suggestions | has("zed")')
    rm -f "$1/project/.zedrc"
    absent=$(zed_detect "$1" '.languages.zed.declared | length')
    if [[ "$declared" == "ZedLint|zedlint --json" && "$suggested" == "false" && "$absent" == "0" ]]; then
        log_pass "a quality_configs file at the root declares its tool, and only when present"
    else
        log_fail "quality_configs are consumed" \
            "declared='$declared' suggested='$suggested' absent='$absent'"
    fi
}

# An entry with the wrong field count or an empty field is refused by name,
# and the language's other rows still compile. A quality_configs file that is
# not a bare file name is refused too.
tooling_refused_manifest() { # <scratch directory>: writes refused.yml
    cat > "$1/refused.yml" <<'YAML'
name: fake
version: "1"
languages:
  - id: badtools
    extensions: [bt1]
    quality_tooling:
      - 'a|b'
      - 'a||c'
      - 'good|Good|good --json'
    quality_configs:
      - '.a|A'
      - '.b||b --json'
      - 'sub/.c|C|c --json'
      - '..|D|d --json'
      - '.good|Good|good --json'
YAML
}

tooling_refused() { # <scratch directory>
    local refused rows
    tooling_refused_manifest "$1"
    refused=$(python3 "$ROOT_DIR/hooks/lib/lang_registry.py" "$1/refused.yml" 2>&1 >/dev/null)
    rows=$(registry_of "$1/refused.yml")
    if [[ "$refused" == *"quality_tooling 'a|b'"* && "$refused" == *"quality_tooling 'a||c'"* \
        && "$(printf '%s\n' "$rows" | grep -c $'\tquality_tooling\t')" == "1" \
        && "$refused" == *"quality_configs '.a|A'"* && "$refused" == *"quality_configs '.b||b --json'"* \
        && "$refused" == *"quality_configs 'sub/.c|C|c --json'"* && "$refused" == *"quality_configs '..|D|d --json'"* \
        && "$(printf '%s\n' "$rows" | grep -c $'\tquality_configs\t')" == "1" \
        && "$rows" == *$'\textensions\tbt1\t'* ]]; then
        log_pass "a tooling entry with the wrong field count is refused, by name, and the others compile"
    else
        log_fail "bad tooling entries" "stderr='$refused' rows='$rows'"
    fi
}

# The fallback reader compiles the refusal manifest as PyYAML does, where both run.
tooling_parity() { # <scratch directory holding refused.yml>
    [[ "$PARITY_GATE" == open ]] || return 0
    if [[ "$(registry_of "$1/refused.yml")" == "$(registry_without_pyyaml "$1/refused.yml")" ]]; then
        log_pass "the refused tooling entries compile identically without PyYAML"
    else
        log_fail "tooling parity" "the fallback reader compiles the refusal manifest differently"
    fi
}

TOOL_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-tooling-cap.XXXXXX")
tooling_reaches_the_detector "$TOOL_DIR"
quality_configs_reach_the_detector "$TOOL_DIR"
tooling_refused "$TOOL_DIR"
tooling_parity "$TOOL_DIR"
rm -rf "$TOOL_DIR"

# --- An unbuilt registry is not an empty claim (CR-473) ------------------------
# No pack loaded is a legitimate empty registry, and packs that loaded with a
# python3 that does not run are a registry that could not be built: the write
# hooks pass the first in silence and refuse the second.
unbuilt_state() { # <PATH> <pack.yml>...: "<unbuilt>|<reason>"
    local search_path="$1"
    shift
    (
        source "$ROOT_DIR/hooks/lib/lang-registry.sh"
        _CRAFTSMAN_CACHE_DIR=""
        PATH="$search_path"
        lang_registry_init "$@"
        if lang_registry_unbuilt; then
            printf 'yes|%s' "$(lang_registry_unbuilt_reason)"
        else
            printf 'no|'
        fi
    )
}
UNBUILT_STUB=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-unbuilt.XXXXXX")
printf '#!/bin/sh\nexit 127\n' > "$UNBUILT_STUB/python3"
chmod +x "$UNBUILT_STUB/python3"
SYMFONY_MANIFEST="$ROOT_DIR/packs/symfony/pack.yml"
if [[ "$(unbuilt_state "$PATH")" == "no|" ]]; then
    log_pass "no pack loaded is an empty registry, not an unbuilt one"
else
    log_fail "unbuilt with no pack" "got $(unbuilt_state "$PATH")"
fi
if [[ "$(unbuilt_state "$PATH" "$SYMFONY_MANIFEST")" == "no|" ]]; then
    log_pass "a pack loaded with a working python3 builds the registry"
else
    log_fail "unbuilt with python3" "got $(unbuilt_state "$PATH" "$SYMFONY_MANIFEST")"
fi
state=$(unbuilt_state "$UNBUILT_STUB:$PATH" "$SYMFONY_MANIFEST")
if [[ "$state" == "yes|python3 exits 127 when started"* ]]; then
    log_pass "a pack loaded with a python3 that exits 127 is an unbuilt registry, and the reason names it"
else
    log_fail "unbuilt with a broken python3" "got $state"
fi
rm -rf "$UNBUILT_STUB"

test_summary
