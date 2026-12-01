#!/usr/bin/env bash
# =============================================================================
# Debt ledger (CR-352, ponytail gap CG-8)
# A `(debt: why)` marker carried code past a rule and was then visible only in
# the local SQLite of whoever wrote it. The pipeline now counts every debt
# marker in the tree, the ones with no trigger that would retire them, and the
# ones whose date trigger has passed. The ledger informs, it never fails a
# build: the rule already decided when the marker went in.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-debt.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data"
mkdir -p "$HOME/.claude" "$WORK/repo/src"

cat > "$WORK/repo/src/Carried.php" <<'EOF'
<?php
declare(strict_types=1);
final class Carried
{
    public function setName(string $name): void {} // craftsman-ignore: PHP003 (debt: legacy form binding)
    public function setMail(string $mail): void {} // craftsman-ignore: PHP003 (debt: shipped before the VO, until: 2020-01-31)
    public function setRole(string $role): void {} // craftsman-ignore: PHP003 (debt: admin screen, until: #412 merged)
    public function setNote(string $note): void {} // craftsman-ignore: PHP003 (wrong: Doctrine needs it here)
}
EOF
( cd "$WORK/repo" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1

echo ""
echo "=== The pipeline reports the debt the tree carries ==="

LEDGER=$(python3 "$ROOT_DIR/hooks/lib/debt_ledger.py" "$WORK/repo" 2>/dev/null)
if [[ "$(jq -r '[.debt, .no_trigger, .overdue] | @tsv' <<< "$LEDGER" 2>/dev/null)" == $'3\t1\t1' ]]; then
    log_pass "three debt markers, one without a trigger, one past its date (a wrong: verdict is not debt)"
else
    log_fail "ledger counts" "${LEDGER:-no output}"
fi

if [[ "$(jq -r '.markers[] | select(.until == "#412 merged") | .reason' <<< "$LEDGER" 2>/dev/null)" == "admin screen" ]]; then
    log_pass "the trigger is read apart from the reason"
else
    log_fail "trigger parsing" "$(jq -c '.markers' <<< "$LEDGER" 2>/dev/null)"
fi

TEXT=$(cd "$WORK/repo" && bash "$ROOT_DIR/ci/craftsman-ci.sh" --config stack=symfony src 2>/dev/null)
if [[ "$TEXT" == *"Debt: 3 marker(s), 1 without a trigger, 1 past its date"* ]]; then
    log_pass "the text report carries the ledger line"
else
    log_fail "text report" "$(printf '%s' "$TEXT" | tail -3)"
fi
if [[ "$(printf '%s\n' "$TEXT" | tail -1)" == "No issues found in "* ]]; then
    log_pass "the count stays the last line, which pipelines read with tail -1"
else
    log_fail "last line" "$(printf '%s\n' "$TEXT" | tail -1)"
fi

JSON=$(cd "$WORK/repo" && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json --config stack=symfony src 2>/dev/null)
if [[ "$(jq -r '.summary.debt | [.markers, .no_trigger, .overdue] | @tsv' <<< "$JSON" 2>/dev/null)" == $'3\t1\t1' ]]; then
    log_pass "the JSON summary carries the ledger for the adapters"
else
    log_fail "json summary" "$(jq -c '.summary' <<< "$JSON" 2>/dev/null)"
fi

echo ""
echo "=== Symlinks never make the ledger read outside the repository ==="
printf '%s\n' '// craftsman-ignore: PHP002 (debt: PREUVE_LECTURE_HORS_DEPOT, until: 2020-01-01)' > "$WORK/outside.php"
mkdir -p "$WORK/outside-dir"
printf '%s\n' '// craftsman-ignore: PHP003 (debt: TEXTE_DOSSIER_EXTERIEUR)' > "$WORK/outside-dir/External.php"
ln -s "$WORK/outside.php" "$WORK/repo/src/Outside.php"
ln -s "$WORK/outside-dir" "$WORK/repo/src/linked-dir"
ln -s "$WORK/does-not-exist" "$WORK/repo/src/Broken.php"
( cd "$WORK/repo" && git add -A && git -c user.name=t -c user.email=t@t commit -qm links ) >/dev/null 2>&1

LINK_LEDGER=$(python3 "$ROOT_DIR/hooks/lib/debt_ledger.py" "$WORK/repo" 2>/dev/null)
if [[ "$(jq -r '[.debt, .no_trigger, .overdue] | @tsv' <<< "$LINK_LEDGER" 2>/dev/null)" == $'3\t1\t1' ]] \
    && [[ "$LINK_LEDGER" != *PREUVE_LECTURE_HORS_DEPOT* && "$LINK_LEDGER" != *TEXTE_DOSSIER_EXTERIEUR* ]]; then
    log_pass "tracked file, directory and broken symlinks expose no external marker"
else
    log_fail "symlink confinement" "$LINK_LEDGER"
fi

# Exercise the non-git walker too: followlinks=False alone is not enough when
# the starting path itself or a file entry is a symlink.
WALK_CHECK=$(python3 - "$ROOT_DIR/hooks/lib/debt_ledger.py" "$WORK/repo" <<'PY'
import datetime
import importlib.util
import os
import sys
spec = importlib.util.spec_from_file_location("debt_ledger", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
root = sys.argv[2]
files = module._walked_files(root, [])
assert not any(os.path.islink(path) for path in files)
assert not any("linked-dir" in path for path in files)
assert module._markers_in(os.path.join(root, "src/Outside.php"), root, datetime.date.today()) == []
print("safe")
PY
)
if [[ "$WALK_CHECK" == "safe" ]]; then
    log_pass "the fallback walker skips linked starts, directories, files and final reads"
else
    log_fail "fallback walker confinement" "$WALK_CHECK"
fi

LINK_TEXT=$(cd "$WORK/repo" && bash "$ROOT_DIR/ci/craftsman-ci.sh" --config stack=symfony src 2>/dev/null)
if [[ "$LINK_TEXT" == *"Debt: 3 marker(s), 1 without a trigger, 1 past its date"* && "$LINK_TEXT" != *PREUVE_LECTURE_HORS_DEPOT* ]]; then
    log_pass "the CI debt report keeps the internal counts with symlinks present"
else
    log_fail "CI report symlink confinement" "$(printf '%s' "$LINK_TEXT" | tail -3)"
fi

echo ""
echo "=== A trigger does not leak into the recorded verdict ==="

VERDICT=$(cd "$WORK/repo" && CLAUDE_PLUGIN_ROOT="$ROOT_DIR" bash -c '
    source "$CLAUDE_PLUGIN_ROOT/hooks/lib/metrics-db.sh" >/dev/null 2>&1
    metrics_ignore_verdict src/Carried.php PHP003' 2>/dev/null)
if [[ "$VERDICT" == "right|legacy form binding" ]]; then
    log_pass "a bare debt marker records its reason"
else
    log_fail "bare debt verdict" "$VERDICT"
fi

printf '<?php\n// craftsman-ignore: PHP002 (debt: shipped before the VO, until: 2020-01-31)\n' > "$WORK/repo/src/Due.php"
VERDICT=$(cd "$WORK/repo" && CLAUDE_PLUGIN_ROOT="$ROOT_DIR" bash -c '
    source "$CLAUDE_PLUGIN_ROOT/hooks/lib/metrics-db.sh" >/dev/null 2>&1
    metrics_ignore_verdict src/Due.php PHP002' 2>/dev/null)
if [[ "$VERDICT" == "right|shipped before the VO" ]]; then
    log_pass "the reason stops at the trigger"
else
    log_fail "debt verdict with a trigger" "$VERDICT"
fi

test_summary
