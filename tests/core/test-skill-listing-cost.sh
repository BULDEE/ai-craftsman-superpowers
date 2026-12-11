#!/usr/bin/env bash
# =============================================================================
# What the plugin adds to every session's skill listing, and its ceiling.
#
# Claude Code loads the `description` and `when_to_use` of every skill into
# every session, and loads nothing for a skill with
# `disable-model-invocation: true` (code.claude.com/docs/en/skills, the
# frontmatter table "When loaded into context", read 2026-12-11). The listing
# shares one budget with every other plugin and user skill, so ADR-0034 holds
# this plugin to 2,000 characters of it. Nothing bounded that cost before
# CR-437 unlocked design, refactor and spec.
#
# A pack command is copied into skills/<name>/ at session start, so it counts
# once: a skills/<name>/SKILL.md wins over packs/*/commands/<name>.md, the same
# precedence as _route_skill_file. Length is in bytes, which only ever
# over-counts. A value this reader cannot measure (a block scalar, a value
# continued on the next line, no description at all) fails the test: no
# measurement is not a clean measurement.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

CEILING=2000

# Prints the bytes one file adds to the listing, or "unmeasured: <fields>".
LISTING_COST_AWK='
        NR == 1 { if ($0 != "---") exit; inside = 1; next }
        inside && $0 == "---" { exit }
        pending != "" {
            if ($0 ~ /^[[:space:]]+[^[:space:]]/) broken = broken " " pending
            pending = ""
        }
        /^disable-model-invocation:[[:space:]]*true[[:space:]]*$/ { locked = 1 }
        /^(description|when_to_use):/ {
            field = $0; sub(/:.*/, "", field)
            if (field == "description") described = 1
            value = $0; sub(/^[^:]*:[[:space:]]*/, "", value); sub(/[[:space:]]+$/, "", value)
            if (value == "" || value ~ /^[|>][-+0-9]*$/) { broken = broken " " field; next }
            if (value ~ /^".*"$/ || value ~ /^\047.*\047$/) value = substr(value, 2, length(value) - 2)
            total += length(value)
            pending = field
        }
        END {
            if (locked) { print 0; exit }
            if (!described) broken = broken " description(absent)"
            if (broken != "") { print "unmeasured:" broken; exit }
            print total + 0
        }
'
listing_cost() {
    env LC_ALL=C awk "$LISTING_COST_AWK" "$1"
}

# Sums a set of files into LISTING_TOTAL, the unmeasured ones into LISTING_UNMEASURED.
measure_set() {
    local file cost
    LISTING_TOTAL=0
    LISTING_UNMEASURED=""
    for file in "$@"; do
        cost=$(listing_cost "$file")
        case "$cost" in
            unmeasured:*) LISTING_UNMEASURED+=" [${file#"$ROOT_DIR"/}:${cost#unmeasured:}]" ;;
            *) LISTING_TOTAL=$((LISTING_TOTAL + cost)) ;;
        esac
    done
}

shipped_listing_files() {
    local file name
    for file in "$ROOT_DIR"/skills/*/SKILL.md; do
        [[ -f "$file" ]] && printf '%s\n' "$file"
    done
    for file in "$ROOT_DIR"/packs/*/commands/*.md; do
        [[ -f "$file" ]] || continue
        name=$(basename "$file" .md)
        [[ -f "$ROOT_DIR/skills/$name/SKILL.md" ]] || printf '%s\n' "$file"
    done
}

echo ""
echo "=== The skill listing this plugin loads stays under ${CEILING} characters ==="

SHIPPED=()
while IFS= read -r file; do SHIPPED+=("$file"); done < <(shipped_listing_files)
measure_set "${SHIPPED[@]}"

if [[ ${#SHIPPED[@]} -eq 0 ]]; then
    log_fail "no skill file found" "the measurement verified nothing"
elif [[ -n "$LISTING_UNMEASURED" ]]; then
    log_fail "every shipped description is measurable" "unmeasured:$LISTING_UNMEASURED"
elif [[ $LISTING_TOTAL -le $CEILING ]]; then
    log_pass "the skill listing costs ${LISTING_TOTAL} of ${CEILING} characters (${#SHIPPED[@]} files)"
else
    log_fail "the skill listing costs ${LISTING_TOTAL} characters" "the ceiling is ${CEILING} (ADR-0034)"
fi

echo ""
echo "=== The measurement can fail ==="

FIXTURE_DIR="$CLAUDE_PLUGIN_DATA/listing-cost-fixtures"
mkdir -p "$FIXTURE_DIR"
LONG_2001=$(printf '%*s' 2001 '' | tr ' ' 'a')
LONG_5000=$(printf '%*s' 5000 '' | tr ' ' 'b')

printf -- '---\nname: wide\ndescription: %s\n---\n\n# Wide\n' "$LONG_2001" > "$FIXTURE_DIR/wide.md"
printf -- '---\nname: locked\ndescription: %s\ndisable-model-invocation: true\n---\n\n# Locked\n' \
    "$LONG_5000" > "$FIXTURE_DIR/locked.md"
printf -- '---\nname: both\ndescription: "Ten bytes."\nwhen_to_use: Seven b\n---\n\n# Both\n' \
    > "$FIXTURE_DIR/both.md"
printf -- '---\nname: folded\ndescription: >-\n  Folded over\n  two lines.\n---\n\n# Folded\n' \
    > "$FIXTURE_DIR/folded.md"

measure_set "$FIXTURE_DIR/wide.md"
if [[ -z "$LISTING_UNMEASURED" && $LISTING_TOTAL -gt $CEILING ]]; then
    log_pass "a 2,001-character invocable description is over the ceiling (${LISTING_TOTAL})"
else
    log_fail "a 2,001-character invocable description is over the ceiling" \
        "measured ${LISTING_TOTAL}, unmeasured:${LISTING_UNMEASURED:- none}"
fi

measure_set "$FIXTURE_DIR/locked.md"
if [[ -z "$LISTING_UNMEASURED" && $LISTING_TOTAL -eq 0 ]]; then
    log_pass "a locked skill with a 5,000-character description adds 0"
else
    log_fail "a locked skill adds 0" "measured ${LISTING_TOTAL}, unmeasured:${LISTING_UNMEASURED:- none}"
fi

measure_set "$FIXTURE_DIR/both.md"
if [[ -z "$LISTING_UNMEASURED" && $LISTING_TOTAL -eq 17 ]]; then
    log_pass "description and when_to_use both count, quotes stripped (17)"
else
    log_fail "description and when_to_use both count" \
        "measured ${LISTING_TOTAL}, expected 17, unmeasured:${LISTING_UNMEASURED:- none}"
fi

measure_set "$FIXTURE_DIR/folded.md"
if [[ "$LISTING_UNMEASURED" == *"folded.md: description"* ]]; then
    log_pass "a block-scalar description is reported unmeasured"
else
    log_fail "a block-scalar description is reported unmeasured" \
        "measured ${LISTING_TOTAL}, unmeasured:${LISTING_UNMEASURED:- none}"
fi

test_summary
