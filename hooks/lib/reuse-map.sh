#!/usr/bin/env bash
# =============================================================================
# reuse-map.sh: REUSE001, a write declares a function the project already
# holds (CR-358)
# An agent that cannot see a helper writes it again under a near name. The
# patterns are the pack's `symbol_patterns`; the map and the comparison are
# hooks/lib/reuse_map.py. A write that declares no function pays one awk (the
# capability lookup) and one grep, never a Python start: that is the floor
# tests/perf/test-hook-latency.sh measures. The severity is the rules
# engine's: core.yml declares it warn.
# =============================================================================
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)

_REUSE_MAP_PY="$(dirname "${BASH_SOURCE[0]}")/reuse_map.py"

# reuse_map_check <file> <language>
reuse_map_check() {
    local file="$1" language="$2" patterns pattern found line name existing where
    local grep_args=()
    [[ -n "$language" && -f "$file" ]] || return 0
    patterns=$(lang_capability "$language" symbol_patterns)
    [[ -n "$patterns" ]] || return 0
    while IFS= read -r pattern; do
        [[ -n "$pattern" ]] && grep_args+=(-e "${pattern//\\t/$'\t'}")
    done <<< "$patterns"
    grep -qE "${grep_args[@]}" -- "$file" 2>/dev/null || return 0
    found=$(python3 "$_REUSE_MAP_PY" check "$file" 2>/dev/null) || return 0
    while IFS=$'\t' read -r line name existing where; do
        [[ -n "$name" ]] || continue
        add_warning "REUSE001" "$name (line $line) duplicates $existing at $where - reuse it, or rename it if it does something else"
    done <<< "$found"
}
