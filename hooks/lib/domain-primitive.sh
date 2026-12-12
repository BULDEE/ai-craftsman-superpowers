#!/usr/bin/env bash
# =============================================================================
# domain-primitive.sh: PRIM001, a domain write adds a bare primitive where
# the domain already types its primitives (CR-435)
# An agent extends an entity with a bare `number` beside the branded `Sku` it
# can see, and the domain's own convention erodes one field at a time. The
# patterns are the pack's `domain_type_patterns` and `scalar_member_patterns`;
# the new members, the spans and the domain's types are
# hooks/lib/domain_primitive.py. The `domain` segment counts only in the path
# relative to the repository root, found by walking up to a `.git` with
# parameter expansion and `[[ -e ]]` alone; a file in no repository is not
# judged. A file with no `domain` segment, or a test, pays one glob and one
# regex match, never a fork: that is the floor tests/perf/test-hook-latency.sh
# measures. The severity is the rules engine's: core.yml declares it warn.
# =============================================================================

_DOMAIN_PRIMITIVE_PY="${BASH_SOURCE[0]%/*}/domain_primitive.py"

# _domain_primitive_in_repository_domain <absolute file>: true when the path
# relative to its repository root holds a `domain` segment. No fork.
_domain_primitive_in_repository_domain() {
    local file="$1" dir="${1%/*}"
    while [[ -n "$dir" ]]; do
        if [[ -e "$dir/.git" ]]; then
            [[ "/${file#"$dir"/}" == */[Dd][Oo][Mm][Aa][Ii][Nn]/* ]]
            return
        fi
        dir="${dir%/*}"
    done
    return 1
}

# domain_primitive_check <file> <payload> <language>
domain_primitive_check() {
    local file="$1" payload="$2" language="$3" found line member scalar type where
    [[ -n "$language" && -f "$file" ]] || return 0
    [[ "$file" == /* ]] || file="$PWD/$file"
    [[ "$file" == */[Dd][Oo][Mm][Aa][Ii][Nn]/* ]] || return 0
    _domain_primitive_in_repository_domain "$file" || return 0
    _rules_is_test_path "$file" && return 0
    [[ -n "$(lang_capability "$language" domain_type_patterns)" ]] || return 0
    found=$(printf '%s' "$payload" | python3 "$_DOMAIN_PRIMITIVE_PY" check "$file" 2>/dev/null) || return 0
    while IFS=$'\t' read -r line member scalar type where; do
        [[ -n "$member" ]] || continue
        add_warning "PRIM001" "$member (line $line) is a bare $scalar in a domain that types its primitives ($type at $where) - give it a type of its own, or say why it stays bare"
    done <<< "$found"
}
