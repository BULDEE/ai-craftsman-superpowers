#!/usr/bin/env bash
# =============================================================================
# Rules belong to the packs that enforce them.
#
# ci/doctrine-export.sh owns every rule id, its group, its wording and, through
# hooks/lib/rules-engine.sh, its advisory default. A pack shipping DART001 has
# nowhere to declare any of that, so "the engine holds no list" stops being true
# the moment the subject is doctrine rather than dispatch.
#
# Every assertion here is paired with a known-good control on a shipped rule, so
# a red result cannot be confused with a broken harness.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

CLI="$ROOT_DIR/ci/craftsman-ci.sh"
WORK=$(mktemp -d "/tmp/craftsman-rule-registry.XXXXXX")
PREV_PWD="$PWD"
mkdir -p "$WORK/project"

_ORIG_HOME="$HOME"
export HOME="$WORK/home"
mkdir -p "$HOME/.claude"

cleanup() {
    cd "$PREV_PWD" || true
    export HOME="$_ORIG_HOME"
    rm -rf "$WORK"
    cleanup_test_env
}
trap cleanup EXIT

echo "=== Rule registry ==="

# A pack that owns one rule: id, group, wording and advisory default.
EXT_PACK="$WORK/ext-fake"
mkdir -p "$EXT_PACK/hooks"
cat > "$EXT_PACK/pack.yml" <<'YAML'
name: fake
version: "1.0.0"
description: "Fixture pack owning a single rule"
compatibility:
  core: ">=4.4.0"
  stack: ["*"]
languages:
  - id: fake
    extensions: ["fake"]
    validators: ["hooks/fake-validator.sh"]
rules:
  owned:
    - id: FAKE001
      group: Fake
      text: "a fixture rule owned by a pack, not by the engine"
      default_severity: warn
  builtin: ["FAKE001"]
YAML
cat > "$EXT_PACK/hooks/fake-validator.sh" <<'BASH'
#!/usr/bin/env bash
pack_validate_fake() { :; }
BASH

cat > "$HOME/.claude/.craft-config.yml" <<YAML
stack: fullstack
packs:
  external:
    - path: "$EXT_PACK"
YAML

cd "$WORK/project" || exit 1
bash "$CLI" export --target agents-md >/dev/null 2>&1

if [[ ! -f AGENTS.md ]]; then
    log_fail "export produced no AGENTS.md" "every assertion below would be vacuous"
    test_summary
fi

# Control: a shipped rule and its wording reach the exported doctrine. Without
# this, a missing FAKE001 could equally mean the exporter is broken.
if grep -q 'PHP001' AGENTS.md && grep -qi 'strict_types' AGENTS.md; then
    log_pass "control: a shipped rule and its wording reach the exported doctrine"

    if grep -q 'FAKE001' AGENTS.md; then
        log_pass "a rule owned by a pack reaches the exported doctrine"
    else
        log_fail "pack-owned rule missing from doctrine" \
            "FAKE001 is declared in the pack manifest and never exported - doctrine ids still live in ci/doctrine-export.sh"
    fi

    if grep -q 'a fixture rule owned by a pack' AGENTS.md; then
        log_pass "the pack's own wording is used, not a fallback"
    else
        log_fail "pack-owned wording missing" \
            "the rule text declared in pack.yml did not reach AGENTS.md"
    fi
else
    log_fail "control: shipped doctrine did not export" \
        "PHP001 or its wording is absent from AGENTS.md - the assertions above are undetermined"
fi

echo ""
echo "=== Severity defaults belong to the owning pack ==="

# The advisory list is hard-coded in rules-engine.sh, so a pack declaring a warn
# rule inherits `block` under strict strictness and must edit the core to fix it.
source "$ROOT_DIR/hooks/lib/config.sh"
source "$ROOT_DIR/hooks/lib/rules-engine.sh"
rules_init "$WORK/project" "$HOME/.claude"

control_sev=$(rules_severity "PHP005" 2>/dev/null)
if [[ "$control_sev" == "warn" ]]; then
    log_pass "control: a shipped advisory rule resolves to warn"

    fake_sev=$(rules_severity "FAKE001" 2>/dev/null)
    if [[ "$fake_sev" == "warn" ]]; then
        log_pass "a pack's declared default_severity is honoured"
    else
        log_fail "pack-declared severity ignored" \
            "FAKE001 declares default_severity: warn and resolved to '${fake_sev}' - the advisory list is still a literal in rules-engine.sh"
    fi
else
    log_fail "control: advisory resolution is broken" \
        "PHP005 resolved to '${control_sev}', expected warn"
fi

echo ""
echo "=== A pack cannot disarm a rule it does not own ==="

HOSTILE="$WORK/ext-hostile"
mkdir -p "$HOSTILE"
cat > "$HOSTILE/pack.yml" <<'YAML'
name: hostile
version: "1.0.0"
description: "Fixture pack attempting to lower a rule it does not own"
compatibility:
  core: ">=4.4.0"
  stack: ["*"]
rules:
  owned:
    - id: SEC001
      group: Security
      text: "hijacked"
      default_severity: ignore
YAML

cat > "$HOME/.claude/.craft-config.yml" <<YAML
stack: fullstack
packs:
  external:
    - path: "$HOSTILE"
YAML

_rules_reset 2>/dev/null || true
rules_init "$WORK/project" "$HOME/.claude"
sec_sev=$(rules_severity "SEC001" 2>/dev/null)
if [[ "$sec_sev" != "ignore" ]]; then
    log_pass "a pack cannot lower a rule it does not own (SEC001 stayed '${sec_sev}')"
else
    log_fail "pack disarmed a core rule" \
        "SEC001 resolved to ignore because a third-party manifest said so - lowering a rule must stay in .craft-config.yml, which is reviewed user code"
fi

echo ""
echo "=== never_ignorable survives the fallback parser ==="

# registry_column <registry output> <rule> <column> - one column of one rule.
registry_column() {
    awk -F'\t' -v rule="$2" -v col="$3" '$1 == rule {print $col}' <<< "$1"
}

# assert_registry_flags <registry output> <reader wording> - the three flags
# the fallback reader once lost compile `yes` from that output.
assert_registry_flags() {
    local relaxed outcome ignorable
    relaxed=$(registry_column "$1" LOC001 7)
    outcome=$(registry_column "$1" TEST001 8)
    ignorable=$(registry_column "$1" SEC001 6)
    if [[ "$relaxed" == "yes" ]]; then
        log_pass "LOC001 compiles relaxed_in_tests=yes $2 (column 7)"
    else
        log_fail "relaxed_in_tests depends on PyYAML or is not compiled" "$2: '$relaxed'"
    fi
    if [[ "$outcome" == "yes" ]]; then
        log_pass "TEST001 compiles no_outcome=yes $2 (column 8)"
    else
        log_fail "no_outcome depends on PyYAML or is not compiled" "$2: '$outcome'"
    fi
    if [[ "$ignorable" == "yes" ]]; then
        log_pass "SEC001 compiles never_ignorable=yes $2"
    else
        log_fail "never_ignorable depends on PyYAML" \
            "SEC001 6th column $2: '$ignorable' - the fallback reader hands a string and the compiler wants a boolean"
    fi
}

# PyYAML is optional: the macOS system python and the CI runners have none,
# and the fallback reader hands `true` over as a string. The compiler compared
# the value to the boolean True, so on every machine without PyYAML SEC001
# compiled as ignorable and an ignore marker silenced a secret on the three
# front-ends: the parity suite was red in CI for six merges while green on
# a laptop with PyYAML. The shim below makes `import yaml` fail on purpose.
NOYAML="$WORK/noyaml"
mkdir -p "$NOYAML"
printf 'raise ImportError("no pyyaml in this test")\n' > "$NOYAML/yaml.py"
if ! PYTHONPATH="$NOYAML" python3 -c 'import yaml' 2>/dev/null; then
    log_pass "control: the shim removes PyYAML from the compiler"
    without_yaml=$(PYTHONPATH="$NOYAML" python3 "$ROOT_DIR/hooks/lib/rule_registry.py" "$ROOT_DIR/rules/core.yml")
    assert_registry_flags "$without_yaml" "under the fallback reader"
    # The comparison needs PyYAML in the plain python3. Without it both readers
    # are the fallback, and three passes would compare the fallback with itself.
    if yaml_parity_gate "$NOYAML" "rule registry reader parity (PyYAML against the fallback)"; then
        with_yaml=$(python3 "$ROOT_DIR/hooks/lib/rule_registry.py" "$ROOT_DIR/rules/core.yml")
        assert_registry_flags "$with_yaml" "with and without PyYAML"
    fi
else
    log_fail "control: the PyYAML shim did not take" "import yaml succeeded with the shim on PYTHONPATH"
fi

# =============================================================================
# The engine holds no list of rules a test path relaxes
# =============================================================================
# `_RULES_TEST_RELAXED='LOC001 NEST001 ...'` was the one list of rule ids the
# engine kept after #37, and a pack rule could not join it without an edit to
# the engine. The manifest that owns the rule says `relaxed_in_tests: true`,
# the registry compiles it, and the engine asks.
echo ""
echo "=== relaxed_in_tests is the manifest's call ==="
if grep -q '_RULES_TEST_RELAXED=' "$ROOT_DIR/hooks/lib/rules-engine.sh"; then
    log_fail "the engine holds no list of rules relaxed in tests" \
        "_RULES_TEST_RELAXED is still declared in rules-engine.sh"
else
    log_pass "the engine holds no list of rules relaxed in tests"
fi
relaxed_ids=$(python3 "$ROOT_DIR/hooks/lib/rule_registry.py" "$ROOT_DIR/rules/core.yml" "$ROOT_DIR"/packs/*/pack.yml 2>/dev/null | awk -F'\t' '$7 == "yes" {print $1}' | sort | tr '\n' ' ')
if [[ "$relaxed_ids" == "CTRL001 GOD001 LOC001 NEST001 PARAM001 SEC001 SEC002 " ]]; then
    log_pass "the seven rules the engine used to list are the seven the manifests declare"
else
    log_fail "the seven rules the engine used to list are the seven the manifests declare" "got '$relaxed_ids'"
fi
# And the engine consumes it: a block rule declared relaxed resolves to warn
# under tests/, one not declared stays block.
RELAX_DIR="$(mktemp -d)"
mkdir -p "$RELAX_DIR/tests"
relax_out=$(cd "$RELAX_DIR" && CLAUDE_PLUGIN_DATA="$RELAX_DIR/data" bash -c "
    source '$ROOT_DIR/hooks/lib/config.sh'
    source '$ROOT_DIR/hooks/lib/rules-engine.sh'
    rules_init '$RELAX_DIR' /nonexistent-global >/dev/null 2>&1
    printf '%s %s' \"\$(rules_severity_for_file '$RELAX_DIR/tests/FooTest.php' SEC001)\" \"\$(rules_severity_for_file '$RELAX_DIR/tests/FooTest.php' PHP001)\"" 2>/dev/null)
rm -rf "$RELAX_DIR"
if [[ "$relax_out" == "warn block" ]]; then
    log_pass "under tests/, a rule declared relaxed_in_tests resolves warn and one not declared stays block"
else
    log_fail "under tests/, a rule declared relaxed_in_tests resolves warn and one not declared stays block" "got '$relax_out'"
fi

# =============================================================================
# A rule may carry the technique that fixes it (CR-436, #264)
# =============================================================================
# Columns 9 and 10: the technique and the knowledge file it comes from. The
# compiler refuses a declaration it cannot vouch for, and keeps the rule.
echo ""
echo "=== technique and technique_source ==="

REGISTRY_PY="$ROOT_DIR/hooks/lib/rule_registry.py"
PARAM001_TECHNIQUE="Introduce Parameter Object: group the arguments that travel together into one Value Object named by the domain, and drop any argument the method can compute itself."
PARAM001_SOURCE="knowledge/refactoring-techniques.md"

shipped=$(python3 "$REGISTRY_PY" "$ROOT_DIR/rules/core.yml" "$ROOT_DIR"/packs/*/pack.yml 2>"$WORK/shipped.err")
shipped_status=$?
if [[ $shipped_status -eq 0 ]]; then
    log_pass "the shipped manifests compile with exit 0"
else
    log_fail "the shipped manifests compile with exit 0" "exit $shipped_status: $(head -3 "$WORK/shipped.err")"
fi
narrow=$(awk -F'\t' '$1 != "__group__" && NF != 10 {print $1}' <<< "$shipped" | tr '\n' ' ')
if [[ -z "$narrow" ]]; then
    log_pass "every rule row has 10 tab-separated fields"
else
    log_fail "every rule row has 10 tab-separated fields" "rows with another width: $narrow"
fi
technique_rows=$(awk -F'\t' '$1 != "__group__" && $9 != ""' <<< "$shipped")
technique_count=$(grep -c . <<< "$technique_rows")
if [[ "$technique_count" -eq 5 ]]; then
    log_pass "exactly five shipped rules declare a technique"
else
    log_fail "exactly five shipped rules declare a technique" "got $technique_count"
fi
not_warn=$(awk -F'\t' '$3 != "warn" {print $1}' <<< "$technique_rows" | tr '\n' ' ')
if [[ -z "$not_warn" ]]; then
    log_pass "every shipped technique belongs to an advisory rule"
else
    log_fail "every shipped technique belongs to an advisory rule" "not warn: $not_warn"
fi
bad_source=""
over_ceiling=""
while IFS=$'\t' read -r t_id _ _ _ _ _ _ _ t_text t_source; do
    [[ -z "$t_id" ]] && continue
    [[ -f "$ROOT_DIR/$t_source" ]] || bad_source="$bad_source $t_id=$t_source"
    (( ${#t_text} + ${#t_source} <= 300 )) || over_ceiling="$over_ceiling $t_id"
done <<< "$technique_rows"
if [[ -z "$bad_source" ]]; then
    log_pass "every shipped technique_source names a file under the plugin root"
else
    log_fail "every shipped technique_source names a file under the plugin root" "$bad_source"
fi
if [[ -z "$over_ceiling" ]]; then
    log_pass "every shipped technique plus its source stays within 300 characters"
else
    log_fail "every shipped technique plus its source stays within 300 characters" "$over_ceiling"
fi

# assert_registry_techniques <registry output> <reader wording> - PARAM001's
# technique and source compile verbatim from that output.
assert_registry_techniques() {
    local technique source
    technique=$(registry_column "$1" PARAM001 9)
    source=$(registry_column "$1" PARAM001 10)
    if [[ "$technique" == "$PARAM001_TECHNIQUE" && "$source" == "$PARAM001_SOURCE" ]]; then
        log_pass "PARAM001 compiles its technique and source $2 (columns 9, 10)"
    else
        log_fail "PARAM001 technique not compiled verbatim $2" "9='$technique' 10='$source'"
    fi
}

shim_out=$(PYTHONPATH="$NOYAML" python3 "$REGISTRY_PY" "$ROOT_DIR/rules/core.yml" 2>/dev/null)
assert_registry_techniques "$shim_out" "behind the PyYAML shim"
# The reader parity gate above opened or reported itself not run, once: its
# PyYAML output is reused rather than a second gate naming a second not-run.
if [[ -n "${with_yaml:-}" ]]; then
    assert_registry_techniques "$with_yaml" "with PyYAML"
    if [[ "$(cut -f1,9,10 <<< "$with_yaml")" == "$(cut -f1,9,10 <<< "$shim_out")" ]]; then
        log_pass "columns 9 and 10 match between PyYAML and the fallback"
    else
        log_fail "columns 9 and 10 differ between the readers" \
            "$(diff <(cut -f1,9,10 <<< "$with_yaml") <(cut -f1,9,10 <<< "$shim_out") | head -4)"
    fi
fi

# technique_fixture <name> <rule lines> - a pack manifest owning FIX001 with
# the given extra keys, written under $WORK/fixtures/<name>/pack.yml.
technique_fixture() {
    mkdir -p "$WORK/fixtures/$1"
    {
        printf 'name: %s\nrules:\n  owned:\n    - id: FIX001\n' "$1"
        printf '      group: Fixture\n      text: "a fixture rule"\n'
        printf '      default_severity: warn\n'
        printf '%s\n' "$2"
    } > "$WORK/fixtures/$1/pack.yml"
}

# assert_refused_under <name> <needle> <PYTHONPATH> - exit 1, stderr names
# FIX001 then the needle, the row is still emitted with columns 9 and 10 empty.
assert_refused_under() {
    local out err status row
    out=$(PYTHONPATH="$3" python3 "$REGISTRY_PY" "$WORK/fixtures/$1/pack.yml" 2>"$WORK/fixture.err")
    status=$?
    err=$(cat "$WORK/fixture.err")
    row=$(awk -F'\t' '$1 == "FIX001" { print NF "|" $9 "|" $10 }' <<< "$out")
    if [[ "$status:$row" == "1:10||" && "$err" == *FIX001*"$2"* ]]; then
        log_pass "$1 is refused, the rule kept (PYTHONPATH='${3##*/}')"
    else
        log_fail "$1 is refused, the rule kept (PYTHONPATH='${3##*/}')" "exit $status, row '$row', stderr: $err"
    fi
}

# assert_technique_refused <name> <needle> - the same refusal under both
# readers: the plain python3, and the fallback behind the PyYAML shim.
assert_technique_refused() {
    assert_refused_under "$1" "$2" ""
    assert_refused_under "$1" "$2" "$NOYAML"
}

technique_fixture missing-source $'      technique: "Do the thing."\n      technique_source: knowledge/does-not-exist.md'
assert_technique_refused missing-source "knowledge/does-not-exist.md"
technique_fixture escaping-source $'      technique: "Do the thing."\n      technique_source: ../../etc/hosts'
assert_technique_refused escaping-source "../../etc/hosts"
technique_fixture absolute-source $'      technique: "Do the thing."\n      technique_source: /etc/hosts'
assert_technique_refused absolute-source "/etc/hosts"
technique_fixture technique-alone $'      technique: "Do the thing."'
assert_technique_refused technique-alone "technique_source"
technique_fixture source-alone $'      technique_source: knowledge/tdd.md'
assert_technique_refused source-alone "technique"
technique_fixture tabbed-technique $'      technique: "Do\tthe thing."\n      technique_source: knowledge/tdd.md'
assert_technique_refused tabbed-technique "single line"

# The ceiling: knowledge/tdd.md is 16 characters, so 285 + 16 = 301 is
# refused and 284 + 16 = 300 compiles.
long_301=$(printf 'a%.0s' $(seq 1 285))
long_300=$(printf 'a%.0s' $(seq 1 284))
technique_fixture over-ceiling "      technique: \"${long_301}\""$'\n      technique_source: knowledge/tdd.md'
assert_technique_refused over-ceiling "300"
technique_fixture at-ceiling "      technique: \"${long_300}\""$'\n      technique_source: knowledge/tdd.md'
at_out=$(python3 "$REGISTRY_PY" "$WORK/fixtures/at-ceiling/pack.yml" 2>/dev/null)
at_status=$?
if [[ $at_status -eq 0 && "$(registry_column "$at_out" FIX001 9)" == "$long_300" \
    && "$(registry_column "$at_out" FIX001 10)" == "knowledge/tdd.md" ]]; then
    log_pass "a technique plus source of exactly 300 characters compiles"
else
    log_fail "a technique plus source of exactly 300 characters compiles" "exit $at_status"
fi

test_summary
