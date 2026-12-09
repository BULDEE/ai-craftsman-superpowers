#!/usr/bin/env bash
# Builds the plugin folder the Claude directory reads, and checks it against
# the directory's limits (https://claude.com/docs/plugins/pre-submission-checklist).
#
# The directory validates one folder, every file in it, and installs only that
# folder. The repository root holds tests, benchmarks, documentation and other
# hosts' adapters: 1031 files against a cap of 512. This tree is what Claude
# Code loads, built from a ref, and published to the `directory` branch the
# portal tracks.
#
# Usage:
#   scripts/directory-tree.sh build <ref> <empty directory>
#   scripts/directory-tree.sh check <directory>
# Exit 0 clean, 1 a finding, 2 usage.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The icon is an SVG, text the directory reads. A PNG is refused: the
# directory refuses an image a script could reach, and counts every hook that
# runs an interpreter on a path it cannot resolve as one that could (CR-422).
RUNTIME_PATHS=(
    .claude-plugin/plugin.json .claude-plugin/icon.svg
    hooks skills agents knowledge packs bin rules schemas teams ci LICENSE
)
# The cockpit mod (mods/) stays out (CR-424): the directory accepts a mod only
# from Verified organizations, and refuses four of its traits besides. The
# tree's plugin.json drops every key that names a file under mods/ (`hooks`
# and `types` today), so it names nothing the tree does not hold. The mod
# ships with an install from the repository.
MOD_PREFIX="./mods/"
# What a directory install never runs, left out (CR-419): the pipeline's
# provider adapters, which read GITLAB_TOKEN and BITBUCKET_TOKEN and reach a
# pipeline from the repository, the pipeline templates, which install a
# project's packages inside that pipeline and are useless without the
# adapters (the ci skill and `craftsman-ci init` point at the repository's
# copy), the factory's Linear API transport, which reads an API key from the
# environment (the Linear tools the user connected serve that queue here), and
# the Grok installer and the hook export to other hosts (ci/host_hooks.py),
# which a Claude Code install never runs. The rest of ci/ stays: the
# factory's gate and the setup skill's baseline run ci/craftsman-ci.sh, and
# the session context sources ci/doctrine-export.sh.
EXCLUDED_PATHS=(ci/adapters ci/templates ci/host_hooks.py bin/craftsman-grok-install
    packs/factory/connectors/linear.yml packs/factory/scripts/factorylib/linear_api.py)
README_SOURCE="docs/directory/README.md"
MAX_FILES=512
MAX_TEXT_BYTES=262144

die_usage() {
    echo "usage: scripts/directory-tree.sh build <ref> <empty directory> | check <directory>" >&2
    exit 2
}

build_tree() {
    local ref="$1" out="$2"
    [[ -d "$out" && "$ref" != -* ]] || die_usage
    [[ -z "$(ls -A "$out")" ]] || { echo "directory-tree: $out is not empty" >&2; exit 2; }
    git -C "$ROOT_DIR" archive "$ref" "${RUNTIME_PATHS[@]}" "${EXCLUDED_PATHS[@]/#/:(exclude)}" | tar -x -C "$out"
    git -C "$ROOT_DIR" show "$ref:$README_SOURCE" > "$out/README.md"
    git -C "$ROOT_DIR" show "$ref:.claude-plugin/plugin.json" |
        jq --arg mods "$MOD_PREFIX" 'with_entries(select(.value | tostring | startswith($mods) | not))' > "$out/.claude-plugin/plugin.json"
    check_tree "$out"
}

is_image() {
    case "$1" in
        *.png|*.jpg|*.jpeg|*.gif|*.webp) return 0 ;;
    esac
    return 1
}

oversized_text() {
    local dir="$1" file
    while IFS= read -r file; do
        is_image "$file" && continue
        [[ $(wc -c < "$dir/$file") -le $MAX_TEXT_BYTES ]] && continue
        echo "over 256 KiB: $file"
    done < <(cd "$dir" && find . -type f | sed 's|^\./||')
}

check_tree() {
    local dir="$1" findings
    [[ -d "$dir" ]] || die_usage
    findings="$(tree_findings "$dir")"
    [[ -z "$findings" ]] && { echo "directory-tree: $(find "$dir" -type f | wc -l | tr -d ' ') files, clean"; return 0; }
    printf '%s\n' "$findings"
    return 1
}

# The directory refuses a binary a script could reach, so the tree holds no
# image or font, and its icon ships as SVG text (CR-422).
asset_findings() {
    local dir="$1"
    find "$dir" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' \
        -o -iname '*.webp' -o -iname '*.ico' -o -iname '*.ttf' -o -iname '*.otf' -o -iname '*.woff' \
        -o -iname '*.woff2' \) | sed "s|^$dir/|image or font the directory holds: |"
    [[ -f "$dir/.claude-plugin/icon.svg" ]] || echo "no icon: .claude-plugin/icon.svg"
    return 0
}

# The tree has its README, holds no mod (a hooks file with a `modules` entry),
# and its plugin.json names only paths the tree holds (CR-424).
manifest_findings() {
    local dir="$1" path
    [[ -f "$dir/README.md" ]] || echo "no README.md"
    { grep -rl --include='*.json' '"modules"' "$dir" || true; } | sed "s|^$dir/|mod the directory accepts only from Verified organizations: |"
    while IFS= read -r path; do
        [[ -e "$dir/$path" ]] || echo "plugin.json names a path the tree does not hold: $path"
    done < <(jq -r '.. | strings | select(startswith("./"))' "$dir/.claude-plugin/plugin.json")
    return 0
}

tree_findings() {
    local dir="$1" count
    count="$(find "$dir" -type f | wc -l | tr -d ' ')"
    [[ "$count" -gt "$MAX_FILES" ]] && echo "too many files: $count (the directory reads $MAX_FILES)"
    find "$dir" -type l | sed "s|^$dir/|symbolic link: |"
    find "$dir" -type f \( -iname 'claude.md' -o -iname 'claude.local.md' -o -iname 'agents.md' \) | sed "s|^$dir/|instruction file the directory refuses: |"
    find "$dir" -name '.DS_Store' -o -name 'Thumbs.db' -o -name '__MACOSX' | sed "s|^$dir/|system file: |"
    oversized_text "$dir"
    asset_findings "$dir"
    manifest_findings "$dir"
    return 0
}

case "${1:-}" in
    build) [[ $# -eq 3 ]] || die_usage; build_tree "$2" "$3" ;;
    check) [[ $# -eq 2 ]] || die_usage; check_tree "$2" ;;
    *) die_usage ;;
esac
