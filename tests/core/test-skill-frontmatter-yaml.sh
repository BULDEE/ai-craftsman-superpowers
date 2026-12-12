#!/usr/bin/env bash
# =============================================================================
# Every SKILL.md frontmatter is YAML a parser accepts.
#
# CR-437 wrote three descriptions with ": " inside an unquoted value
# (`description: Settle a design decision before code: the domain type...`).
# A YAML parser reads the second ": " as a nested mapping and refuses the
# whole frontmatter, and the Hermes export copied the same line. Every test
# read the frontmatter with awk or grep, which accept it, so nothing caught it.
#
# Two checks, over skills/*/SKILL.md and adapters/hermes/skills/*/SKILL.md:
# - a plain (unquoted) top-level value holds no ": ", no " #" and does not end
#   on ":". It needs nothing installed, so it runs on every machine.
# - PyYAML parses each frontmatter into a mapping with a string name and
#   description. Without PyYAML it is reported as not run, or fails under
#   CRAFTSMAN_REQUIRE_PYYAML=1, like the other checks that need it.
# Fixtures prove each check can fail, and the Hermes exporter is run on a
# description holding ": " and a double quote.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

# Prints "<line>: <key>" for each top-level plain value YAML would misread.
PLAIN_VALUE_AWK='
        NR == 1 { if ($0 != "---") exit; inside = 1; next }
        inside && $0 == "---" { exit }
        /^[A-Za-z_][A-Za-z0-9_-]*:[[:space:]]/ {
            key = $0; sub(/:.*/, "", key)
            value = $0; sub(/^[^:]*:[[:space:]]*/, "", value)
            if (value ~ /^["\047|>[{]/) next
            if (value ~ /: / || value ~ / #/ || value ~ /:[[:space:]]*$/) print NR ": " key
        }
'
plain_value_breaks() {
    awk "$PLAIN_VALUE_AWK" "$1"
}

# Prints "<file>: <reason>" for each file PyYAML refuses. Needs PyYAML.
YAML_PARSE_PY='
import re, sys
import yaml

for path in sys.argv[1:]:
    text = open(path, encoding="utf-8").read()
    match = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not match:
        print(f"{path}: no frontmatter")
        continue
    try:
        data = yaml.safe_load(match.group(1))
    except yaml.YAMLError as error:
        print(f"{path}: {str(error).splitlines()[0]}")
        continue
    if not isinstance(data, dict):
        print(f"{path}: frontmatter is not a mapping")
        continue
    for key in ("name", "description"):
        if not isinstance(data.get(key), str):
            print(f"{path}: {key} is not a string")
'
yaml_parse_failures() {
    python3 -c "$YAML_PARSE_PY" "$@"
}

# Prints the value PyYAML reads for <key> in the frontmatter of <file>.
yaml_value_of() {
    python3 -c '
import re, sys, yaml
text = open(sys.argv[1], encoding="utf-8").read()
print(yaml.safe_load(re.match(r"^---\n(.*?)\n---\n", text, re.S).group(1))[sys.argv[2]])
' "$1" "$2"
}

skill_files() {
    local file
    for file in "$ROOT_DIR"/skills/*/SKILL.md "$ROOT_DIR"/adapters/hermes/skills/*/SKILL.md; do
        [[ -f "$file" ]] && printf '%s\n' "$file"
    done
}

SKILLS=()
while IFS= read -r file; do SKILLS+=("$file"); done < <(skill_files)

echo ""
echo "=== Plain frontmatter values hold nothing YAML misreads ==="

BROKEN=""
for file in "${SKILLS[@]}"; do
    while IFS= read -r line; do
        [[ -n "$line" ]] && BROKEN+=" [${file#"$ROOT_DIR"/}:$line]"
    done < <(plain_value_breaks "$file")
done
if [[ ${#SKILLS[@]} -eq 0 ]]; then
    log_fail "no SKILL.md found" "the check verified nothing"
elif [[ -z "$BROKEN" ]]; then
    log_pass "no plain value holds ': ' or ' #' (${#SKILLS[@]} files)"
else
    log_fail "a plain value YAML misreads, quote it" "$BROKEN"
fi

FIXTURE_DIR="$CLAUDE_PLUGIN_DATA/frontmatter-yaml-fixtures"
mkdir -p "$FIXTURE_DIR"
printf -- '---\nname: colon\ndescription: Pick one: a pattern or none.\n---\n\n# Colon\n' \
    > "$FIXTURE_DIR/colon.md"
printf -- '---\nname: quoted\ndescription: "Pick one: a pattern or none."\n---\n\n# Quoted\n' \
    > "$FIXTURE_DIR/quoted.md"

if [[ "$(plain_value_breaks "$FIXTURE_DIR/colon.md")" == "3: description" ]]; then
    log_pass "an unquoted description holding ': ' is reported"
else
    log_fail "an unquoted description holding ': ' is reported" \
        "got: $(plain_value_breaks "$FIXTURE_DIR/colon.md")"
fi
if [[ -z "$(plain_value_breaks "$FIXTURE_DIR/quoted.md")" ]]; then
    log_pass "the same description in double quotes is accepted"
else
    log_fail "a quoted description is accepted" "got: $(plain_value_breaks "$FIXTURE_DIR/quoted.md")"
fi

echo ""
echo "=== The Hermes export writes a description YAML reads back ==="

EXPORT_ROOT="$CLAUDE_PLUGIN_DATA/frontmatter-yaml-export"
EXPORT_TEXT='Pick one: the plain "code" or a pattern. Use when asked.'
mkdir -p "$EXPORT_ROOT/skills/pick" "$EXPORT_ROOT/out"
printf -- '---\nname: pick\ndescription: "%s"\n---\n\n# Pick\n' \
    "${EXPORT_TEXT//\"/\\\"}" > "$EXPORT_ROOT/skills/pick/SKILL.md"
python3 "$ROOT_DIR/scripts/export_hermes_skill.py" pick "$EXPORT_ROOT" "$EXPORT_ROOT/out" >/dev/null
EXPORTED="$EXPORT_ROOT/out/craftsman-pick/SKILL.md"

if [[ -f "$EXPORTED" && -z "$(plain_value_breaks "$EXPORTED")" ]]; then
    log_pass "the exported description is not a plain value YAML misreads"
else
    log_fail "the exported description is safe YAML" "$(head -4 "$EXPORTED" 2>/dev/null)"
fi
if grep -qxF "$EXPORT_TEXT" "$EXPORTED" 2>/dev/null; then
    log_pass "the exported When to Use section shows the description unquoted"
else
    log_fail "the exported When to Use section shows the description unquoted" \
        "$(sed -n '/^## When to Use/,+2p' "$EXPORTED" 2>/dev/null)"
fi

echo ""
echo "=== Every SKILL.md frontmatter parses as YAML ==="

if ! python3 -c "import yaml" 2>/dev/null; then
    yaml_absent_report "SKILL.md frontmatter YAML parse" \
        "PyYAML is absent, so no frontmatter was parsed (the plain value check above still ran)"
    test_summary
    exit $?
fi

FAILURES=$(yaml_parse_failures "${SKILLS[@]}")
if [[ -z "$FAILURES" ]]; then
    log_pass "PyYAML parses every SKILL.md frontmatter (${#SKILLS[@]} files)"
else
    log_fail "PyYAML refuses a SKILL.md frontmatter" "$(printf '%s' "$FAILURES" | sed "s#$ROOT_DIR/##")"
fi

if [[ -n "$(yaml_parse_failures "$FIXTURE_DIR/colon.md")" ]]; then
    log_pass "control: PyYAML refuses the unquoted ': ' fixture"
else
    log_fail "control: PyYAML refuses the unquoted ': ' fixture" "the parse check cannot fail"
fi
if [[ -z "$(yaml_parse_failures "$FIXTURE_DIR/quoted.md")" ]]; then
    log_pass "control: PyYAML accepts the quoted fixture"
else
    log_fail "control: PyYAML accepts the quoted fixture" "$(yaml_parse_failures "$FIXTURE_DIR/quoted.md")"
fi

if [[ "$(yaml_value_of "$EXPORTED" description 2>/dev/null)" == "$EXPORT_TEXT" ]]; then
    log_pass "PyYAML reads the exported description as the source text"
else
    log_fail "PyYAML reads the exported description as the source text" \
        "got: $(yaml_value_of "$EXPORTED" description 2>&1 | head -1)"
fi

test_summary
