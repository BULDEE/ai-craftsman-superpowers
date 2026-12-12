#!/usr/bin/env bash
# =============================================================================
# The two jobs that left ci.yml (CR-460), replayed on the maintainer's machine.
# The full suite took 26 minutes on Ubuntu and 38 on macOS for every release,
# about all the Actions minutes this repository spent, and GitHub now runs the
# light gates only. A published release is judged there by those gates alone:
# this run is the full suite verdict, and no workflow can check it happened.
#
#   ci-local.sh --host     tests/run-tests.sh on this machine, as the macOS leg
#   ci-local.sh --ubuntu   the same suite in an Ubuntu container, PyYAML pinned
#   ci-local.sh --hermes   the Hermes image build and its pre_verify smoke
#   ci-local.sh            --host, then --ubuntu
#
# Legs run in that order whatever the order of the flags, and the first red
# leg stops the run. A release runs --host alone, --ubuntu on request
# (CR-461). The ubuntu leg judges the HEAD commit, as an unprivileged user
# like the removed GitHub leg, from a bundle of HEAD and the v* tags only.
# The hermes leg builds from the working
# tree, filtered by the root .dockerignore, so an untracked file it does not
# exclude enters that image. A modified tracked file refuses both.
#
# Exit 0 every leg green, 1 a leg red, 2 a usage error or a refused
# precondition, 3 a tool missing from PATH.
# =============================================================================
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HERMES_IMAGE="nousresearch/hermes-agent@sha256:aa7d34353e0bafbad0ce76a6ea1dffd165acb10dc521c81b1315610d5d025a09"
BUNDLE_DIR=""
trap 'rm -rf "$BUNDLE_DIR"' EXIT

# Reads its inputs from the environment docker run hands it, never from the
# command string. Root reads a chmod 000 file and writes a read-only
# directory, so a test that expects the denial fails there and passes on the
# host: the suite refuses uid 0 rather than judge as nobody else would.
# shellcheck disable=SC2016
SUITE_IN_CONTAINER='
set -e
if [ "$(id -u)" -eq 0 ]; then
    echo "ci-local: the suite runs as root in the container, refused: the image must end on an unprivileged USER" >&2
    exit 2
fi
git clone -q --no-checkout /bundle/repo.bundle "$HOME/work"
cd "$HOME/work"
git checkout -q --detach "$CI_LOCAL_COMMIT"
exec bash tests/run-tests.sh
'

print_legs() {
    printf '%s\n' "usage: ci-local.sh [--host] [--ubuntu] [--hermes] | --help" \
        "  --host     the suite on this machine (CRAFTSMAN_REQUIRE_PYYAML=0)" \
        "  --ubuntu   the suite in an Ubuntu 24.04 container (CRAFTSMAN_REQUIRE_PYYAML=1)" \
        "  --hermes   the Hermes image build and its pre_verify smoke" \
        "  no flag    --host, then --ubuntu"
}

LEGS=""
read_legs() {
    local arg
    for arg in "$@"; do
        case "$arg" in
            --host|--ubuntu|--hermes) LEGS="$LEGS ${arg#--} " ;;
            --help) print_legs; exit 0 ;;
            *) print_legs >&2; exit 2 ;;
        esac
    done
    [[ -n "$LEGS" ]] || LEGS=" host ubuntu "
}

wants() { # <leg>
    [[ "$LEGS" == *" $1 "* ]]
}

require_container_tools() {
    wants ubuntu || wants hermes || return 0
    local tool
    for tool in docker git; do
        command -v "$tool" >/dev/null 2>&1 && continue
        echo "ci-local: $tool not found on PATH: not run" >&2
        exit 3
    done
}

# The bundle carries commits only, and the Hermes build copies the working
# tree: either way a modified tracked file would be judged as something else.
# Untracked files are not checked: the bundle never carries them, and the
# root .dockerignore keeps the known untracked trees out of the Hermes build.
require_clean_tree() {
    wants ubuntu || wants hermes || return 0
    local dirty
    dirty=$(git -C "$PLUGIN_ROOT" status --porcelain --untracked-files=no)
    [[ -z "$dirty" ]] && return 0
    echo "ci-local: a container leg builds from HEAD, and tracked files are modified:" >&2
    printf '%s\n' "$dirty" >&2
    echo "Commit or stash them, or run --host alone." >&2
    exit 2
}

host_leg() {
    ( cd "$PLUGIN_ROOT" && CRAFTSMAN_REQUIRE_PYYAML=0 bash tests/run-tests.sh )
}

# A bundle, not a mount of the checkout: a git worktree's .git points at a
# host path the container does not have. It carries the HEAD commit and the
# v* tags the release checks compare against, never the stash or another
# local branch: the bundle is opened to every user for the container's
# unprivileged one, so it holds nothing a release does not publish.
ubuntu_leg() {
    local commit
    BUNDLE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-ci-local.XXXXXX") || return 1
    commit=$(git -C "$PLUGIN_ROOT" rev-parse HEAD) || return 1
    git -C "$PLUGIN_ROOT" bundle create "$BUNDLE_DIR/repo.bundle" HEAD --tags='v*' >/dev/null 2>&1 || return 1
    chmod a+rx "$BUNDLE_DIR" && chmod a+r "$BUNDLE_DIR/repo.bundle" || return 1
    docker build -t craftsman-suite-ubuntu - < "$PLUGIN_ROOT/scripts/ci-local.Dockerfile" || return
    CI_LOCAL_COMMIT="$commit" docker run --rm -v "$BUNDLE_DIR:/bundle:ro" \
        -e CI_LOCAL_COMMIT -e CRAFTSMAN_REQUIRE_PYYAML=1 \
        craftsman-suite-ubuntu bash -c "$SUITE_IN_CONTAINER"
}

hermes_leg() (
    cd "$PLUGIN_ROOT" || exit 1
    docker build -f adapters/hermes/Dockerfile.craftsman --build-arg HERMES_IMAGE="$HERMES_IMAGE" -t hermes-craftsman . || exit
    docker run --rm hermes-craftsman bash -c '
            set -e
            command -v jq sqlite3 claude >/dev/null
            mkdir -p /tmp/w && cd /tmp/w && git init -q .
            printf "const bad: any = 1;\n" > bad.ts
            printf "%s" "{\"hook_event_name\":\"pre_verify\",\"cwd\":\"/tmp/w\",\"extra\":{\"coding\":true,\"changed_paths\":[\"bad.ts\"],\"attempt\":0}}"               | /opt/craftsman/adapters/hermes/pre-verify.sh | grep -q "\"decision\": \"block\""
            echo "gate blocks inside the container"
          '
)

run_legs() {
    local leg code ran=""
    for leg in host ubuntu hermes; do
        wants "$leg" || continue
        code=0
        "${leg}_leg" || code=$?
        if [[ $code -ne 0 ]]; then
            echo "ci-local: $leg leg failed (exit $code)" >&2
            exit 1
        fi
        ran="${ran:+$ran }$leg"
    done
    echo "ci-local: $ran green"
}

read_legs "$@"
require_container_tools
require_clean_tree
run_legs
