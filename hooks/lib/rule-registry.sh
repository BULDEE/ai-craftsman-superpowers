#!/usr/bin/env bash
# =============================================================================
# Rule Registry - rule ids, wording and default severity, owned by the packs.
#
# ci/doctrine-export.sh held every id, group and sentence, and rules-engine.sh
# held the advisory defaults. A pack shipping DART001 had nowhere to declare any
# of it, so "the engine holds no list" was true of dispatch and false of
# doctrine.
#
# Same shape as lang-registry.sh: manifests compiled into one TSV, cached on
# disk, invalidated by mtime, queried with awk so bash 3.2 can read it.
#
# Usage:
#   rule_registry_init <core.yml> [<pack.yml> ...]
#   rule_text RULE           → the sentence, empty when unknown
#   rule_group RULE          → the doctrine section it belongs to
#   rule_default_severity R  → block|warn|ignore, empty when unknown
#   rule_owner RULE          → pack name, or "core"
#   rule_technique RULE      → the technique that fixes it, empty when none
#   rule_technique_source R  → the knowledge file it comes from
#   rule_technique_line RULE → "Technique for RULE: ... (source: ...)", or nothing
#   rule_groups              → group names, in doctrine order
#   rules_in_group NAME      → rule ids of that group, declaration order
# =============================================================================

source "$(cd "${BASH_SOURCE[0]%/*}" && pwd)/session-files.sh"

_RULE_REGISTRY_FILE=""

_rule_registry_builder() {
    printf '%s' "$(cd "${BASH_SOURCE[0]%/*}" && pwd)/rule_registry.py"
}

_rule_registry_is_stale() {
    local cache="$1"
    shift
    [[ ! -f "$cache" ]] && return 0
    # The compiler is an input too: a column added to the TSV is invisible
    # to a cache built by the previous compiler, and every manifest is older.
    [[ "$(_rule_registry_builder)" -nt "$cache" ]] && return 0
    local manifest
    for manifest in "$@"; do
        [[ -f "$manifest" && "$manifest" -nt "$cache" ]] && return 0
    done
    return 1
}

_rule_registry_compile() {
    local cache="$1"
    shift
    if command -v python3 >/dev/null 2>&1; then
        python3 "$(_rule_registry_builder)" "$@" > "${cache}.tmp" 2>/dev/null
        mv -f "${cache}.tmp" "$cache" 2>/dev/null || rm -f "${cache}.tmp"
        return 0
    fi
    # No python3 means no doctrine at all. Saying so once beats exporting an
    # empty rule set that reads as "nothing is enforced".
    echo "craftsman: python3 not found, no rule was registered" >&2
    : > "$cache"
}

rule_registry_init() {
    [[ $# -eq 0 ]] && { _RULE_REGISTRY_FILE=""; return 0; }

    local cache_dir key cache
    cache_dir=$(session_cache_dir)
    [[ -n "$cache_dir" ]] || { _RULE_REGISTRY_FILE=""; return 0; }
    mkdir -p "$cache_dir" 2>/dev/null || true
    key=$(printf '%s\n' "$@" | cksum | tr -d ' \t' | cut -c1-16)
    cache="${cache_dir}/rule-registry-${key}.tsv"

    if _rule_registry_is_stale "$cache" "$@"; then
        _rule_registry_compile "$cache" "$@"
    fi

    _RULE_REGISTRY_FILE="$cache"
    export CRAFTSMAN_RULE_REGISTRY="$cache"
    return 0
}

# Build from what is on disk when no caller has initialised the registry.
#
# rules-engine.sh is sourced on its own by the export path, by tests and by any
# tool that only wants a severity. Depending on someone else having called
# pack_loader_init first would make rules_severity answer "block" for a rule its
# owner declared advisory, which is a silent behaviour change rather than a
# visible failure.
_rule_registry_autoinit() {
    local root sources=()
    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    [[ -f "$root/rules/core.yml" ]] && sources+=("$root/rules/core.yml")
    local manifest
    for manifest in "$root"/packs/*/pack.yml; do
        [[ -f "$manifest" ]] && sources+=("$manifest")
    done
    # External packs own rules too, and they are declared in the machine
    # owner's global config rather than found on disk under packs/.
    if type config_external_packs &>/dev/null 2>&1; then
        local ext_path
        while IFS= read -r ext_path; do
            [[ -z "$ext_path" ]] && continue
            [[ -f "$ext_path/pack.yml" ]] && sources+=("$ext_path/pack.yml")
        done <<< "$(config_external_packs 2>/dev/null)"
    fi
    [[ ${#sources[@]} -eq 0 ]] && return 1
    rule_registry_init "${sources[@]}"
}

_rule_registry_ready() {
    if [[ -z "$_RULE_REGISTRY_FILE" ]]; then
        _rule_registry_autoinit >/dev/null 2>&1 || return 1
    fi
    [[ -n "$_RULE_REGISTRY_FILE" && -f "$_RULE_REGISTRY_FILE" ]]
}

_rule_field() {
    local rule="$1" column="$2"
    _rule_registry_ready || return 0
    awk -F'\t' -v want="$rule" -v col="$column" \
        '$1 == want { print $col; exit }' "$_RULE_REGISTRY_FILE" 2>/dev/null
}

rule_group()            { _rule_field "$1" 2; }
rule_default_severity() { _rule_field "$1" 3; }
rule_owner()            { _rule_field "$1" 4; }
rule_text()             { _rule_field "$1" 5; }
# The manifest said no marker may silence this rule (`never_ignorable: true`).
rule_never_ignorable()  { [[ "$(_rule_field "$1" 6)" == "yes" ]]; }
# The manifest said a test file demotes this rule to warn (`relaxed_in_tests:
# true`): a 300-line fixture or a credential in a fixture is a fixture.
rule_relaxed_in_tests() { [[ "$(_rule_field "$1" 7)" == "yes" ]]; }
# The manifest said this rule can disappear without a fix (`no_outcome: true`):
# a throttle, an analyser that did not run. No correction is recorded for it.
rule_no_outcome()       { [[ "$(_rule_field "$1" 8)" == "yes" ]]; }
# The technique that fixes the rule and the knowledge file it comes from
# (`technique`, `technique_source`), empty when the manifest declares none.
rule_technique()        { _rule_field "$1" 9; }
rule_technique_source() { _rule_field "$1" 10; }
# The line a hook message carries the first time the rule fires in a session,
# nothing for a rule without a technique (CR-436).
rule_technique_line() {
    _rule_registry_ready || return 0
    awk -F'\t' -v want="$1" '$1 == want && $9 != "" {
        printf "Technique for %s: %s (source: %s)\n", $1, $9, $10; exit
    }' "$_RULE_REGISTRY_FILE" 2>/dev/null
}
# A rule the registry knows. An id it does not know (a Level 2 analyser, a rule
# a project wrote) has no declared way to vanish, so it gets no outcome.
rule_is_registered()    { [[ -n "$(_rule_field "$1" 4)" ]]; }

# How the rules named in a findings text ("RULE: message" per line) may be
# silenced, as the manifest says: the marker is offered only to the rules that
# honour it. A refusal that offered it to SEC001 sent the agent to a way out the
# gate then refused (CR-230).
rule_marker_advice() {
    local rule open="" closed=""
    for rule in $(printf '%s\n' "$1" | awk -F: '$1 ~ /^[A-Z][A-Z0-9-]*[0-9]$/ { print $1 }' | sort -u); do
        if rule_never_ignorable "$rule"; then
            closed="${closed}, ${rule}"
            continue
        fi
        open="${open}, ${rule}"
    done
    [[ -n "$open" ]] && printf 'Or silence one case of %s: // craftsman-ignore: <RULE_ID> (wrong: why the rule is wrong here) or (debt: why the code stays, until: what retires it)\n' "${open#, }"
    [[ -n "$closed" ]] && printf 'No marker silences %s: fix the code.\n' "${closed#, }"
    return 0
}

# Every registered rule id. Callers that need to walk the doctrine should use
# this rather than reading the TSV, which also carries the group marker rows and
# is only built once _rule_registry_ready has run.
rule_ids() {
    _rule_registry_ready || return 0
    awk -F'\t' '$1 != "__group__" { print $1 }' "$_RULE_REGISTRY_FILE" 2>/dev/null
}

rule_groups() {
    _rule_registry_ready || return 0
    awk -F'\t' '$1 == "__group__" { print $2 "\t" $5 }' "$_RULE_REGISTRY_FILE" \
        2>/dev/null | sort -n | cut -f2
}

rules_in_group() {
    local group="$1"
    _rule_registry_ready || return 0
    awk -F'\t' -v want="$group" \
        '$1 != "__group__" && $2 == want { print $1 }' \
        "$_RULE_REGISTRY_FILE" 2>/dev/null
}
