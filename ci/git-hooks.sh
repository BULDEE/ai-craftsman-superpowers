#!/usr/bin/env bash
# =============================================================================
# git-hooks.sh: `craftsman-ci install-hooks [--force]` (CR-347, red team G4)
# Outside Claude Code nothing applied the rules: a commit from a terminal or
# another editor went through whatever it held. These hooks run the pipeline
# the CI runs, from the same engine:
#   pre-commit  the staged files, against HEAD
#   pre-push    the files the pushed commits change, against the remote
# A warning never stops a commit, a blocking violation does (exit 2), and
# `git commit --no-verify` stays the developer's explicit way past it.
#
# The plugin moves on every update (its cache directory carries the version),
# so a hook does not trust the path it was written with: it falls back to the
# newest version next to it, then to craftsman-ci on PATH, and says so when
# it finds none rather than passing in silence.
# =============================================================================
set -uo pipefail

GIT_HOOK_MARKER="craftsman-git-hook v1"

_git_hook_body() { # <hook name> <plugin root>
    local hook="$1" root="$2"
    cat <<EOF
#!/usr/bin/env bash
# ${GIT_HOOK_MARKER}: written by craftsman-ci install-hooks, safe to delete.
set -uo pipefail
plugin_at='${root}'
_craftsman_ci() {
    local newest
    [[ -f "\$plugin_at/ci/craftsman-ci.sh" ]] && { echo "\$plugin_at/ci/craftsman-ci.sh"; return; }
    newest=\$(ls -d "\$(dirname "\$plugin_at")"/*/ci/craftsman-ci.sh 2>/dev/null | sort -V | tail -1)
    [[ -n "\$newest" ]] && { echo "\$newest"; return; }
    command -v craftsman-ci 2>/dev/null
}
CI=\$(_craftsman_ci)
if [[ -z "\$CI" ]]; then
    echo "craftsman: ${hook} found no craftsman-ci (plugin moved or removed), nothing was checked." >&2
    exit 0
fi
EOF
    if [[ "$hook" == "pre-commit" ]]; then
        cat <<'EOF'
git rev-parse -q --verify HEAD >/dev/null || { echo "craftsman: first commit, nothing to compare against." >&2; exit 0; }
STAGED=()
while IFS= read -r -d '' path; do STAGED+=("$path"); done < <(git diff --cached --name-only -z --diff-filter=ACMR)
[[ ${#STAGED[@]} -gt 0 ]] || exit 0
bash "$CI" --changed-only --base HEAD "${STAGED[@]}"
status=$?
[[ $status -eq 2 ]] && echo "craftsman: commit refused. Fix the findings above, or commit with --no-verify and say why." >&2
[[ $status -eq 2 ]] && exit 1
exit 0
EOF
    else
        cat <<'EOF'
# git hands one line per ref: <local ref> <local sha> <remote ref> <remote sha>.
# Judged: the files the pushed commits change, against what the remote has.
# A file left untracked or unstaged is not sent, so it is not judged.
REMOTE="${1:-origin}"
STATUS=0
while read -r _local_ref local_sha _remote_ref remote_sha; do
    [[ "$local_sha" =~ ^0+$ ]] && continue
    base="$remote_sha"
    if [[ "$base" =~ ^0+$ ]] || ! git cat-file -e "${base}^{commit}" 2>/dev/null; then
        base=$(git rev-parse -q --verify "refs/remotes/$REMOTE/HEAD" || git rev-parse -q --verify "refs/remotes/$REMOTE/main" || git rev-parse -q --verify "refs/remotes/$REMOTE/master")
    fi
    if [[ -z "$base" ]]; then
        echo "craftsman: the remote holds nothing to compare against, run craftsman-ci on the tree." >&2
        continue
    fi
    PUSHED=()
    while IFS= read -r -d '' path; do [[ -f "$path" ]] && PUSHED+=("$path"); done \
        < <(git diff --name-only -z --diff-filter=ACMR "$base" "$local_sha")
    [[ ${#PUSHED[@]} -gt 0 ]] || continue
    bash "$CI" --changed-only --base "$base" "${PUSHED[@]}"
    [[ $? -eq 2 ]] && STATUS=1
done
[[ $STATUS -eq 1 ]] && echo "craftsman: push refused. Fix the findings above, or push with --no-verify and say why." >&2
exit "$STATUS"
EOF
    fi
}

_git_hook_install_one() { # <hooks dir> <hook name> <plugin root> <force>
    local target="$1/$2"
    if [[ -f "$target" ]] && ! grep -q "$GIT_HOOK_MARKER" "$target" 2>/dev/null; then
        if [[ "$4" != true ]]; then
            echo "craftsman-ci: $target is not ours. Rerun with --force to keep it as $2.craftsman-backup and install." >&2
            return 2
        fi
        mv "$target" "$target.craftsman-backup" || return 2
    fi
    _git_hook_body "$2" "$3" > "$target" && chmod +x "$target" && echo "Installed $target"
}

git_hooks_install() { # <plugin root> [--force]
    local root="$1" force=false hooks_dir status=0 hook
    [[ "${2:-}" == "--force" ]] && force=true
    hooks_dir=$(git rev-parse --git-path hooks 2>/dev/null) || {
        echo "craftsman-ci: install-hooks needs a git repository, and this is not one." >&2
        return 2
    }
    mkdir -p "$hooks_dir" || return 2
    for hook in pre-commit pre-push; do
        _git_hook_install_one "$hooks_dir" "$hook" "$root" "$force" || status=2
    done
    return "$status"
}
