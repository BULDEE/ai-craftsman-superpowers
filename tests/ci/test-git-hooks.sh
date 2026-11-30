#!/usr/bin/env bash
# =============================================================================
# craftsman-ci install-hooks (CR-347, red team G4)
# Outside Claude Code nothing applied the rules: a commit from a bare terminal
# went through whatever it held. The git hooks run the same pipeline the CI
# runs: pre-commit on the staged files, pre-push on what the push sends.
# Every run here starts from an environment with no Claude variable at all.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-githooks.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/repo/src"

bare() { # a terminal with no Claude Code in it. craftsman-ignore: WARN-SH001 (wrong: HOME= and PATH= are arguments to env, not shell assignments)
    env -i HOME="$WORK/home" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" \
        GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t "$@"
}

GOOD='<?php
declare(strict_types=1);
final class Good
{
}
'
BAD='<?php
class Bad
{
}
'

cd "$WORK/repo" || exit 1
bare git init -q -b main
printf 'stack: symfony\n' > .craft-config.yml
printf '# repo\n' > README.md
bare git add -A && bare git commit -qm seed --no-verify

echo ""
echo "=== install-hooks writes both hooks ==="

OUT=$(bare bash "$ROOT_DIR/ci/craftsman-ci.sh" install-hooks 2>&1)
if [[ -x .git/hooks/pre-commit && -x .git/hooks/pre-push ]] \
    && grep -q 'craftsman-git-hook' .git/hooks/pre-commit .git/hooks/pre-push; then
    log_pass "pre-commit and pre-push are installed and executable"
else
    log_fail "install-hooks" "$OUT"
fi

echo ""
echo "=== pre-commit judges the staged files ==="

printf '%s' "$BAD" > src/Bad.php
bare git add src/Bad.php
if ! bare git commit -qm "bad" >/dev/null 2>&1 && [[ "$(bare git log --oneline | wc -l | tr -d ' ')" == 1 ]]; then
    log_pass "a commit staging a blocking violation is refused from a bare terminal"
else
    log_fail "pre-commit gate" "the commit went through"
fi
bare git reset -q

printf '%s' "$GOOD" > src/Good.php
bare git add src/Good.php
if bare git commit -qm "good" >/dev/null 2>&1; then
    log_pass "a clean staged file commits, the unstaged violation beside it is not judged"
else
    log_fail "clean commit" "refused while src/Bad.php was not staged"
fi

printf '# more\n' >> README.md
bare git add README.md
if bare git commit -qm "docs" >/dev/null 2>&1; then
    log_pass "a commit with no source file is not refused"
else
    log_fail "docs-only commit" "refused"
fi

echo ""
echo "=== pre-push judges what the push sends ==="

bare git init -q --bare "$WORK/remote.git"
bare git remote add origin "$WORK/remote.git"
bare git push -q -u origin main >/dev/null 2>&1
bare git add src/Bad.php && bare git commit -qm "bad, hook skipped" --no-verify
if ! bare git push -q origin main >/dev/null 2>&1; then
    log_pass "a push carrying a commit that skipped pre-commit is refused"
else
    log_fail "pre-push gate" "the push went through"
fi

echo ""
echo "=== A hook the user wrote is not overwritten ==="

rm -f .git/hooks/pre-commit
printf '#!/bin/sh\necho mine\n' > .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
if ! bare bash "$ROOT_DIR/ci/craftsman-ci.sh" install-hooks >/dev/null 2>&1 && grep -q 'echo mine' .git/hooks/pre-commit; then
    log_pass "install-hooks refuses to replace a foreign hook"
else
    log_fail "foreign hook" "replaced or no refusal"
fi
if bare bash "$ROOT_DIR/ci/craftsman-ci.sh" install-hooks --force >/dev/null 2>&1 \
    && grep -q 'echo mine' .git/hooks/pre-commit.craftsman-backup && grep -q 'craftsman-git-hook' .git/hooks/pre-commit; then
    log_pass "--force keeps the foreign hook as pre-commit.craftsman-backup"
else
    log_fail "--force backup" "no backup or no install"
fi

test_summary
