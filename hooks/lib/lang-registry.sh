#!/usr/bin/env bash
# =============================================================================
# Language Registry - the file-to-language mapping, owned by the packs.
#
# The engine knows the SHAPE of the registry and none of its content. Adding
# the fiftieth language is adding a fiftieth pack, with no edit here and none
# in any hook. The literal `case "$EXT" in php|ts|tsx)` this replaces was
# duplicated across ten call sites with no parity test, and it silently
# disabled every pack whose language it had never heard of.
#
# Usage:
#   source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/lang-registry.sh"
#   lang_registry_init "/path/a/pack.yml" "/path/b/pack.yml"
#   lang_for_file "src/main.dart"        → dart
#   lang_capability dart test_commands   → flutter test
#   lang_all_extensions                  → dart\nphp\nts...
#   pack_dispatch_file "src/main.dart"   → runs every pack_validate_dart*
# =============================================================================

source "$(cd "${BASH_SOURCE[0]%/*}" && pwd)/session-files.sh"
declare -F exit_actions_add >/dev/null || source "${BASH_SOURCE[0]%/*}/exit-actions.sh"

_LANG_REGISTRY_FILE=""
_LANG_REGISTRY_PRIVATE=""
_LANG_REGISTRY_KNOWN_FILE=""
_LANG_REGISTRY_BUILDER=""

_lang_registry_builder() {
    if [[ -z "$_LANG_REGISTRY_BUILDER" ]]; then
        _LANG_REGISTRY_BUILDER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lang_registry.py"
    fi
    printf '%s' "$_LANG_REGISTRY_BUILDER"
}

# The same default the other data readers use (session-files.sh, metrics-db.sh):
# this one said ~/.claude/craftsman, so a hook without CLAUDE_PLUGIN_DATA read a
# registry nobody else wrote (independent verification, 2026-09-15).
_lang_registry_cache_dir() {
    local base
    base=$(session_cache_dir)
    mkdir -p "$base" 2>/dev/null || true
    printf '%s' "$base"
}

# The cache key is the set of manifests, so a project loading a different pack
# set gets a different file rather than a stale one.
_lang_registry_cache_key() {
    printf '%s\n' "$@" | cksum | tr -d ' \t' | cut -c1-16
}

# Rebuild when any manifest is newer than the cache. Parsing six manifests
# costs one python3 start (~40ms), which is most of the hook's 50ms budget, so
# the steady state has to be a file read.
_lang_registry_is_stale() {
    local cache="$1"
    shift
    [[ ! -f "$cache" ]] && return 0
    # An empty cache is a compile that failed once and was kept: rebuilt, not
    # trusted (independent verification, 2026-09-15: zero-line caches from a
    # failed run disabled every pack validator for a month).
    [[ ! -s "$cache" ]] && return 0
    local manifest
    for manifest in "$@"; do
        [[ -f "$manifest" && "$manifest" -nt "$cache" ]] && return 0
    done
    return 1
}

# An unwritable cache directory with no earlier cache: this process compiles
# its own copy rather than judging against none (CR-204 F5).
_lang_registry_private_copy() {
    local private
    private=$(mktemp "${TMPDIR:-/tmp}/craftsman-registry.XXXXXX" 2>/dev/null) || return 1
    if python3 "$(_lang_registry_builder)" "$@" > "$private" 2>/dev/null && [[ -s "$private" ]]; then
        printf '%s' "$private"
        return 0
    fi
    rm -f "$private"
    return 1
}

# A private copy is made inside `$(...)`, so the shell that holds its path is
# the one that removes it when it exits (CR-414). Each line is
# "<$BASH_SUBSHELL><TAB><path>": a subshell inherits the list, and removes only
# the copies it made, never one its parent still reads.
_lang_registry_hold() { # <registry path>
    [[ "$1" == "${TMPDIR:-/tmp}/craftsman-registry."* ]] || return 0
    _LANG_REGISTRY_PRIVATE="${_LANG_REGISTRY_PRIVATE}${BASH_SUBSHELL}"$'\t'"${1}"$'\n'
    exit_actions_add _lang_registry_drop_private
}

_lang_registry_drop_private() {
    local level held
    while IFS=$'\t' read -r level held; do
        [[ "$level" == "$BASH_SUBSHELL" && -n "$held" ]] && rm -f "$held"
    done <<< "$_LANG_REGISTRY_PRIVATE"
    return 0
}

_lang_registry_build_cache() {
    local label="$1"
    shift
    local cache_dir key cache
    cache_dir=$(_lang_registry_cache_dir)
    [[ -n "$cache_dir" ]] || return 0
    key=$(_lang_registry_cache_key "$@")
    cache="${cache_dir}/lang-${label}-${key}.tsv"
    if _lang_registry_is_stale "$cache" "$@"; then
        _lang_registry_rebuild "$cache" "$@"
        return 0
    fi
    printf '%s' "$cache"
}

# _lang_registry_compile_into <cache> <pack.yml>...: 0 once the cache holds
# a fresh compile. Each process compiles into its own file and renames it: one
# write fires a dozen hooks at once, and a shared temporary file let one
# truncate what another was renaming (CR-362: 56 to 74 failure messages out of
# 60 hooks).
_lang_registry_compile_into() {
    local cache="$1" tmp
    shift
    tmp=$(mktemp "${cache}.XXXXXX" 2>/dev/null) || return 1
    if python3 "$(_lang_registry_builder)" "$@" > "$tmp" 2>/dev/null && [[ -s "$tmp" ]] \
        && mv -f "$tmp" "$cache" 2>/dev/null; then
        return 0
    fi
    rm -f "$tmp"
    return 1
}

# _lang_registry_rebuild <cache> <pack.yml>... prints the registry to read.
_lang_registry_rebuild() {
    local cache="$1" private
    shift
    if ! command -v python3 >/dev/null 2>&1; then
        # No python3: an empty registry disables every pack validator, and
        # a silent pass is exactly the failure mode this file exists to
        # remove. Say so once, on stderr, and keep the hook alive.
        echo "craftsman: python3 not found, no language was registered and no pack validator will run" >&2
        : > "$cache"
        printf '%s' "$cache"
        return 0
    fi
    # Only a compile that succeeded AND produced rows replaces the cache; a
    # failure is said once and leaves the previous cache.
    if _lang_registry_compile_into "$cache" "$@"; then
        printf '%s' "$cache"
        return 0
    fi
    if [[ ! -s "$cache" ]] && private=$(_lang_registry_private_copy "$@"); then
        printf '%s' "$private"
        return 0
    fi
    echo "craftsman: the language registry could not be compiled from the pack manifests; the previous registry stays in use" >&2
    printf '%s' "$cache"
}

# lang_registry_init <pack.yml> [<pack.yml> ...]
# The manifests of packs that passed the stack filter. This drives dispatch.
lang_registry_init() {
    # A second init with a different pack set must not serve the first set's
    # memoised answer.
    _LANG_FOR_FILE_KEY=""
    _LANG_FOR_FILE_VALUE=""
    _LANG_REGISTRY_UNBUILT=false

    [[ $# -eq 0 ]] && { _LANG_REGISTRY_FILE=""; return 0; }
    _LANG_REGISTRY_FILE=$(_lang_registry_build_cache "registry" "$@")
    _lang_registry_hold "$_LANG_REGISTRY_FILE"
    _lang_registry_ready || _LANG_REGISTRY_UNBUILT=true
    # Exported so the Python tools (structural metrics, ratchet, hotspots,
    # codemap) read the same registry as the shell, rather than each carrying
    # its own list of extensions. They run as separate processes, so an
    # environment variable is the only channel they share.
    export CRAFTSMAN_LANG_REGISTRY="$_LANG_REGISTRY_FILE"
    return 0
}

# lang_registry_init_known <pack.yml> [<pack.yml> ...]
# Every installed pack's manifest, stack filter or not. This drives discovery.
#
# "No pack claims this file" and "a pack claims it but the project's stack
# excludes it" are different facts. A .php file under stack: react is a
# deliberate exclusion and a legitimate pass; a repository where nothing was
# recognised at all is a gate that never ran. Collapsing the two made
# `--config stack=react` on a PHP file exit 2 with "no source file was found".
lang_registry_init_known() {
    [[ $# -eq 0 ]] && { _LANG_REGISTRY_KNOWN_FILE=""; return 0; }
    _LANG_REGISTRY_KNOWN_FILE=$(_lang_registry_build_cache "known" "$@")
    _lang_registry_hold "$_LANG_REGISTRY_KNOWN_FILE"
    return 0
}

# lang_extension_is_known <path> - some installed pack declares this extension,
# whether or not it is active for this project's stack.
lang_extension_is_known() {
    local file="$1"
    [[ -n "$_LANG_REGISTRY_KNOWN_FILE" && -f "$_LANG_REGISTRY_KNOWN_FILE" ]] || return 1
    local base extension
    base="${file##*/}"
    case "$base" in
        *.*) extension="${base##*.}" ;;
        *)   return 1 ;;
    esac
    awk -F'\t' -v ext="$extension" \
        '$2 == "extensions" && $3 == ext { found = 1; exit } END { exit !found }' \
        "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null
}

# Ready means rows: an empty file is the no-python3 marker, and a registry
# with no rows names no protected config (CR-204 F5).
_lang_registry_ready() {
    [[ -n "$_LANG_REGISTRY_FILE" && -s "$_LANG_REGISTRY_FILE" ]]
}

# lang_registry_unbuilt: packs were loaded and no registry came of them.
# "No pack claims this file" and "the registry could not be built" both make
# lang_for_file answer nothing; the write hooks took the first one's silent
# pass for both when python3 did not run (CR-473). Read from the build the
# hook already made: the steady path starts no extra process.
_LANG_REGISTRY_UNBUILT=false
lang_registry_unbuilt() {
    [[ "$_LANG_REGISTRY_UNBUILT" == true ]]
}

# lang_registry_unbuilt_reason: why, for the refusal. It starts python3, so
# only a hook already on its way to refusing asks it.
lang_registry_unbuilt_reason() {
    local python_status=0
    if ! command -v python3 >/dev/null 2>&1; then
        printf '%s' "python3 is not on PATH"
        return 0
    fi
    python3 -c '' >/dev/null 2>&1 || python_status=$?
    if [[ "$python_status" -ne 0 ]]; then
        printf 'python3 exits %s when started (%s)' "$python_status" "$(command -v python3)"
        return 0
    fi
    printf '%s' "the pack manifests could not be compiled by python3"
}

# lang_for_file <path> → language id, empty when no loaded pack claims it.
# Empty is a legitimate answer: a .go file with no Go pack is a deliberate
# exclusion, not a gap. Callers must not treat it as an error.
# One awk fork costs ~5ms and a single hook invocation asks this question five
# times (dispatch, static analysis, custom rules, metrics, ratchet), which is
# half the 50ms budget spent re-reading one line. Memoise the last answer: hooks
# process one file at a time, so a single-entry cache hits every time.
_LANG_FOR_FILE_KEY=""
_LANG_FOR_FILE_VALUE=""

lang_for_file() {
    local file="$1"
    _lang_registry_ready || return 0

    if [[ "$file" == "$_LANG_FOR_FILE_KEY" ]]; then
        printf '%s' "$_LANG_FOR_FILE_VALUE"
        return 0
    fi

    local base extension resolved=""
    base="${file##*/}"
    case "$base" in
        *.*) extension="${base##*.}" ;;
        *)   _LANG_FOR_FILE_KEY="$file"; _LANG_FOR_FILE_VALUE=""; return 0 ;;
    esac
    resolved=$(awk -F'\t' -v ext="$extension" \
        '$2 == "extensions" && $3 == ext { print $1; exit }' \
        "$_LANG_REGISTRY_FILE" 2>/dev/null)

    _LANG_FOR_FILE_KEY="$file"
    _LANG_FOR_FILE_VALUE="$resolved"
    printf '%s' "$resolved"
}

# lang_capability <language> <capability> → one value per line
lang_capability() {
    local language="$1" capability="$2"
    _lang_registry_ready || return 0
    awk -F'\t' -v lang="$language" -v cap="$capability" \
        '$1 == lang && $2 == cap { print $3 }' \
        "$_LANG_REGISTRY_FILE" 2>/dev/null
}

# lang_fixer <language> <rule> → the absolute path of the pack script that
# rewrites a write for that rule, or nothing. The first row wins.
lang_fixer() {
    local language="$1" rule="$2"
    _lang_registry_ready || return 0
    awk -F'\t' -v lang="$language" -v rule="$rule" \
        '$1 == lang && $2 == "fixers" && index($3, rule "=") == 1 { print $4 "/" substr($3, length(rule) + 2); exit }' \
        "$_LANG_REGISTRY_FILE" 2>/dev/null
}

# lang_all_capability <capability> → every value across every language
lang_all_capability() {
    local capability="$1"
    _lang_registry_ready || return 0
    awk -F'\t' -v cap="$capability" '$2 == cap { print $3 }' \
        "$_LANG_REGISTRY_FILE" 2>/dev/null | sort -u
}

lang_all_extensions() {
    lang_all_capability "extensions"
}

# Every extension any installed pack declares, stack filter or not. This is the
# set a directory walk must visit: excluding a file at walk time is
# indistinguishable, downstream, from the file not existing.
lang_all_known_extensions() {
    [[ -n "$_LANG_REGISTRY_KNOWN_FILE" && -f "$_LANG_REGISTRY_KNOWN_FILE" ]] || return 0
    awk -F'\t' '$2 == "extensions" { print $3 }' \
        "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null | sort -u
}

# The same questions over the KNOWN registry: every installed pack, stack
# filter or not. Discovery asks these, because "a pack claims this project's
# marker but the stack excludes it" is exactly the mismatch worth reporting,
# and the filtered registry cannot see it by construction.
# Built from the manifests on disk when no caller initialised it, the way the
# rule registry does: the session banner and the healthcheck run in the hook's
# own shell while pack_loader_init ran in a subshell, so they read nothing
# without this and reported "none installed" whatever was installed.
_lang_known_autoinit() {
    local root manifest manifests=()
    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    for manifest in "$root"/packs/*/pack.yml; do
        [[ -f "$manifest" ]] && manifests+=("$manifest")
    done
    [[ ${#manifests[@]} -gt 0 ]] || return 1
    lang_registry_init_known "${manifests[@]}"
}

_lang_known_ready() {
    if [[ -z "$_LANG_REGISTRY_KNOWN_FILE" ]]; then
        _lang_known_autoinit >/dev/null 2>&1 || return 1
    fi
    [[ -n "$_LANG_REGISTRY_KNOWN_FILE" && -f "$_LANG_REGISTRY_KNOWN_FILE" ]]
}

# Builds the known registry in the CALLER's shell. Built lazily, it is built
# again by every subshell that asks, since a subshell's variables die with it:
# eight times per SessionStart (pack detection, the healthcheck's checks, the
# routing table). Warmed once, every subshell inherits it.
lang_registry_warm_known() {
    _lang_known_ready || return 0
}

# lang_known_for_file <path> → the language some installed pack claims for
# the extension, stack filter or not. A validator running on the file already
# means its language is enabled; what it asks here is a property of the
# language (its dialect), not a stack decision.
lang_known_for_file() {
    local file="$1" base extension
    _lang_known_ready || return 0
    base="${file##*/}"
    case "$base" in
        *.*) extension="${base##*.}" ;;
        *)   return 0 ;;
    esac
    awk -F'\t' -v ext="$extension" \
        '$2 == "extensions" && $3 == ext { print $1; exit }' \
        "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null
}

lang_all_known_capability() {
    local capability="$1"
    _lang_known_ready || return 0
    awk -F'\t' -v cap="$capability" '$2 == cap { print $3 }' \
        "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null | sort -u
}

lang_known_registered() {
    _lang_known_ready || return 0
    awk -F'\t' '{ print $1 }' "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null | sort -u
}

lang_known_capability() {
    local language="$1" capability="$2"
    _lang_known_ready || return 0
    awk -F'\t' -v lang="$language" -v cap="$capability" \
        '$1 == lang && $2 == cap { print $3 }' "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null
}

# lang_known_pack_name <language> → the name of the pack that declares it (the
# basename of the pack directory the registry recorded). Empty when unknown.
lang_known_pack_name() {
    local language="$1" pack_dir
    _lang_known_ready || return 0
    pack_dir=$(awk -F'\t' -v lang="$language" '$1 == lang { print $4; exit }' \
        "$_LANG_REGISTRY_KNOWN_FILE" 2>/dev/null)
    [[ -n "$pack_dir" ]] && printf '%s' "${pack_dir##*/}"
}

# lang_project_languages <dir> → the languages present in <dir>, one per line,
# from the entry markers each pack declares (`entry_markers` in pack.yml). The
# engine used to look for marker files by name, so a Go, Rust or Python project
# was "other" whatever its pack declared.
# Over the KNOWN registry (every installed pack), which the readers build
# from the manifests on disk: _init_packs runs in a subshell and its registry
# does not reach the caller's shell.
lang_project_languages() {
    local dir="$1" language marker
    while IFS= read -r language; do
        [[ -z "$language" ]] && continue
        while IFS= read -r marker; do
            [[ -n "$marker" && -f "${dir}/${marker}" ]] || continue
            printf '%s\n' "$language"
            break
        done <<< "$(lang_known_capability "$language" entry_markers)"
    done <<< "$(lang_known_registered)"
}

# lang_project_packs <dir> → the packs whose languages are present, by name.
# The stack setting names packs, so pack name is the only vocabulary both the
# setting and the repository share (session start, /craftsman:setup).
lang_project_packs() {
    local language
    while IFS= read -r language; do
        [[ -z "$language" ]] && continue
        lang_known_pack_name "$language"
        echo
    done <<< "$(lang_project_languages "$1")" | sort -u | grep -v '^$'
}

lang_registered() {
    _lang_registry_ready || return 0
    awk -F'\t' '{ print $1 }' "$_LANG_REGISTRY_FILE" 2>/dev/null | sort -u
}

# config_lang_enabled <language> - a language is enabled when a pack compatible
# with the project's stack contributed it. The stack filter already ran in
# _pack_stack_compatible at load time, so presence in the registry IS the gate.
# This replaces one hand-written predicate per language.
# One awk that stops at the first row, not `lang_registered | grep -qx`: an
# awk, a sort and a grep on every dispatched write (CR-418).
config_lang_enabled() {
    local language="$1"
    [[ -z "$language" ]] && return 1
    _lang_registry_ready || return 1
    awk -F'\t' -v lang="$language" '$1 == lang { found = 1; exit } END { exit !found }' \
        "$_LANG_REGISTRY_FILE" 2>/dev/null
}

# Validator functions are discovered by prefix rather than declared a second
# time in the manifest. A pack shipping pack_validate_php, _php_layers,
# _php_persistence and _php_security gets all four called, and a manifest that
# drifts from its scripts is not possible because there is nothing to drift.
_lang_validator_functions() {
    local language="$1"
    declare -F 2>/dev/null \
        | awk '{ print $3 }' \
        | grep -E "^pack_validate_${language}(_[a-z_]+)?$" \
        | sort
}

# pack_dispatch_file <path> - run every validator the loaded packs provide for
# this file's language. Returns 0 when no pack claims the file.
pack_dispatch_file() {
    local file="$1"
    local language
    language=$(lang_for_file "$file")
    [[ -z "$language" ]] && return 0
    config_lang_enabled "$language" || return 0

    local validator
    while IFS= read -r validator; do
        [[ -z "$validator" ]] && continue
        "$validator" "$file"
    done <<< "$(_lang_validator_functions "$language")"
    return 0
}

