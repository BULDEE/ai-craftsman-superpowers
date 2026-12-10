#!/usr/bin/env bash
# =============================================================================
# The files a Bash command wrote, when the host lists none (CR-442).
#
# Claude Code lists them in tool_response.bashEditDiff only when recording is
# on, and 95 percent of the shell writes measured came without that list.
# shell-write-mark.sh leaves an empty mark per call before the command runs,
# and post-write-check.sh keeps what `git status` reports newer than it.
#
# The mark lives in the Git directory: per worktree, never in `git status`,
# and never left in TMPDIR between the two hooks. Finding the session's data
# directory would start python3 (session-files.sh), and both hooks run around
# every Bash call. No function here starts one.
#
#   shell_writes_mark_path <payload>  the call's mark, nothing outside a work tree
#   shell_writes_mark <payload>       creates it, and sweeps marks older than a day
#   shell_writes_found <mark>         the files changed since the mark, absolute
#   shell_writes_known <list>         the ones a loaded pack claims (lang_for_file)
# =============================================================================

shell_writes_mark_path() {
    local call_id inside="" git_dir=""
    call_id=$(printf '%s' "$1" | jq -r '.tool_use_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-')
    [[ -n "$call_id" ]] || return 0
    { read -r inside && read -r git_dir; } < <(git -C "$PWD" rev-parse --is-inside-work-tree --absolute-git-dir 2>/dev/null)
    [[ "$inside" == "true" && -n "$git_dir" ]] || return 0
    printf '%s/craftsman/bash-%s' "$git_dir" "$call_id"
}

shell_writes_mark() {
    local mark
    mark=$(shell_writes_mark_path "$1")
    [[ -n "$mark" ]] || return 0
    mkdir -p "${mark%/*}" 2>/dev/null || return 0
    : > "$mark" 2>/dev/null
    find "${mark%/*}" -maxdepth 1 -type f -name 'bash-*' -mtime +0 -exec rm -f {} + 2>/dev/null
    return 0
}

# Every path `git status` reports, made absolute, kept when it is a regular
# file strictly newer than the mark: ignored files, submodules, deletions and
# anything outside the repository never reach the list. A file a git
# operation brought (stash, merge, pull, rebase, checkout) is not a write of
# the session: git already holds its content as an object, the conflicted
# file of a merge included (git writes it before leaving it in the tree).
shell_writes_found() {
    local mark="$1" top record
    local -a paths=()
    top=$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null) || return 0
    while IFS= read -r -d '' record; do
        paths+=("${top}/${record:3}")
    done < <(git --no-optional-locks -C "$top" status --porcelain=v1 -z --untracked-files=all --no-renames 2>/dev/null)
    [[ ${#paths[@]} -gt 0 ]] || return 0
    _shell_writes_new_content "$top" "$(find "${paths[@]}" -maxdepth 0 -type f -newer "$mark" 2>/dev/null)"
    return 0
}

# The files whose content is no object git holds. When git cannot answer for
# every file, every file is kept: no verdict is not a clean verdict.
_shell_writes_new_content() { # <toplevel> <files, one per line>
    local top="$1" files="$2" verdicts
    [[ -n "$files" ]] || return 0
    verdicts=$(printf '%s\n' "$files" | git -C "$top" hash-object --stdin-paths 2>/dev/null \
        | git -C "$top" cat-file --batch-check 2>/dev/null)
    if [[ $(printf '%s\n' "$verdicts" | grep -c .) -ne $(printf '%s\n' "$files" | grep -c .) ]]; then
        printf '%s\n' "$files"
        return 0
    fi
    paste <(printf '%s\n' "$files") <(printf '%s\n' "$verdicts") | awk -F'\t' '$2 ~ / missing$/ { print $1 }'
}

shell_writes_known() {
    local file
    while IFS= read -r file; do
        [[ -n "$file" && -n "$(lang_for_file "$file")" ]] && printf '%s\n' "$file"
    done <<< "$1"
    return 0
}
