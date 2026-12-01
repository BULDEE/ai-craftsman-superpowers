#!/usr/bin/env bash
# =============================================================================
# PHP Layer Validator - Symfony Pack
# Provides pack_validate_php_layers() for DDD layer enforcement.
#
# Rules: LAYER001, LAYER002, LAYER003, LAYER005
# Requires: add_violation()
#   These are provided by the orchestrator (post-write-check.sh) before sourcing.
# =============================================================================

# "App" is only the Symfony skeleton's default root namespace. Hardcoding it
# meant every project that renamed its root, and every package in a monorepo,
# passed all three layer rules by construction. The root now comes from
# composer.json (see php-namespace.sh); "App" remains the fallback
# when there is no composer.json to read.
# shellcheck source=./php-namespace.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/php-namespace.sh"

_layer_ns_regex() {
    php_namespace_root_regex "$1"
}

# In this layer, is the file part of $layer? Path or declared namespace.
_layer_is() {
    local file="$1" ns="$2" layer="$3"
    [[ "$file" == *"/${layer}/"* ]] && return 0
    grep -qE "namespace\s+${ns}\\\\${layer}" "$file" 2>/dev/null
}

# A reference to $layer anywhere under the root: `use` (plain, grouped or
# aliased) or a fully qualified name written inline, and inside a bounded
# context as much as at the root (`App\Billing\Infrastructure`). The import
# regex read `use App\<Layer>` only, so both escaped (CR-343, known-bad canary).
# A line that is a comment imports nothing: `// use App\Billing\Infrastructure\X;`
# left in a Domain class blocked the write as a layer breach (CR-373).
_layer_imports() {
    local file="$1" ns="$2" layer="$3"
    grep -vE '^[[:space:]]*(//|#|\*|/\*)' "$file" 2>/dev/null \
        | grep -qE "(use[[:space:]]+|\\\\)(${ns})\\\\([A-Za-z0-9_]+\\\\)*${layer}([\\\\;{[:space:]]|\$)"
}

_layer_check() { # $1 file, $2 ns, $3 importing layer, $4 imported layer, $5 rule, $6 message
    _layer_is "$1" "$2" "$3" && _layer_imports "$1" "$2" "$4" && add_violation "$5" "$6"
    return 0
}

pack_validate_php_layers() {
    local file="$1"
    local ns
    ns=$(_layer_ns_regex "$file")
    _layer_check "$file" "$ns" Domain Infrastructure LAYER001 "Domain imports Infrastructure - DDD layer violation"
    _layer_check "$file" "$ns" Domain Presentation LAYER002 "Domain imports Presentation - DDD layer violation"
    _layer_check "$file" "$ns" Application Presentation LAYER003 "Application imports Presentation - DDD layer violation"
    # Advisory by default (rules/core.yml): Clean Architecture keeps
    # Infrastructure behind a port, but a project without ports yet would be
    # refused on every legacy edit. `LAYER005: block` enforces it.
    _layer_check "$file" "$ns" Application Infrastructure LAYER005 "Application imports Infrastructure - depend on a port instead"
}
