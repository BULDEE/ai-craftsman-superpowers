#!/usr/bin/env bash
# =============================================================================
# craftsman-helper conventions practices [--json] [--report FILE | paths...]
# (CR-438)
#
# Which rules this project already follows, measured through the gate's own
# scan, and the rule set it could be held to. One scan, `craftsman-ci --format
# json`, with the same validators, severities and prune list the gate uses: the
# engine gets no list of languages or rules of its own. practices.py folds the
# report against the rule registry and the language registry.
#
# `--report FILE` folds the report `craftsman-ci baseline --report FILE` kept
# and runs no scan: setup takes the mark and measures from one scan.
#
# It writes nothing under the working directory, not even the baseline mark:
# its three inputs live in a private temporary directory removed on exit.
# Exit 0 when a measurement was printed, 1 when nothing was measured, 2 on a
# usage error.
# =============================================================================
set -uo pipefail

PRACTICES_LIB="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
PRACTICES_ROOT="$(dirname "$(dirname "$PRACTICES_LIB")")"
source "$PRACTICES_LIB/config.sh"
source "$PRACTICES_LIB/rules-engine.sh"
source "$PRACTICES_LIB/lang-registry.sh"
source "$PRACTICES_LIB/private-temp.sh"
source "$PRACTICES_LIB/exit-actions.sh"

PRACTICES_JSON=""
PRACTICES_PATHS=()
PRACTICES_REPORT=""
PRACTICES_WORK=""

_practices_usage() {
    echo 'Usage: craftsman-helper conventions practices [--json] [--report FILE | paths...]' >&2
    exit 2
}

# A path starting with `-` would reach craftsman-ci as an option, so any one
# but --json and --report is refused before anything is scanned. Paths with
# --report would name a scope the report was not taken on: refused too.
_practices_parse() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --json) PRACTICES_JSON="--json"; shift ;;
            --report)
                [[ $# -ge 2 && -n "$2" ]] || _practices_usage
                PRACTICES_REPORT="$2"; shift 2 ;;
            -*) _practices_usage ;;
            *) PRACTICES_PATHS+=("$1"); shift ;;
        esac
    done
    [[ -n "$PRACTICES_REPORT" && ${#PRACTICES_PATHS[@]} -gt 0 ]] && _practices_usage
    return 0
}

_practices_drop_work() { rm -rf "$PRACTICES_WORK"; }

# `--format json` first, so no path can be read as a craftsman-ci subcommand
# (`baseline` would take the mark). With no path craftsman-ci picks its own
# default roots. Its exit code is the gate's verdict, not this command's.
_practices_scan() { # <report file>
    bash "$PRACTICES_ROOT/ci/craftsman-ci.sh" --format json \
        ${PRACTICES_PATHS[@]+"${PRACTICES_PATHS[@]}"} > "$1" 2>/dev/null || true
}

# <id> <owner> <current severity> <no_outcome yes|no> <text>, the text last:
# it is free text and holds no tab. The severity is the project-level one,
# global file, project file and strictness applied, before any directory.
_practices_rules_tsv() { # <output file>
    local rule no_outcome
    rules_init "$PWD" "$(rules_global_dir)" 2>/dev/null
    while IFS= read -r rule; do
        [[ -z "$rule" ]] && continue
        no_outcome=no
        rule_no_outcome "$rule" && no_outcome=yes
        printf '%s\t%s\t%s\t%s\t%s\n' "$rule" "$(rule_owner "$rule")" \
            "$(rules_severity "$rule")" "$no_outcome" "$(rule_text "$rule")"
    done <<< "$(rule_ids)" > "$1"
}

_practices_languages_tsv() { # <output file>
    local language
    while IFS= read -r language; do
        [[ -z "$language" ]] && continue
        printf '%s\t%s\n' "$language" "$(lang_known_pack_name "$language")"
    done <<< "$(lang_known_registered)" > "$1"
}

practices_main() {
    _practices_parse "$@"
    if ! PRACTICES_WORK=$(private_temp_make craftsman-practices -d); then
        echo 'conventions practices: no writable temporary directory, nothing was measured.' >&2
        exit 1
    fi
    exit_actions_add _practices_drop_work
    if [[ -z "$PRACTICES_REPORT" ]]; then
        PRACTICES_REPORT="$PRACTICES_WORK/report.json"
        _practices_scan "$PRACTICES_REPORT"
    fi
    _practices_rules_tsv "$PRACTICES_WORK/rules.tsv"
    _practices_languages_tsv "$PRACTICES_WORK/languages.tsv"
    python3 "$PRACTICES_LIB/practices.py" "$PRACTICES_REPORT" \
        "$PRACTICES_WORK/rules.tsv" "$PRACTICES_WORK/languages.tsv" ${PRACTICES_JSON:+"$PRACTICES_JSON"}
}

practices_main "$@"
