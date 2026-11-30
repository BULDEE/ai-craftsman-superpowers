#!/usr/bin/env bash
# =============================================================================
# Metrics path of a write landing in a sibling worktree (CR-342)
# A session started in one checkout edits files in another worktree of the
# same repository. The project was keyed on $PWD alone, so 93.2% of a month of
# violation rows carried <outside-project> and no file. A worktree of the same
# repository is the same project. A foreign repository still is not.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-wt.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_DATA="$WORK/data"
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export CLAUDE_PLUGIN_OPTION_strictness="strict"
export HOME="$WORK/home"
mkdir -p "$HOME/.claude"

MAIN="$WORK/shop"
SIBLING="$WORK/shop-wt-feature"
FOREIGN="$WORK/other"
mkdir -p "$MAIN/src/Domain" "$FOREIGN/src/Domain"
(
    command git -C "$MAIN" init -q
    command git -C "$MAIN" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    command git -C "$MAIN" worktree add -q "$SIBLING" -b feature
    command git -C "$FOREIGN" init -q
) >/dev/null 2>&1
mkdir -p "$SIBLING/src/Domain"

BAD='<?php
final class Order {}'
printf '%s\n' "$BAD" > "$SIBLING/src/Domain/Order.php"
printf '%s\n' "$BAD" > "$FOREIGN/src/Domain/Order.php"

post_write_from_main() {
    ( cd "$MAIN" && jq -n --arg fp "$1" '{"session_id":"wt","tool_name":"Write","tool_input":{"file_path":$fp}}' \
        | bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )
}

rows_for() {
    python3 - "$CLAUDE_PLUGIN_DATA/metrics.db" "$1" <<'PY'
import sqlite3, sys
db = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
for pattern, path in db.execute(
        "SELECT file_pattern, coalesce(file_path,'') FROM violations WHERE rule = 'PHP001' AND coalesce(file_path,'') LIKE ? OR (rule = 'PHP001' AND ? = '')",
        (f"%{sys.argv[2]}", sys.argv[2])):
    print(f"{pattern}|{path}")
PY
}

echo ""
echo "=== Metrics: writes in a sibling worktree keep their file ==="

post_write_from_main "$SIBLING/src/Domain/Order.php"
row=$(rows_for "src/Domain/Order.php" | head -1)
if [[ "$row" == "src/Domain/**/*.php|src/Domain/Order.php" ]]; then
    log_pass "a write in a sibling worktree is recorded with its project-relative file"
else
    log_fail "sibling worktree row" "expected 'src/Domain/**/*.php|src/Domain/Order.php', got '${row:-no row}'"
fi

before=$(rows_for "" | wc -l | tr -d ' ')
post_write_from_main "$FOREIGN/src/Domain/Order.php"
after_rows=$(rows_for "")
new=$(printf '%s\n' "$after_rows" | tail -n +"$((before + 1))")
if [[ -n "$new" ]] && ! printf '%s\n' "$new" | grep -qv '^<outside-project>|$'; then
    log_pass "a write in a foreign repository stays <outside-project> with no file"
else
    log_fail "foreign repository row" "expected only '<outside-project>|', got '${new:-no row}'"
fi

# The audit could not filter a session or an interactive run: no row carried
# either (CR-342). An interactive Claude Code session says `cli`, the plugin's
# own headless reviewers say `sdk-cli`, and are 98% of the transcripts.
printf '%s\n' "$BAD" > "$SIBLING/src/Domain/Tagged.php"
( cd "$MAIN" && jq -n --arg fp "$SIBLING/src/Domain/Tagged.php" \
    '{"session_id":"sess-42","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":$fp}}' \
    | CLAUDECODE=1 CLAUDE_CODE_ENTRYPOINT=cli bash "$ROOT_DIR/hooks/post-write-check.sh" >/dev/null 2>&1 )
tags=$(python3 - "$CLAUDE_PLUGIN_DATA/metrics.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
try:
    row = db.execute("SELECT session_id, host, entrypoint FROM violations WHERE file_path = 'src/Domain/Tagged.php' LIMIT 1").fetchone()
except sqlite3.OperationalError as error:
    row = (str(error),)
print("|".join(str(v) for v in row) if row else "no row")
PY
)
if [[ "$tags" == "sess-42|claude-code|cli" ]]; then
    log_pass "a violation row carries its session, host and entrypoint"
else
    log_fail "violation tags" "expected 'sess-42|claude-code|cli', got '$tags'"
fi

# A new file in a directory that does not exist yet: the case of a refusal
# before write, the component whose effect is proven. Resolved from the
# nearest existing ancestor.
( cd "$MAIN" && jq -n --arg fp "$SIBLING/src/Domain/Fresh/Cart.php" \
    --arg c $'<?php\ndeclare(strict_types=1);\nnamespace App\\Domain\\Fresh;\nuse App\\Infrastructure\\Doctrine\\CartRepository;\nfinal class Cart {}' \
    '{"session_id":"wt","hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":$fp,"content":$c}}' \
    | bash "$ROOT_DIR/hooks/pre-write-check.sh" >/dev/null 2>&1 )
fresh=$(python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$CLAUDE_PLUGIN_DATA/metrics.db" \
    "SELECT file_pattern || '|' || coalesce(file_path,'') FROM violations WHERE rule = 'LAYER001' ORDER BY id DESC LIMIT 1;" 2>/dev/null | tail -1)
if [[ "$fresh" == "src/Domain/Fresh/**/*.php|src/Domain/Fresh/Cart.php" ]]; then
    log_pass "a refused write into a directory not yet created keeps its file"
else
    log_fail "refusal in a new directory" "expected 'src/Domain/Fresh/**/*.php|src/Domain/Fresh/Cart.php', got '${fresh:-no row}'"
fi

test_summary
