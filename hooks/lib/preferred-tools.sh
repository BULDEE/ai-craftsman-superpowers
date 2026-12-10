#!/usr/bin/env bash
# =============================================================================
# craftsman-helper preferred-tools: the workshop profile, offered to a project
#
# `/craftsman:setup --global` records the tools a developer likes per stack
# under `preferred_tools:` in ~/.claude/.craft-config.yml, and nothing read
# them (CR-444). Project setup runs this from the project root: it names each
# preferred tool the repository does not declare yet, with the install page
# the pack manifest gives, one `<language>: <tool> -> <install>` line each.
# With --check it names every entry nothing will act on instead: a key no pack
# declares, a tool absent from the catalog.
#
# Nothing is installed (ADR-0019). The profile is the owner's: --check informs
# and exits 0 whatever it prints.
#
# Helper, not a hook: exit 0 on success, 2 on bad usage. Bash 3.2.
# =============================================================================
set -uo pipefail

PREFERRED_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./config.sh
source "$PREFERRED_LIB_DIR/config.sh"

PREFERRED_DETECT="$PREFERRED_LIB_DIR/tooling_detect.py"

# preferred_args: fills PREFER_ARGS with one `--prefer <key>=<tool>` pair per
# tool of the global profile, keys and tools in file order.
preferred_args() {
    PREFER_ARGS=()
    local key tool
    while IFS= read -r key; do
        while IFS= read -r tool; do
            PREFER_ARGS+=(--prefer "$key=$tool")
        done < <(config_preferred_tools "$key")
    done < <(config_preferred_tool_keys)
}

# preferred_offers: the `<language>: <tool> -> <install>` lines for $PWD.
preferred_offers() {
    python3 "$PREFERRED_DETECT" "$PWD" --json "${PREFER_ARGS[@]}" | python3 -c '
import json, sys
for language, offers in json.load(sys.stdin).get("preferred", {}).items():
    for offer in offers:
        print("{}: {} -> {}".format(language, offer["tool"], offer["install"]))' 2>/dev/null
}

case "${1:-}" in
    ""|--check) ;;
    *) echo 'Usage: craftsman-helper preferred-tools [--check]' >&2; exit 2 ;;
esac

preferred_args
[[ ${#PREFER_ARGS[@]} -eq 0 ]] && exit 0

if [[ "${1:-}" == --check ]]; then
    python3 "$PREFERRED_DETECT" --check-preferences "${PREFER_ARGS[@]}"
    exit 0
fi
preferred_offers
exit 0
