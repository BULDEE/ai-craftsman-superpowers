# HTML sinks fed by a value the code did not write as a literal, for
# security-validator.sh (SEC004). Input: `<line>:<code>` lines. Prints the
# first offending line. A name bound on a line that calls DOMPurify.sanitize
# is sanitized too: `const clean = DOMPurify.sanitize(html)` then
# `__html: clean`, or a one-line wrapper `const safe = (h) =>
# DOMPurify.sanitize(h)` then `__html: safe(html)` (CR-373).
function sanitized_name(v,    name) {
    sub(/^[[:space:]]+/, "", v)
    if (!match(v, /^[A-Za-z_$][A-Za-z0-9_$]*/)) return 0
    name = substr(v, RSTART, RLENGTH)
    return (name in clean)
}
function unsafe(v, markup_only) {
    if (v ~ /DOMPurify\.sanitize[[:space:]]*\(/) return 0
    if (v ~ /\$\{/) return 1
    if (v ~ /["'`][[:space:]]*\+|\+[[:space:]]*["'`]/) return 1
    if (sanitized_name(v)) return 0
    if (!markup_only) return 0
    sub(/^[[:space:]]+/, "", v)
    return !(v == "" || v ~ /^[)"'`]/)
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
}