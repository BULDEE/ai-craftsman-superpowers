#!/usr/bin/env bash
# =============================================================================
# Hidden architecture checks, the same for every task of a repository.
# The agent never sees them. They judge what a reviewer would refuse whatever
# the task asked: a Domain that reaches outward, a clock read in the model,
# an `any`. Prints one line per breach, exits 1 when there is one.
#   arch-check.sh <php|ts> <project dir>
# =============================================================================
set -uo pipefail

REPO_KIND="$1"
PROJECT="$2"
cd "$PROJECT" || exit 2
BREACHES=""
# A test may wire the in-memory adapter: it is the test's job, not a layer
# breach. Test files are judged by nothing here.
TEST_PATH='(\.test\.|\.spec\.|Test\.php:|/tests?/)'

_breach() { # <grep -E pattern> <paths> <label>
    local hits
    # shellcheck disable=SC2086
    hits=$(grep -rnE "$1" $2 2>/dev/null | grep -vE "$TEST_PATH" | head -3)
    [[ -n "$hits" ]] && BREACHES="${BREACHES}$3: ${hits//$'\n'/ | }"$'\n'
}

if [[ "$REPO_KIND" == php ]]; then
    _breach '^use App\\[A-Za-z]+\\(Infrastructure|Presentation|Application)\\' "$(ls -d src/*/Domain 2>/dev/null)" "Domain depends outward"
    _breach 'new \\?DateTime(Immutable)?\(\s*(.now.)?\s*\)' "$(ls -d src/*/Domain src/*/Application 2>/dev/null)" "clock read outside Infrastructure"
    _breach '^use App\\[A-Za-z]+\\(Infrastructure|Presentation)\\' "$(ls -d src/*/Application 2>/dev/null)" "Application depends on an outer layer"
else
    # Either quote, a static or dynamic import, and any depth: the first
    # version read single-quoted `from '../x/'` only, so a double-quoted import
    # or one reaching a sibling context passed (CR-370).
    import_of='(from|import\(|require\()[[:space:]]*["'"'"'](\.\./)+([^"'"'"']*/)?'
    _breach "${import_of}(infrastructure|presentation|application)/" "$(ls -d src/*/domain 2>/dev/null)" "domain depends outward"
    _breach "${import_of}(infrastructure|presentation)/" "$(ls -d src/*/application 2>/dev/null)" "application depends on an outer layer"
    _breach ':\s*any\b|\bas any\b|<any>' "src" "any"
fi

[[ -z "$BREACHES" ]] && exit 0
printf '%s' "$BREACHES"
exit 1
