#!/usr/bin/env bash
# =============================================================================
# Tests for hooks/lib/legacy_zone.py (CR-440, first slice)
# The next step and the progress of a legacy zone, read-only, on a throwaway
# git repository whose commit dates are fixed relative to the start of the run
# (the hotspot ranking reads 12 months of history, so a calendar date would
# age out of it).
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
TOOL="$ROOT_DIR/hooks/lib/legacy_zone.py"
RATCHET="$ROOT_DIR/hooks/lib/ratchet.py"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo ""
echo "=== Legacy Zone Tests ==="

if [[ ! -f "$TOOL" ]]; then
    log_fail "legacy_zone.py missing"
    test_summary
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman_legacy_zone_XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
BASE_EPOCH=$(( $(date +%s) - 40 * 86400 ))
COMMIT_COUNT=0

has_line() { # <label> <output> <exact line>
    if grep -qxF -- "$3" <<<"$2"; then
        log_pass "$1"
    else
        log_fail "$1" "no line '$3' in: $(tr '\n' '|' <<<"$2" | cut -c1-400)"
    fi
}

lacks_text() { # <label> <output> <text>
    if grep -qF -- "$3" <<<"$2"; then
        log_fail "$1" "unexpected '$3' in: $(tr '\n' '|' <<<"$2" | cut -c1-400)"
    else
        log_pass "$1"
    fi
}

outputs_match() { # <label> <expected> <actual>
    if [[ "$2" == "$3" ]]; then
        log_pass "$1"
    else
        log_fail "$1" "expected '$2', got '$3'"
    fi
}

commit_all() { # <repository> <message>
    COMMIT_COUNT=$((COMMIT_COUNT + 1))
    local stamp="$((BASE_EPOCH + COMMIT_COUNT * 3600)) +0000"
    git -C "$1" add -A
    GIT_AUTHOR_DATE="$stamp" GIT_COMMITTER_DATE="$stamp" \
        git -C "$1" -c commit.gpgsign=false commit -qm "$2"
}

short_head() { # <repository>
    git -C "$1" rev-parse --short HEAD
}

# Merges a JSON object into one row of the repository's baseline.
set_mark() { # <repository> <row key> <json object>
    python3 - "$1/.craftsman-baseline.json" "$2" "$3" <<'PY'
import json, sys
baseline, key, update = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
with open(baseline) as handle:
    rows = json.load(handle)
for row in rows:
    if row["path"] == key:
        row.update(update)
with open(baseline, "w") as handle:
    json.dump(rows, handle, indent=0)
PY
}

python_source() { # <file> <statement count>
    {
        echo "def handle(value):"
        echo "    total = 0"
        local line
        for line in $(seq 1 "$2"); do
            echo "    total += $line"
        done
        echo "    return total"
    } > "$1"
}

php_source() { # <file>
    {
        echo "<?php"
        echo "final class Old {"
        echo "  public function run(\$value) {"
        printf "    \$value += 1;\n%.0s" $(seq 1 40)
        echo "    return \$value;"
        echo "  }"
        echo "}"
    } > "$1"
}

run_tool() { # <repository> <arguments...>: stdout, then "exit=<code>"
    local repository="$1"
    shift
    ( cd "$repository" && python3 "$TOOL" "$@" 2>/dev/null; echo "exit=$?" )
}

# --- The fixture: zone declared clean in c1, legacy in C, a mark improved after C ---
REPO="$WORK/repo"
mkdir -p "$REPO/src/Legacy/Core" "$REPO/src/Clean" "$REPO/src/Other"
git -C "$REPO" init -q
git -C "$REPO" config user.email t@t.t
git -C "$REPO" config user.name t
printf 'zone: clean\n' > "$REPO/src/Legacy/.craft-rules.yml"
printf 'zone: clean\n' > "$REPO/src/Legacy/Core/.craft-rules.yml"
printf 'zone: clean\n' > "$REPO/src/Clean/.craft-rules.yml"
python_source "$REPO/src/Legacy/hot.py" 60
python_source "$REPO/src/Legacy/cold.py" 30
php_source "$REPO/src/Legacy/Old.php"
python_source "$REPO/src/Legacy/Core/Clean.py" 40
python_source "$REPO/src/Other/other.py" 3
( cd "$REPO" && python3 "$RATCHET" init >/dev/null )
set_mark "$REPO" src/Legacy/hot.py '{"complexity": 9, "max_fn_lines": 40, "ignores": 2}'
set_mark "$REPO" src/Legacy/cold.py '{"complexity": 5, "max_fn_lines": 30, "ignores": 0}'
set_mark "$REPO" src/Legacy/Old.php '{"complexity": 3, "max_fn_lines": 60, "ignores": 0}'
set_mark "$REPO" src/Legacy/Core/Clean.py '{"complexity": 7, "max_fn_lines": 50, "ignores": 1}'
commit_all "$REPO" "c1: sources, baseline, zone clean"
FIRST_SHA=$(short_head "$REPO")
for change in 2 3 4 5; do
    echo "# change $change" >> "$REPO/src/Legacy/hot.py"
    commit_all "$REPO" "hot change $change"
done
printf 'zone: legacy\n' > "$REPO/src/Legacy/.craft-rules.yml"
commit_all "$REPO" "C: declare the legacy zone"
DECLARED_SHA=$(short_head "$REPO")
set_mark "$REPO" src/Legacy/hot.py '{"complexity": 4}'
commit_all "$REPO" "improve hot.py"
# Criterion 15 compares against the tree as built, before any run of the helper.
STATUS_BEFORE=$(git -C "$REPO" status --porcelain)
BASELINE_BEFORE=$(shasum "$REPO/.craftsman-baseline.json")

copy_repo() { # <name>: a fresh copy of the fixture, its path on stdout
    rm -rf "${WORK:?}/$1"
    cp -R "$REPO" "$WORK/$1"
    echo "$WORK/$1"
}

# --- Criteria 1 and 2: refusals ---
OUT=$(run_tool "$REPO" src/Clean)
has_line "a clean zone is refused with its declaring file" "$OUT" \
    "refused: src/Clean is not a legacy zone (clean zone declared by src/Clean/.craft-rules.yml)"
has_line "the clean refusal exits 2" "$OUT" "exit=2"
OUT=$(run_tool "$REPO" src/Other)
if grep -q '^refused: src/Other is not a legacy zone (no zone)$' <<<"$OUT"; then
    log_pass "a directory in no zone is refused, naming none"
else
    log_fail "a directory in no zone is refused, naming none" "$OUT"
fi
has_line "the no-zone refusal exits 2" "$OUT" "exit=2"
OUT=$(run_tool "$REPO" src/Missing)
has_line "a missing directory is refused" "$OUT" "refused: src/Missing is not a directory"
has_line "the missing-directory refusal exits 2" "$OUT" "exit=2"
OUT=$(run_tool "$REPO" src/Legacy --json)
has_line "no other flag exists" "$OUT" "exit=2"

# --- Criterion 3: a nested clean zone is not part of the legacy zone ---
PROGRESS=$(run_tool "$REPO" src/Legacy --progress)
has_line "progress exits 0" "$PROGRESS" "exit=0"
lacks_text "a file under a nested clean zone has no block" "$PROGRESS" "src/Legacy/Core/Clean.py"
has_line "a file of the zone has its block" "$PROGRESS" "src/Legacy/cold.py"

# --- Criteria 4 and 5: the hotspot decides, the rule is stated, the output is stable ---
NEXT=$(run_tool "$REPO" src/Legacy)
has_line "the hot file is the next step" "$NEXT" "next step: src/Legacy/hot.py"
has_line "the selection rule is stated" "$NEXT" \
    "selection: files with a gap to a declared threshold, by hotspot rank (churn x complexity, 12 months), then complexity mark, then path"
outputs_match "two runs on one tree print the same bytes" "$NEXT" "$(run_tool "$REPO" src/Legacy)"

# --- Criterion 6: no test means a characterization test first ---
has_line "no test: characterization test first" "$NEXT" \
    "technique: characterization test first (/craftsman:legacy cover src/Legacy/hot.py)"
has_line "no test: no mark moves yet" "$NEXT" "expected: no mark moves, the next step lowers max_fn_lines"
TESTED=$(copy_repo tested)
mkdir -p "$TESTED/tests"
printf 'def test_handle():\n    assert True\n' > "$TESTED/tests/test_hot.py"
git -C "$TESTED" add tests/test_hot.py
OUT=$(run_tool "$TESTED" src/Legacy)
has_line "a tracked test is named" "$OUT" "test: tests/test_hot.py"
has_line "a tracked test leads to the refactoring" "$OUT" "technique: Extract Function on the longest function"
has_line "the refactoring names the mark it lowers" "$OUT" "expected: max_fn_lines below 40"

# --- Criterion 7: the metric to lower, in the fixed order ---
SHORT=$(copy_repo short-functions)
set_mark "$SHORT" src/Legacy/hot.py '{"max_fn_lines": 20}'
OUT=$(run_tool "$SHORT" src/Legacy)
has_line "functions within the limit: ignores is next" "$OUT" "expected: no mark moves, the next step lowers ignores"
set_mark "$SHORT" src/Legacy/hot.py '{"ignores": 0, "rules": {"PY004": 3, "PHP001": 1, "PY001": 3}}'
OUT=$(run_tool "$SHORT" src/Legacy)
has_line "then the rule with the highest count, ties by id" "$OUT" "expected: no mark moves, the next step lowers rules PY001"

# --- Criteria 8 and 14c: a language with no limit never makes a gap ---
MET=$(copy_repo all-met)
set_mark "$MET" src/Legacy/hot.py '{"max_fn_lines": 10, "ignores": 0}'
set_mark "$MET" src/Legacy/cold.py '{"max_fn_lines": 10}'
OUT=$(run_tool "$MET" src/Legacy)
has_line "the PHP file with a long function is never chosen" "$OUT" \
    "no step: every marked file meets the declared thresholds (complexity has none)"
has_line "no step exits 0" "$OUT" "exit=0"
OLD_BLOCK=$(sed -n '/^src\/Legacy\/Old.php$/,/^$/p' <<<"$PROGRESS")
if grep -q '^  max_fn_lines: .*clean no threshold declared$' <<<"$OLD_BLOCK"; then
    log_pass "a language with no limit prints no threshold for max_fn_lines"
else
    log_fail "a language with no limit prints no threshold for max_fn_lines" "$OLD_BLOCK"
fi

# --- Criterion 9: complexity has no threshold, totals and files alike ---
COMPLEXITY_LINES=$(grep -c '^  complexity: ' <<<"$PROGRESS")
UNDECLARED=$(grep -c '^  complexity: .*, clean no threshold declared$' <<<"$PROGRESS")
outputs_match "every complexity line has no threshold (totals and 3 files)" "4 4" "$COMPLEXITY_LINES $UNDECLARED"

# --- Criteria 10 and 13: then is the mark at the declaration commit ---
has_line "the header names the declaration commit" "$PROGRESS" \
    "declared at: $DECLARED_SHA $(git -C "$REPO" log -1 --format=%cd --date=short "$DECLARED_SHA")"
lacks_text "an earlier clean declaration is not the declaration" "$PROGRESS" "declared at: $FIRST_SHA"
HOT_BLOCK=$(sed -n '/^src\/Legacy\/hot.py$/,/^$/p' <<<"$PROGRESS")
has_line "an improved mark shows then and now" "$HOT_BLOCK" "  complexity: then 9, now 4, clean no threshold declared"
has_line "the zone totals sum complexity" "$PROGRESS" "  complexity: then 17, now 12, clean no threshold declared"
has_line "the zone totals count files over their limit" "$PROGRESS" \
    "  max_fn_lines files over the limit: then 2, now 2, clean 0"
has_line "a file with no limit is counted apart" "$PROGRESS" \
    "  max_fn_lines not judged: 1 file, its language declares no debt_function_lines"

# --- Round 2 review: a version git cannot read is unknown, never a break ---
drop_blob() { # <repository> <commit>:<path>: git can no longer read that version
    local object
    object=$(git -C "$1" rev-parse "$2")
    rm -f "$1/.git/objects/${object:0:2}/${object:2}"
}
UNREADABLE=$(copy_repo unreadable-rules)
printf 'zone: legacy\nrules:\n  PHP001: warn\n' > "$UNREADABLE/src/Legacy/.craft-rules.yml"
commit_all "$UNREADABLE" "a legacy version git will not read"
UNREADABLE_SHA=$(short_head "$UNREADABLE")
printf 'zone: legacy\n' > "$UNREADABLE/src/Legacy/.craft-rules.yml"
commit_all "$UNREADABLE" "the newest legacy version"
drop_blob "$UNREADABLE" "$UNREADABLE_SHA:src/Legacy/.craft-rules.yml"
OUT=$(run_tool "$UNREADABLE" src/Legacy --progress)
has_line "an unreadable historic version makes the declaration unknown" "$OUT" \
    "declared at: unknown (could not read src/Legacy/.craft-rules.yml at $UNREADABLE_SHA)"
has_line "an unreadable historic version is not a traceback" "$OUT" "exit=0"
NO_BLOB=$(copy_repo unreadable-baseline)
drop_blob "$NO_BLOB" "$DECLARED_SHA:.craftsman-baseline.json"
OUT=$(run_tool "$NO_BLOB" src/Legacy --progress)
has_line "a baseline git cannot read is not a baseline that came later" "$OUT" \
    "then: unknown (could not read .craftsman-baseline.json at $DECLARED_SHA)"

# --- Round 3 review: a committed baseline that is not JSON is unknown, not "no mark" ---
BROKEN=$(copy_repo broken-baseline)
cp "$BROKEN/.craftsman-baseline.json" "$WORK/valid-baseline.json"
printf 'zone: clean\n' > "$BROKEN/src/Legacy/.craft-rules.yml"
commit_all "$BROKEN" "back to clean"
printf 'zone: legacy\n' > "$BROKEN/src/Legacy/.craft-rules.yml"
printf 'not json {\n' > "$BROKEN/.craftsman-baseline.json"
commit_all "$BROKEN" "declare again, with a baseline that is not JSON"
BROKEN_SHA=$(short_head "$BROKEN")
cp "$WORK/valid-baseline.json" "$BROKEN/.craftsman-baseline.json"
commit_all "$BROKEN" "restore the baseline"
OUT=$(run_tool "$BROKEN" src/Legacy --progress)
has_line "a committed baseline that is not JSON is unknown" "$OUT" \
    "then: unknown (could not read .craftsman-baseline.json at $BROKEN_SHA)"
lacks_text "a committed baseline that is not JSON is not 'no mark'" "$OUT" "then: no mark"

# --- Round 3 review: a historic version that is not UTF-8 is read, not a traceback ---
LATIN=$(copy_repo latin-1)
printf 'zone: legacy\n# caf\351\n' > "$LATIN/src/Legacy/.craft-rules.yml"
commit_all "$LATIN" "a legacy version with a latin-1 byte"
printf 'zone: legacy\n' > "$LATIN/src/Legacy/.craft-rules.yml"
commit_all "$LATIN" "the newest legacy version"
LATIN_ERR="$WORK/latin-1.err"
OUT=$( cd "$LATIN" && python3 "$TOOL" src/Legacy --progress 2>"$LATIN_ERR"; echo "exit=$?" )
has_line "a latin-1 byte in history exits 0" "$OUT" "exit=0"
has_line "a latin-1 byte in history keeps the declaration commit" "$OUT" \
    "declared at: $DECLARED_SHA $(git -C "$REPO" log -1 --format=%cd --date=short "$DECLARED_SHA")"
lacks_text "a latin-1 byte in history prints no traceback" "$(cat "$LATIN_ERR")" "Traceback"

# --- Round 3 review note: the then totals say which files they leave out ---
ADDED=$(copy_repo added-after)
python_source "$ADDED/src/Legacy/added.py" 3
python3 - "$ADDED/.craftsman-baseline.json" <<'PY'
import json, sys
with open(sys.argv[1]) as handle:
    rows = json.load(handle)
cold = next(row for row in rows if row["path"] == "src/Legacy/cold.py")
rows.append(dict(cold, path="src/Legacy/added.py"))
with open(sys.argv[1], "w") as handle:
    json.dump(rows, handle)
PY
OUT=$(run_tool "$ADDED" src/Legacy --progress)
has_line "a file marked after the declaration has no then" "$OUT" "  then: no mark"
has_line "the then totals name the files they leave out" "$OUT" \
    "  then column: 3 of 4 files, the others have no comparable mark at the declaration"
lacks_text "the totals say nothing when every file is compared" "$PROGRESS" "then column:"

# --- Criterion 11: the baseline came after the zone ---
LATE="$WORK/late"
mkdir -p "$LATE/src/Legacy"
git -C "$LATE" init -q
git -C "$LATE" config user.email t@t.t
git -C "$LATE" config user.name t
printf 'zone: legacy\n' > "$LATE/src/Legacy/.craft-rules.yml"
python_source "$LATE/src/Legacy/late.py" 30
commit_all "$LATE" "declare the zone"
LATE_SHA=$(short_head "$LATE")
( cd "$LATE" && python3 "$RATCHET" init >/dev/null )
commit_all "$LATE" "baseline after the zone"
OUT=$(run_tool "$LATE" src/Legacy --progress)
has_line "a baseline after the zone has no then" "$OUT" \
    "then: unknown (no .craftsman-baseline.json at $LATE_SHA, the baseline came after the zone)"

# --- Criterion 12: an uncommitted declaration ---
UNCOMMITTED="$WORK/uncommitted"
mkdir -p "$UNCOMMITTED/src/Legacy"
git -C "$UNCOMMITTED" init -q
git -C "$UNCOMMITTED" config user.email t@t.t
git -C "$UNCOMMITTED" config user.name t
python_source "$UNCOMMITTED/src/Legacy/late.py" 30
( cd "$UNCOMMITTED" && python3 "$RATCHET" init >/dev/null )
commit_all "$UNCOMMITTED" "sources and baseline"
printf 'zone: legacy\n' > "$UNCOMMITTED/src/Legacy/.craft-rules.yml"
OUT=$(run_tool "$UNCOMMITTED" src/Legacy --progress)
has_line "an uncommitted zone line has no declaration commit" "$OUT" \
    "declared at: unknown (the zone declaration is not committed)"
if grep -q '^  complexity: then -, now [0-9]*, clean no threshold declared$' <<<"$OUT"; then
    log_pass "the now column is still printed"
else
    log_fail "the now column is still printed" "$OUT"
fi

# --- Criterion 14: nothing marked ---
UNMARKED=$(copy_repo unmarked)
rm "$UNMARKED/.craftsman-baseline.json"
ANCHOR_LINE="no .craftsman-baseline.json at .: nothing is marked, no step to propose"
for mode in "" "--progress"; do
    OUT=$(run_tool "$UNMARKED" src/Legacy $mode)
    has_line "no baseline [${mode:-next}]" "$OUT" "$ANCHOR_LINE"
    has_line "no baseline exits 0 [${mode:-next}]" "$OUT" "exit=0"
done
EMPTY=$(copy_repo empty-zone)
python3 - "$EMPTY/.craftsman-baseline.json" <<'PY'
import json, sys
with open(sys.argv[1]) as handle:
    rows = [row for row in json.load(handle) if not row["path"].startswith("src/Legacy/")]
with open(sys.argv[1], "w") as handle:
    json.dump(rows, handle)
PY
for mode in "" "--progress"; do
    OUT=$(run_tool "$EMPTY" src/Legacy $mode)
    has_line "no marked file [${mode:-next}]" "$OUT" "no marked file in src/Legacy"
    has_line "no marked file exits 0 [${mode:-next}]" "$OUT" "exit=0"
done

# --- Criterion 15: read-only, no model call ---
FAKE_BIN="$WORK/fake-bin"
mkdir -p "$FAKE_BIN"
printf '#!/bin/sh\necho called >> "%s/claude-calls"\n' "$WORK" > "$FAKE_BIN/claude"
chmod +x "$FAKE_BIN/claude"
PATH="$FAKE_BIN:$PATH" run_tool "$REPO" src/Legacy >/dev/null
PATH="$FAKE_BIN:$PATH" run_tool "$REPO" src/Legacy --progress >/dev/null
outputs_match "the working tree is unchanged" "$STATUS_BEFORE" "$(git -C "$REPO" status --porcelain)"
outputs_match "the baseline bytes are unchanged" "$BASELINE_BEFORE" "$(shasum "$REPO/.craftsman-baseline.json")"
if [[ -e "$WORK/claude-calls" ]]; then
    log_fail "no model call" "$(cat "$WORK/claude-calls")"
else
    log_pass "no model call"
fi

test_summary
