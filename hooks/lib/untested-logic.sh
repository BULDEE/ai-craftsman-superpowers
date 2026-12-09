#!/usr/bin/env bash
# =============================================================================
# untested-logic.sh: TEST001, new logic written while no test was touched
# (CR-350, ponytail gap CG-6)
# Logic with no test that fails when it breaks is the commonest silent
# regression, and a prompt line asking for tests decays. The check is
# deterministic: the write added branch points (an Edit's new_string holds
# more than its old_string, a Write's content holds any), the file is a
# source the registry knows and not a test, and no test file was written in
# this session. Once per file per session, and the severity is the rules
# engine's: core.yml declares it warn, so a refactor under existing coverage
# is told, never refused.
# =============================================================================
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)

# Branch points the write added: an Edit against what it replaced, a
# MultiEdit summed, a Write against nothing. A payload with no text (a Codex
# patch rewritten to a Write) adds no evidence and is not judged.
_untested_branches_added() { # <payload>
    local added
    added=$(printf '%s' "$1" | jq -r '
        def count: [scan("\\b(if|elif|elsif|elseif|for|foreach|while|switch|case|catch|match|when)\\b")] | length;
        .tool_input as $in
        | if ($in.edits | type) == "array" then [$in.edits[] | ((.new_string // "") | count) - ((.old_string // "") | count)] | add
          elif $in.new_string != null then (($in.new_string | count) - (($in.old_string // "") | count))
          elif $in.content != null then ($in.content | count)
          else 0 end' 2>/dev/null)
    printf '%s' "${added:-0}"
}

_untested_test_touched() { # <writes file>
    local written
    [[ -s "$1" ]] || return 1
    while IFS= read -r written; do
        [[ -n "$written" ]] && _rules_is_test_path "$written" && return 0
    done < "$1"
    return 1
}

# untested_logic_check <file> <payload> <language>
untested_logic_check() {
    local file="$1" payload="$2" language="$3" warned writes
    [[ -n "$language" && -n "$SESSION_STATE" ]] || return 0
    warned=$(session_file untested-logic-warned)
    [[ -n "$warned" ]] || return 0
    grep -qxF "$file" "$warned" 2>/dev/null && return 0
    (( $(_untested_branches_added "$payload") > 0 )) || return 0
    writes=$(session_file session-writes)
    _untested_test_touched "$writes" && return 0
    printf '%s\n' "$file" >> "$warned" 2>/dev/null || true
    add_warning "TEST001" "new logic and no test touched this session - write the test that fails when it breaks, or say why none is needed"
}
