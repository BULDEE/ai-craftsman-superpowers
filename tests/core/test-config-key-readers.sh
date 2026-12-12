#!/usr/bin/env bash
# =============================================================================
# Every top-level key of .craft-config.yml has a reader, and the setup skill
# writes or keeps no key the schema does not declare (CR-446, #276).
#
# `config_validate` checks the type and enum of scalar properties only, and the
# schema allows additional properties, so a key nothing reads passed every
# check. `preferred_tools` and `profile` were written by setup and read by
# nothing until CR-444 and CR-447, and `sentry_project` sat in the migration
# keep list long after the plugin setting of that name left for having no
# reader.
#
# A reader is a `config_*` function of hooks/lib/config.sh whose body names the
# key, or one of the named consumers below for the keys no such function can
# resolve. Each entry is checked against its file, so the table cannot rot into
# a whitelist. Every check is seen red on a fixture built here.
#
# The other direction (CR-454, #289): every top-level key a file under hooks/
# reads is declared. `review: backend:` was read by haiku-verify.sh and
# `zones:` by yaml-parser.py, and the schema declared neither. The harvest
# reads two forms on non-comment lines: a resolver call whose first argument
# is a literal key, in any hooks/**/*.sh, and a line-anchored key literal
# ("key:" or /^key:/) in the two line parsers, config.sh and yaml-parser.py.
# It does not reach a key built at run time ("$key"), an anchored literal in
# any other file, a reader outside hooks/, or nested keys. A harvest that finds
# nothing is no verdict and fails.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== Config keys have readers ==="

SCHEMA="$ROOT_DIR/schemas/craft-config.schema.json"
CONFIG_SH="$ROOT_DIR/hooks/lib/config.sh"
SETUP_SKILL="$ROOT_DIR/skills/setup/SKILL.md"
SETUP_WALKTHROUGH="$ROOT_DIR/skills/setup/references/interactive-walkthrough.md"

# <key>|<file under the repository>|<needle>
CONSUMERS='v|hooks/lib/config.sh|config_validate()
packs|hooks/lib/config.sh|config_external_packs()
rules|hooks/lib/yaml-parser.py|"rules:"
review|hooks/lib/haiku-verify.sh|_config_resolve_nested "review"
zones|hooks/lib/yaml-parser.py|"zones:"'

CHECKER=$(cat <<'PY'
import json
import re
import sys
from pathlib import Path

FUNCTION_START = re.compile(r'^_?config_[a-z_]+\(\) [{(]')
FUNCTION_END = re.compile(r'^[})]$')
TOP_LEVEL_KEY = re.compile(r'^([a-z_][a-z0-9_]*):')
KEEP_ANCHOR = 'Keep what the resolver reads ('
RESOLVER_CALL = re.compile(
    r'(?<![\w])(?:_config_resolve_nested|_config_resolve|_config_parse_nested_yml_value'
    r'|_config_parse_nested_inline_list|_config_parse_yml_value)\s+["\x27]?([a-z_][a-z0-9_]*)\b')
ANCHORED_KEY = re.compile(r'(?:"|/\^)([a-z_][a-z0-9_]*):(?:"|/)')
LINE_PARSERS = ('hooks/lib/config.sh', 'hooks/lib/yaml-parser.py')


def read(path):
    return Path(path).read_text(encoding='utf-8')


def schema_keys(schema):
    return sorted(json.loads(read(schema)).get('properties', {}))


def reader_bodies(config_text):
    bodies, current = [], None
    for line in config_text.splitlines():
        if current is None:
            current = [] if FUNCTION_START.match(line) else None
        elif FUNCTION_END.match(line):
            bodies.append('\n'.join(current))
            current = None
        elif not line.lstrip().startswith('#'):
            current.append(line)
    return bodies


def resolved_by_function(key, bodies):
    forms = ('"%s"' % key, '"%s:' % key, '^%s:' % key)
    return any(form in body for body in bodies for form in forms)


def consumer_table(text):
    entries = [line.split('|', 2) for line in text.splitlines() if line.strip()]
    return {key: (path, needle) for key, path, needle in entries}


def consumer_holds(root, path, needle):
    target = Path(root) / path
    return target.is_file() and needle in read(target)


def check_schema(schema, config_sh, table_text, root):
    bodies = reader_bodies(read(config_sh))
    table = consumer_table(table_text)
    for key, (path, needle) in sorted(table.items()):
        if not consumer_holds(root, path, needle):
            print('%s\tnamed consumer %s does not hold %s' % (key, path, needle))
    for key in schema_keys(schema):
        if not resolved_by_function(key, bodies) and key not in table:
            print('%s\tno reader resolves it' % key)


def yaml_keys(text):
    keys, inside = [], False
    for line in text.splitlines():
        fence = line.strip()
        if not inside:
            inside = fence == '```yaml'
        elif fence.startswith('```'):
            inside = False
        elif TOP_LEVEL_KEY.match(line):
            keys.append(TOP_LEVEL_KEY.match(line).group(1))
    return keys


def keep_keys(text):
    start = text.find(KEEP_ANCHOR)
    if start < 0:
        return None
    start += len(KEEP_ANCHOR)
    end = text.find(')', start)
    listed = text[start:] if end < 0 else text[start:end]
    return [re.split(r'[:\s]', span, maxsplit=1)[0] for span in re.findall(r'`([^`]+)`', listed)]


def check_setup(schema, skill, *others):
    declared = set(schema_keys(schema))
    keep = keep_keys(read(skill))
    if keep is None:
        print('!keep-list\tkeep list missing: %r not found in %s' % (KEEP_ANCHOR, skill))
    found = {(key, skill) for key in yaml_keys(read(skill)) + (keep or [])}
    for other in others:
        found.update((key, other) for key in yaml_keys(read(other)))
    for key, origin in sorted(found):
        if key not in declared:
            print('%s\t%s' % (key, origin))


def print_yaml_keys(*paths):
    for path in paths:
        print('\n'.join(yaml_keys(read(path))))


def print_keep_keys(skill):
    keep = keep_keys(read(skill))
    print('!keep-list' if keep is None else '\n'.join(keep))


def code_lines(path):
    return [line for line in read(path).splitlines() if not line.lstrip().startswith('#')]


def harvest_file(path, pattern, root):
    relative = str(path.relative_to(root))
    return {(match.group(1), relative)
            for line in code_lines(path) for match in pattern.finditer(line)}


def harvest(root):
    found = set()
    for path in sorted(Path(root, 'hooks').rglob('*.sh')):
        found |= harvest_file(path, RESOLVER_CALL, root)
    for name in LINE_PARSERS:
        path = Path(root, name)
        if path.is_file():
            found |= harvest_file(path, ANCHORED_KEY, root)
    return found


def check_reads(schema, root):
    declared = set(schema_keys(schema))
    found = harvest(root)
    if not found:
        print('!no-readers\tno key read under %s/hooks' % root)
    for key, origin in sorted(found):
        if key not in declared:
            print('%s\t%s' % (key, origin))


def print_read_keys(root):
    print('\n'.join(sorted({key for key, _origin in harvest(root)})))


MODES = {'schema': check_schema, 'setup': check_setup,
         'yaml-keys': print_yaml_keys, 'keep-keys': print_keep_keys,
         'reads': check_reads, 'read-keys': print_read_keys}
MODES[sys.argv[1]](*sys.argv[2:])
PY
)

# run_checker <mode> <arg>...: the checker's report, plus a `!error` row when
# it exits non-zero. A crash prints nothing on stdout, and an empty report is
# the clean verdict, so the status is what tells the two apart.
run_checker() {
    local out err status
    err=$(mktemp)
    out=$(python3 -I -c "$CHECKER" "$@" 2>"$err")
    status=$?
    if [[ -n "$out" ]]; then
        printf '%s\n' "$out"
    fi
    if [[ $status -ne 0 ]]; then
        printf '!error\tchecker exited %s: %s\n' "$status" "$(tail -n 1 "$err")"
    fi
    rm -f "$err"
}

# schema_report <schema> <config.sh> <consumer table> <root>
schema_report() {
    run_checker schema "$1" "$2" "$3" "$4"
}

# reads_report <schema> <root>: the keys read under <root>/hooks/ that the
# schema does not declare, one `<key>\t<file>` row each.
reads_report() {
    run_checker reads "$1" "$2"
}

# setup_report <schema> <skill> [<other setup text>...]
setup_report() {
    run_checker setup "$@"
}

# report_keys: the first column of a report, sorted, unique, space-joined.
report_keys() {
    cut -f1 | sort -u | paste -sd' ' -
}

# expect_empty <label> <report>
expect_empty() {
    if [[ -z "$2" ]]; then
        log_pass "$1"
    else
        log_fail "$1" "$2"
    fi
}

# expect_keys <label> <expected keys> <report>
expect_keys() {
    local got
    got=$(printf '%s\n' "$3" | grep -v '^$' | report_keys)
    if [[ "$got" == "$2" ]]; then
        log_pass "$1"
    else
        log_fail "$1" "expected [$2], got [$got]: $3"
    fi
}

# expect_listed <label> <found keys> <required key>...
expect_listed() {
    local label="$1" found="$2" missing="" key
    shift 2
    for key in "$@"; do
        printf '%s\n' "$found" | grep -qx "$key" || missing="$missing $key"
    done
    expect_empty "$label" "${missing:+missing:$missing}"
}

# -----------------------------------------------------------------------------
# The real tree
# -----------------------------------------------------------------------------
expect_empty "every schema property has a reader" \
    "$(schema_report "$SCHEMA" "$CONFIG_SH" "$CONSUMERS" "$ROOT_DIR")"

expect_empty "the setup skill writes and keeps only declared keys" \
    "$(setup_report "$SCHEMA" "$SETUP_SKILL" "$SETUP_WALKTHROUGH")"

expect_listed "the YAML extractor finds the keys setup writes" \
    "$(run_checker yaml-keys "$SETUP_SKILL" "$SETUP_WALKTHROUGH")" \
    v stack strictness guided preferred_tools profile

expect_listed "the keep-list extractor finds the keys migration keeps" \
    "$(run_checker keep-keys "$SETUP_SKILL")" \
    strictness rules context_budget review

expect_listed "the harvest finds the keys the hooks read" \
    "$(run_checker read-keys "$ROOT_DIR")" \
    review zones strictness stack guided context_budget hooks sentry_org \
    profile preferred_tools trust_project_tools rules

expect_empty "every key a hook reads is declared" \
    "$(reads_report "$SCHEMA" "$ROOT_DIR")"

# -----------------------------------------------------------------------------
# Fixtures: each check seen red
# -----------------------------------------------------------------------------
WORK=$(mktemp -d)

jq '.properties.orphan_witness = {"type": "string"}' "$SCHEMA" > "$WORK/orphan.schema.json"
expect_keys "a schema property nothing reads is reported" "orphan_witness" \
    "$(schema_report "$WORK/orphan.schema.json" "$CONFIG_SH" "$CONSUMERS" "$ROOT_DIR")"

awk '/^config_guided\(\) \{/ { skip = 1 } !skip { print } skip && /^\}$/ { skip = 0 }' \
    "$CONFIG_SH" > "$WORK/config.sh"
expect_keys "a property whose reader function is gone is reported" "guided" \
    "$(schema_report "$SCHEMA" "$WORK/config.sh" "$CONSUMERS" "$ROOT_DIR")"

ROTTEN=$(printf '%s\n' "$CONSUMERS" | sed 's/|"rules:"$/|"rules_witness_absent:"/')
expect_keys "a named consumer that lost its needle is reported" "rules" \
    "$(schema_report "$SCHEMA" "$CONFIG_SH" "$ROTTEN" "$ROOT_DIR")"

printf '{"properties": ' > "$WORK/malformed.schema.json"
expect_keys "a checker that crashes on a malformed schema fails" "!error" \
    "$(schema_report "$WORK/malformed.schema.json" "$CONFIG_SH" "$CONSUMERS" "$ROOT_DIR")"

expect_keys "a checker that crashes on a short consumer row fails" "!error" \
    "$(schema_report "$SCHEMA" "$CONFIG_SH" "rules|hooks/lib/yaml-parser.py" "$ROOT_DIR")"

expect_keys "a checker that cannot read a setup text fails" "!error" \
    "$(setup_report "$SCHEMA" "$WORK/absent-skill.md")"

KEEP_LINE='Keep what the resolver reads (`strictness`) when migrating.'

printf '%s\n\n```yaml\nsentry_project: x\n```\n' "$KEEP_LINE" > "$WORK/undeclared-yaml.md"
report=$(setup_report "$SCHEMA" "$WORK/undeclared-yaml.md")
if printf '%s\n' "$report" | grep -q "^sentry_project	.*undeclared-yaml\.md$"; then
    log_pass "an undeclared top-level YAML key is reported with its file"
else
    log_fail "an undeclared top-level YAML key is reported with its file" "$report"
fi

printf '%s\n\n```yaml\nprofile:\n  sentry_project: x\n```\n' "$KEEP_LINE" > "$WORK/nested-yaml.md"
expect_empty "a nested YAML key is not a top-level key" \
    "$(setup_report "$SCHEMA" "$WORK/nested-yaml.md")"

printf 'Keep what the resolver reads (`strictness`, `undeclared_witness`) now.\n' > "$WORK/undeclared-keep.md"
expect_keys "an undeclared key in the keep list is reported" "undeclared_witness" \
    "$(setup_report "$SCHEMA" "$WORK/undeclared-keep.md")"

sed 's/Keep what the resolver reads (/Keep these keys (/' "$SETUP_SKILL" > "$WORK/no-anchor.md"
report=$(setup_report "$SCHEMA" "$WORK/no-anchor.md")
if printf '%s\n' "$report" | grep -q "keep list missing"; then
    log_pass "a setup skill without its keep list fails"
else
    log_fail "a setup skill without its keep list fails" "report: $report"
fi

jq 'del(.properties.review)' "$SCHEMA" > "$WORK/no-review.schema.json"
expect_keys "a resolver call of an undeclared key is reported" "review" \
    "$(reads_report "$WORK/no-review.schema.json" "$ROOT_DIR")"

jq 'del(.properties.zones)' "$SCHEMA" > "$WORK/no-zones.schema.json"
expect_keys "a line-anchored key of a parser, undeclared, is reported" "zones" \
    "$(reads_report "$WORK/no-zones.schema.json" "$ROOT_DIR")"

mkdir -p "$WORK/root-witness/hooks/lib"
printf 'value=$(_config_resolve "undeclared_witness" "x")\n' > "$WORK/root-witness/hooks/lib/witness.sh"
report=$(reads_report "$SCHEMA" "$WORK/root-witness")
expect_keys "an undeclared key a hook reads is reported" "undeclared_witness" "$report"
if printf '%s\n' "$report" | grep -qx "undeclared_witness	hooks/lib/witness.sh"; then
    log_pass "an undeclared key a hook reads is reported with its file"
else
    log_fail "an undeclared key a hook reads is reported with its file" "$report"
fi

mkdir -p "$WORK/root-comment/hooks/lib"
printf '    # _config_resolve "comment_witness" "x"\nvalue=$(_config_resolve "strictness" "x")\n' \
    > "$WORK/root-comment/hooks/lib/witness.sh"
expect_empty "a resolver call on a comment line is not a read" \
    "$(reads_report "$SCHEMA" "$WORK/root-comment")"

mkdir -p "$WORK/root-dynamic/hooks/lib"
printf '_config_resolve() {\n    :\n}\nvalue=$(_config_resolve "$key" "x")\n' \
    > "$WORK/root-dynamic/hooks/lib/witness.sh"
expect_keys "a harvest that finds no key is no verdict" "!no-readers" \
    "$(reads_report "$SCHEMA" "$WORK/root-dynamic")"

expect_keys "a checker that crashes on a malformed schema fails the reverse check" "!error" \
    "$(reads_report "$WORK/malformed.schema.json" "$ROOT_DIR")"

rm -rf "$WORK"

test_summary
