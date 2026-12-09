#!/usr/bin/env bash
# =============================================================================
# PHP Regex Validator - Symfony Pack
# Provides pack_validate_php() for the pack-loader pipeline.
#
# Rules: PHP001-005 (regex) + NEST001/LOC001/GOD001/PARAM001
#   (brace-aware, via structural_check_file) + CTRL001 (controller logic leak).
# Requires: add_violation(), add_warning(), line_has_ignore(), metrics_record_violation()
#   These are provided by the orchestrator (post-write-check.sh) before sourcing.
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)
# =============================================================================

_check_php001() {
    local file="$1"
    if ! grep -q "declare(strict_types=1)" "$file" 2>/dev/null; then
        add_violation "PHP001" "Missing declare(strict_types=1)"
    fi
}

_PHP_LEXICAL_CHECKS="$(cd "${BASH_SOURCE[0]%/*}" && pwd)/php_lexical_checks.py"

# PHP002 and PHP004 read one lexer run per file: two python3 starts cost the
# post-write hook ~95 ms and crossed its latency ceiling (CR-373).
_PHP_LEXICAL_FILE=""
_PHP_LEXICAL_OUT=""
# Called in the validator's own shell, never inside $(...) or <(...): a
# subshell would fill a cache its caller never sees.
_php_lexical_load() { # <file>
    [[ "$_PHP_LEXICAL_FILE" == "$1" ]] && return 0
    _PHP_LEXICAL_OUT=$(python3 "$_PHP_LEXICAL_CHECKS" all "$1" 2>/dev/null)
    _PHP_LEXICAL_FILE="$1"
}

# _php_lexical_emit <rule> <emitter>: every "<rule>|<message>" line of the
# lexer's output, passed to add_violation or add_warning. Read in this shell:
# a `printf | sed` per rule was a subshell and a sed start each, three per
# clean write, for an answer the lexer had already given (CR-418). Walked by
# parameter expansion, as pack-loader.sh walks its answers: a here-string is
# a temporary file in bash 3.2.
_php_lexical_emit() {
    local rest=$'\n'"$_PHP_LEXICAL_OUT" needle=$'\n'"$1|" message
    while [[ "$rest" == *"$needle"* ]]; do
        rest="${rest#*"$needle"}"
        message="${rest%%$'\n'*}"
        rest="${rest#"$message"}"
        [[ -n "$message" ]] && "$2" "$1" "$message"
    done
    return 0
}

# Each named class is judged on its own modifiers and Doctrine attributes.
# Comments, strings, ::class and anonymous classes are excluded lexically.
_check_php002() {
    _php_lexical_load "$1"
    _php_lexical_emit "PHP002" add_violation
}

_check_php003() {
    local file="$1"
    local line
    # One grep per file, not one per line: spawning grep for each of a
    # 2000-line file's lines cost 5 s on every Write or Edit of that file.
    while IFS= read -r line; do
        if ! line_has_ignore "$line" "no-setter"; then
            add_violation "PHP003" "Public setter found - use behavioral methods"
        else
            metrics_record_violation "PHP003" "$FILE_PATTERN" "critical" 0 1 2>/dev/null || true
        fi
    done < <(grep -E "public function set[A-Z]" "$file" 2>/dev/null)
}

_check_php004() {
    _php_lexical_load "$1"
    _php_lexical_emit "PHP004" add_violation
}

_check_php005() {
    _php_lexical_load "$1"
    _php_lexical_emit "PHP005" add_warning
}

# A controller by its path, tested in this shell rather than by `echo | grep`.
_PHP_CONTROLLER_PATH='Controller\.php$|/Controller/'

# NEST001/LOC001/GOD001/PARAM001 (brace-aware) + CTRL001 (controller logic leak)
_check_php_structure() {
    local file="$1"

    if declare -F structural_check_file >/dev/null 2>&1; then
        structural_check_file "$file"
    fi

    [[ "$file" =~ $_PHP_CONTROLLER_PATH ]] \
        || grep -qE "extends AbstractController" "$file" 2>/dev/null \
        || return 0
    # Alternation starts with a non-dash token so grep/ugrep never reads the
    # leading "->" as an option flag.
    if grep -qE "EntityManagerInterface|->persist\(|->flush\(|->getRepository\(" "$file" 2>/dev/null; then
        add_violation "CTRL001" "Controller performs persistence/EM work - move it into an Application UseCase"
    fi
}

pack_validate_php() {
    local file="$1"
    _check_php001 "$file"
    _PHP_LEXICAL_FILE=""   # a new pass reads the file again: an auto-fix may have changed it
    _check_php002 "$file"
    _check_php003 "$file"
    _check_php004 "$file"
    _check_php005 "$file"
    _check_php_structure "$file"
}
