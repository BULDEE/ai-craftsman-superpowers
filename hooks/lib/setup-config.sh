#!/usr/bin/env bash
# =============================================================================
# craftsman-helper setup-config: the .craft-config.yml /craftsman:setup writes
#
# The default flow used to derive `strictness` from a table a model read, and
# mapped "it already exists" plus "it is going to production" to `moderate`,
# written before Step D took the mark. That explicit line outranked the
# `strict` the mark buys back (CR-445). A decision that opens or closes the
# front door of the gate cannot depend on a model following prose, so the four
# answers come here and the file comes out.
#
# Strictness is judged as it will be once Step D has taken the mark, so a first
# setup and a re-run on a marked repository print the same file. A file that
# would lower the gate loses its `strictness` line, with a notice on stderr,
# until the user agrees and the skill re-runs with --accept-lower.
#
# Helper, not a hook: exit 0 on success, 2 on bad usage. Runs from the project
# root ($PWD). Bash 3.2.
# =============================================================================
set -uo pipefail

SETUP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./config.sh
source "$SETUP_LIB_DIR/config.sh"
# shellcheck source=./lang-registry.sh
source "$SETUP_LIB_DIR/lang-registry.sh"

SETUP_USAGE='Usage: craftsman-helper setup-config --project <existing|new> --stage <prototype|production> --team <solo|several> --guidance <explain|short> [--accept-lower] (--project and --team are checked and change no line: once marked the default ignores the age of the repository, and the team answer decides a CI proposal)'

setup_usage() {
    echo "$SETUP_USAGE" >&2
    exit 2
}

# setup_check <value> <allowed...>: usage error unless value is one of allowed.
setup_check() {
    local value="$1" allowed
    shift
    for allowed in "$@"; do
        [[ "$value" == "$allowed" ]] && return 0
    done
    setup_usage
}

# setup_parse <args...>: fills the caller's PROJECT, STAGE, TEAM, GUIDANCE and
# ACCEPT_LOWER, or stops on a usage error.
setup_parse() {
    while [[ $# -gt 0 ]]; do
        local flag="$1"
        case "$flag" in
            --project) [[ $# -ge 2 ]] || setup_usage; PROJECT="$2"; shift 2 ;;
            --stage) [[ $# -ge 2 ]] || setup_usage; STAGE="$2"; shift 2 ;;
            --team) [[ $# -ge 2 ]] || setup_usage; TEAM="$2"; shift 2 ;;
            --guidance) [[ $# -ge 2 ]] || setup_usage; GUIDANCE="$2"; shift 2 ;;
            --accept-lower) ACCEPT_LOWER=true; shift ;;
            *) setup_usage ;;
        esac
    done
    setup_check "$PROJECT" existing new
    setup_check "$STAGE" prototype production
    setup_check "$TEAM" solo several
    setup_check "$GUIDANCE" explain short
}

# setup_stack: the stack word for $PWD. A stack names a pack, so the packs whose
# entry markers are here decide (lang_project_packs), kept to the words the
# schema allows: none is `other`, one is itself, several is `fullstack`.
setup_stack() {
    local allowed pack found="" count=0
    allowed=$(jq -r '.properties.stack.enum[]' "$SETUP_LIB_DIR/../../schemas/craft-config.schema.json")
    while IFS= read -r pack; do
        printf '%s\n' "$allowed" | grep -qx -- "$pack" || continue
        found="$pack"
        count=$((count + 1))
    done <<< "$(lang_project_packs "$PWD")"
    [[ $count -eq 0 ]] && found=other
    [[ $count -gt 1 ]] && found=fullstack
    echo "$found"
}

# setup_rank <strictness>: relaxed < moderate < strict, -1 for anything else.
setup_rank() {
    case "$1" in
        relaxed) echo 0 ;;
        moderate) echo 1 ;;
        strict) echo 2 ;;
        *) echo -1 ;;
    esac
}

# setup_strictness_line: the `strictness:` line to print, possibly none.
setup_strictness_line() {
    local before derived requested
    before=$(config_strictness)
    derived=$(config_default_strictness_once_marked "$PWD")
    requested="$derived"
    [[ "$STAGE" == prototype ]] && requested=moderate
    [[ "$requested" == "$derived" ]] && return 0
    if [[ $(setup_rank "$requested") -lt $(setup_rank "$before") || $(setup_rank "$requested") -lt $(setup_rank "$derived") ]] \
        && [[ "$ACCEPT_LOWER" != true ]]; then
        echo "lowers strictness: effective before setup ${before}, derived default once marked ${derived}, requested ${requested}" >&2
        return 0
    fi
    echo "strictness: ${requested}"
}

setup_config_main() {
    local PROJECT="" STAGE="" TEAM="" GUIDANCE="" ACCEPT_LOWER=false
    local guided=false strictness_line
    setup_parse "$@"
    [[ "$GUIDANCE" == explain ]] && guided=true
    strictness_line=$(setup_strictness_line)
    echo "v: 4"
    echo "stack: $(setup_stack)"
    [[ -n "$strictness_line" ]] && echo "$strictness_line"
    echo "guided: ${guided}"
    exit 0
}

setup_config_main "$@"
