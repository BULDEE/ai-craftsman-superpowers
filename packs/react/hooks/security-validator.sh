#!/usr/bin/env bash
# =============================================================================
# TypeScript Security Validator - React Pack
# Provides pack_validate_typescript_security() for the pack-loader pipeline.
#
# Rules:
#   SEC001 - hardcoded secret (api key, token, password) shipped in the bundle
#   SEC002 - data executed as code (eval, new Function)
#   SEC003 - SQL assembled by template literal or concatenation instead of binding
# Requires: add_violation(), line_has_ignore(), secret_hits()
#   The orchestrator provides the first two (post-write-check.sh,
#   craftsman-ci.sh); secret_hits and the credential shapes come from
#   hooks/lib/secret-patterns.sh, sourced by pack-loader.sh.
#
# NOTE: This file is source'd by pack-loader, NOT executed directly.
#   Do NOT add set -euo pipefail - it would affect the sourcing script.
#
# Design bias: silence over noise. UI copy says "Delete", "Update" and "token"
# all day long, so each rule needs a real code shape, not a keyword. Safe
# counter-examples live in tests/packs/test-security.sh.
# =============================================================================

# SQL statement shape, never a bare keyword (`Delete ${name}?` is a label)
_SECURITY_TS_SQL='(SELECT[[:space:]]+[^;]+[[:space:]]+FROM[[:space:]]|INSERT[[:space:]]+INTO[[:space:]]|UPDATE[[:space:]]+[^;]+[[:space:]]+SET[[:space:]]|DELETE[[:space:]]+FROM[[:space:]])'

# A database sink on the same line: a SQL string on its own injects nothing
_SECURITY_TS_SINK='(query|execute|exec|prepare|raw|unsafe)[A-Za-z]*[[:space:]]*\('

# Credentials resolved at runtime (build env, edge runtime, server config)
_SECURITY_TS_RUNTIME='(process\.env|import\.meta\.env|Deno\.env|useRuntimeConfig|getServerSideProps)'

# Numbered source lines minus comment-only lines: a warning about eval is not eval
_security_ts_code_lines() {
    grep -n '' "$1" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*(//|#|\*|/\*)'
}

_security_ts_report() {
    local rule="$1" hit="$2" message="$3"
    [[ -z "$hit" ]] && return 0
    line_has_ignore "${hit#*:}" "$rule" && return 0
    add_violation "$rule" "$message (line ${hit%%:*})"
}

_security_ts_check_secrets() {
    local hit
    hit=$(_security_ts_code_lines "$1" | secret_hits "$_SECURITY_TS_RUNTIME" | head -1)
    _security_ts_report "SEC001" "$hit" \
        "Hardcoded secret - anything in the bundle is public; read it from the environment on the server and rotate the leaked value"
}

_security_ts_check_eval() {
    local direct="(^|[^->.\$[:alnum:]_\"'\`])"
    local hit
    hit=$(_security_ts_code_lines "$1" | grep -E \
        "${direct}eval[[:space:]]*\(|new[[:space:]]+Function[[:space:]]*\(|${direct}Function[[:space:]]*\([^)]*\)[[:space:]]*\(" \
        | head -1)
    _security_ts_report "SEC002" "$hit" \
        "Data executed as code - never eval or build a Function from values you did not author"
}

_security_ts_check_sql_injection() {
    local file="$1"
    local hit
    hit=$(_security_ts_code_lines "$file" | grep -Ei \
        "${_SECURITY_TS_SINK}[[:space:]]*\`[^\`]*${_SECURITY_TS_SQL}[^\`]*\\\$\{" | head -1)
    [[ -z "$hit" ]] && hit=$(_security_ts_code_lines "$file" | grep -Ei \
        "${_SECURITY_TS_SINK}.*${_SECURITY_TS_SQL}.*[\"'\`][[:space:]]*\+[[:space:]]*[A-Za-z_\$]" | head -1)
    _security_ts_report "SEC003" "$hit" \
        "SQL built by interpolation or concatenation - use a parameterized query"
}

# An HTML sink fed by a value the code did not write as a literal. Interpolation
# and concatenation are always flagged; a bare identifier is flagged where the
# sink only takes markup (innerHTML, outerHTML, document.write,
# insertAdjacentHTML, jQuery .html, dangerouslySetInnerHTML), not where jQuery
# also accepts a DOM node (.append, .prepend, .before, .after, .replaceWith).
_security_ts_check_html_sink() {
    local hit
    grep -qE 'HTML|document\.write|\.(html|append|prepend|before|after|replaceWith)[[:space:]]*\(' "$1" 2>/dev/null || return 0
    # A name bound on a line that calls DOMPurify.sanitize is sanitized too:
    # `const clean = DOMPurify.sanitize(html)` then `__html: clean`, or a
    # one-line wrapper `const safe = (h) => DOMPurify.sanitize(h)` then
    # `__html: safe(html)`. Only the inline call was recognized, so the usual
    # React form was refused as an unescaped sink (CR-373).
    hit=$(_security_ts_code_lines "$1" | awk '
        function sanitized_name(v,    name) {
            sub(/^[[:space:]]+/, "", v)
            if (!match(v, /^[A-Za-z_$][A-Za-z0-9_$]*/)) return 0
            name = substr(v, RSTART, RLENGTH)
            return (name in clean)
        }
        function unsafe(v, markup_only) {
            if (v ~ /DOMPurify\.sanitize[[:space:]]*\(/) return 0
            if (v ~ /\$\{/) return 1
            if (v ~ /["'\''`][[:space:]]*\+|\+[[:space:]]*["'\''`]/) return 1
            if (sanitized_name(v)) return 0
            if (!markup_only) return 0
            sub(/^[[:space:]]+/, "", v)
            return !(v == "" || v ~ /^[)"'\''`]/)
        }
        function flag(pattern, markup_only) {
            if (!match(code, pattern)) return 0
            if (unsafe(substr(code, RSTART + RLENGTH), markup_only)) { print line_now; exit }
            return 1
        }
        {
            lines[++count] = $0
            if ($0 ~ /DOMPurify\.sanitize[[:space:]]*\(/ && match($0, /(const|let|var|function)[[:space:]]+[A-Za-z_$][A-Za-z0-9_$]*/)) {
                bound = substr($0, RSTART, RLENGTH); sub(/^(const|let|var|function)[[:space:]]+/, "", bound)
                clean[bound] = 1
            }
        }
        END { for (index_ = 1; index_ <= count; index_++) judge(lines[index_]) }
        function judge(line) {
            line_now = line; code = line; sub(/^[0-9]+:/, "", code)
            if (flag("\\.(inner|outer)HTML[[:space:]]*\\+?=[[:space:]]*", 1)) return
            if (flag("document\\.write(ln)?[[:space:]]*\\([[:space:]]*", 1)) return
            if (flag("insertAdjacentHTML[[:space:]]*\\([^,]*,[[:space:]]*", 1)) return
            if (flag("dangerouslySetInnerHTML[[:space:]]*=[[:space:]]*\\{\\{[[:space:]]*__html[[:space:]]*:[[:space:]]*", 1)) return
            if (flag("\\.html[[:space:]]*\\([[:space:]]*", 1)) return
            flag("\\.(append|prepend|before|after|replaceWith)[[:space:]]*\\([[:space:]]*", 0)
        }')
    _security_ts_report "SEC004" "$hit" \
        "HTML sink fed by an unescaped value - render it as text (textContent, .text()) or sanitize it first"
}

pack_validate_typescript_security() {
    local file="$1"
    _security_ts_check_secrets "$file"
    _security_ts_check_eval "$file"
    _security_ts_check_sql_injection "$file"
    _security_ts_check_html_sink "$file"
}

# The same bodies as TypeScript: a key in a .js file ships in the bundle just
# the same (CR-257 reverses the CR-231 exclusion of SEC001).
pack_validate_javascript_security() {
    local file="$1"
    _security_ts_check_secrets "$file"
    _security_ts_check_eval "$file"
    _security_ts_check_sql_injection "$file"
    _security_ts_check_html_sink "$file"
}
