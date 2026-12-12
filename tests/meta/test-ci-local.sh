#!/usr/bin/env bash
# =============================================================================
# scripts/ci-local.sh, the local replacement of the two jobs that left ci.yml
# (CR-460): the full suite on the host and in an Ubuntu container, and the
# Hermes image smoke. No Docker here: a stand-in `docker` records each call and
# exits with the code a file gives it, and a stub tests/run-tests.sh in a
# scratch repository records the environment it ran with. What only a real
# Docker can prove (the container's own verdict, its red control) is checked
# by hand and recorded in the pull request.
#
# The suite also reports a missing tool as not run, never as a pass: a
# container without php or npm must read as skipped in its summary.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-ci-local.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"; cleanup_test_env' EXIT

REPO="$WORK/repo"
BIN="$WORK/bin"
CODES="$WORK/codes"
CALL_LOG="$WORK/calls.log"
export CALL_LOG CODES
HERMES_DIGEST="nousresearch/hermes-agent@sha256:aa7d34353e0bafbad0ce76a6ea1dffd165acb10dc521c81b1315610d5d025a09"

_stand_in_docker() { # appends its argv, its stdin for build -, and CI_LOCAL_COMMIT
    mkdir -p "$BIN"
    cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
printf 'CALL docker %s\n' "$*" >> "$CALL_LOG"
printf 'ENV CI_LOCAL_COMMIT=%s\n' "${CI_LOCAL_COMMIT-unset}" >> "$CALL_LOG"
[[ "$1" == build && "${!#}" == - ]] && cat > "$CODES/build-stdin"
[[ "$1" == run ]] && printf '%s' "${!#}" > "$CODES/run-script"
for arg in "$@"; do
    [[ "$arg" == *:/bundle:ro ]] || continue
    printf 'MOUNT %s\n' "${arg%%:*}" >> "$CALL_LOG"
    git bundle list-heads "${arg%%:*}/repo.bundle" > "$CODES/bundle-heads" 2>&1
done
exit "$(cat "$CODES/docker-$1.code" 2>/dev/null || echo 0)"
SH
    chmod +x "$BIN/docker"
}

_scratch_repo() { # a committed copy of the script, its Dockerfile and a stub suite
    mkdir -p "$REPO/scripts" "$REPO/tests" "$CODES"
    cp "$ROOT_DIR/scripts/ci-local.sh" "$ROOT_DIR/scripts/ci-local.Dockerfile" "$REPO/scripts/" 2>/dev/null
    cat > "$REPO/tests/run-tests.sh" <<'SH'
#!/usr/bin/env bash
printf 'HOST CRAFTSMAN_REQUIRE_PYYAML=%s\n' "${CRAFTSMAN_REQUIRE_PYYAML-unset}" >> "$CALL_LOG"
exit "$(cat "$CODES/host.code" 2>/dev/null || echo 0)"
SH
    printf 'seed\n' > "$REPO/tracked.txt"
    ( cd "$REPO" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm seed ) >/dev/null 2>&1
}

OUT=""
CODE=0
_ci_local() { # <args>...: OUT and CODE of the copy, run from outside the repository
    : > "$CALL_LOG"
    CODE=0
    OUT=$( cd "$WORK" && PATH="$BIN:$PATH" bash "$REPO/scripts/ci-local.sh" "$@" 2>&1 ) || CODE=$?
}

_codes() { # <host> <docker build> <docker run>
    printf '%s\n' "$1" > "$CODES/host.code"
    printf '%s\n' "$2" > "$CODES/docker-build.code"
    printf '%s\n' "$3" > "$CODES/docker-run.code"
}

_verdict() { # <label> <condition result 0|1> <detail>
    if [[ "$2" -eq 0 ]]; then log_pass "$1"; else log_fail "$1" "$3"; fi
}

_detail() {
    printf 'exit=%s out=%s calls=%s' "$CODE" "$(tr '\n' '|' <<< "$OUT" | head -c 300)" "$(tr '\n' '|' < "$CALL_LOG" | head -c 400)"
}

_no_docker() {
    ! grep -q '^CALL docker' "$CALL_LOG"
}

_stand_in_docker
_scratch_repo

echo ""
echo "=== The host leg runs the suite with the macOS settings ==="

_codes 0 0 0
_ci_local --host
[[ $CODE -eq 0 ]] && grep -qx 'HOST CRAFTSMAN_REQUIRE_PYYAML=0' "$CALL_LOG" && _no_docker
_verdict "--host runs the suite with CRAFTSMAN_REQUIRE_PYYAML=0 and never calls docker" $? "$(_detail)"
grep -qx 'ci-local: host green' <<< "$OUT"
_verdict "--host prints the legs it ran green" $? "$(_detail)"

_codes 1 0 0
_ci_local
[[ $CODE -eq 1 ]] && grep -qx 'ci-local: host leg failed (exit 1)' <<< "$OUT" && _no_docker
_verdict "a red host leg exits 1, is named, and the ubuntu leg never starts" $? "$(_detail)"

echo ""
echo "=== The ubuntu leg judges the HEAD commit in a container ==="

_codes 0 0 0
_ci_local
HEAD_COMMIT=$(git -C "$REPO" rev-parse HEAD)
first_host=$(grep -n '^HOST' "$CALL_LOG" | head -1 | cut -d: -f1)
first_docker=$(grep -n '^CALL docker' "$CALL_LOG" | head -1 | cut -d: -f1)
[[ $CODE -eq 0 && -n "$first_host" && -n "$first_docker" && $first_host -lt $first_docker ]]
_verdict "no flag runs the host leg, then the ubuntu leg" $? "$(_detail)"
grep -qx 'CALL docker build -t craftsman-suite-ubuntu -' "$CALL_LOG" \
    && cmp -s "$CODES/build-stdin" "$REPO/scripts/ci-local.Dockerfile"
_verdict "docker build reads scripts/ci-local.Dockerfile with an empty context" $? "$(_detail)"
run_call=$(grep '^CALL docker run' "$CALL_LOG")
[[ "$run_call" == *"-e CRAFTSMAN_REQUIRE_PYYAML=1"* && "$run_call" == *"-e CI_LOCAL_COMMIT "* ]] \
    && grep -qx "ENV CI_LOCAL_COMMIT=$HEAD_COMMIT" "$CALL_LOG" && [[ "$run_call" != *"$HEAD_COMMIT"* ]]
_verdict "docker run carries CRAFTSMAN_REQUIRE_PYYAML=1 and the commit through -e, never in the command" $? "$(_detail)"
mount=$(sed -n 's/^MOUNT //p' "$CALL_LOG")
[[ -n "$mount" && ! -e "$mount" ]]
_verdict "the bundle directory is mounted read-only and removed on exit" $? "mount='$mount' $(_detail)"
grep -qx 'ci-local: host ubuntu green' <<< "$OUT"
_verdict "a green run names each leg it ran" $? "$(_detail)"

_container_script() { # <uid>: CODE and OUT of the ubuntu run script under a stand-in id
    local fake="$WORK/as-uid-$1"
    mkdir -p "$fake"
    printf '#!/usr/bin/env bash\necho %s\n' "$1" > "$fake/id"
    printf '#!/usr/bin/env bash\necho "git $*" >> "%s"\nexit 1\n' "$fake/git.log" > "$fake/git"
    chmod +x "$fake/id" "$fake/git"
    CODE=0
    OUT=$( cd "$WORK" && PATH="$fake:$PATH" HOME="$fake" bash -c "$(cat "$CODES/run-script")" 2>&1 ) || CODE=$?
}
_container_script 0
[[ $CODE -ne 0 && "$OUT" == *root* && ! -e "$WORK/as-uid-0/git.log" ]]
_verdict "the suite refuses to run as root in the container, before it clones" $? "$(_detail)"
_container_script 1000
grep -q '^git clone' "$WORK/as-uid-1000/git.log" 2>/dev/null
_verdict "an unprivileged user gets past the root check to the clone" $? "$(_detail)"

_codes 0 0 1
_ci_local --ubuntu
[[ $CODE -eq 1 ]] && grep -qx 'ci-local: ubuntu leg failed (exit 1)' <<< "$OUT"
_verdict "the container's red verdict is the ubuntu leg's exit code, named" $? "$(_detail)"

# The bundle sits world-readable for the container's unprivileged user, so it
# carries what the suite needs and nothing else (CR-461): a stash entry, a
# local branch and a tag outside the release series are all present here.
_in_scratch() { git -C "$REPO" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
_in_scratch tag v0.1.0
_in_scratch tag craftsman--v0.1.0
_in_scratch branch side
printf 'stashed\n' > "$REPO/tracked.txt"
_in_scratch stash
_codes 0 0 0
_ci_local --ubuntu
heads=$(cat "$CODES/bundle-heads" 2>/dev/null)
stray=$(grep -vE ' (HEAD|refs/tags/v[^/]*)$' <<< "$heads")
[[ $CODE -eq 0 && -z "$stray" ]] && grep -qx "$HEAD_COMMIT HEAD" <<< "$heads" \
    && grep -q ' refs/tags/v0.1.0$' <<< "$heads"
_verdict "the bundle carries HEAD and the v* tags only, never the stash or another branch" $? "heads=$(tr '\n' '|' <<< "$heads") $(_detail)"

echo ""
echo "=== The hermes leg builds on the pinned image and smokes the gate ==="

_codes 0 0 0
_ci_local --hermes
build_call=$(grep '^CALL docker build' "$CALL_LOG")
[[ $CODE -eq 0 && "$build_call" == *"-f adapters/hermes/Dockerfile.craftsman"* && "$build_call" == *"HERMES_IMAGE=$HERMES_DIGEST"* ]]
_verdict "--hermes builds adapters/hermes/Dockerfile.craftsman on the pinned digest" $? "$(_detail)"
grep -qF 'const bad: any = 1;' "$CALL_LOG" && grep -qF '\"decision\": \"block\"' "$CALL_LOG" \
    && grep -q '^CALL docker run --rm hermes-craftsman bash -c' "$CALL_LOG"
_verdict "--hermes smokes a pre_verify payload on bad.ts and greps the block" $? "$(_detail)"

_codes 0 0 1
_ci_local --hermes
[[ $CODE -eq 1 ]] && grep -qx 'ci-local: hermes leg failed (exit 1)' <<< "$OUT"
_verdict "a red smoke exits 1 and names the hermes leg" $? "$(_detail)"

_codes 0 0 0
_ci_local --hermes --ubuntu --host
order=$(grep -E '^(HOST|CALL docker build)' "$CALL_LOG" | sed -e 's/^HOST.*/host/' -e 's/.*craftsman-suite-ubuntu.*/ubuntu/' -e 's/.*hermes-craftsman.*/hermes/' | tr '\n' ' ')
[[ "$order" == "host ubuntu hermes " ]] && grep -qx 'ci-local: host ubuntu hermes green' <<< "$OUT"
_verdict "legs run host, ubuntu, hermes whatever the order of the flags" $? "order='$order' $(_detail)"

echo ""
echo "=== Preconditions and usage ==="

_missing_docker() { # <flag>: the script with only dirname on PATH
    local bare="$WORK/bare" code=0 err
    mkdir -p "$bare" && ln -sf "$(command -v dirname)" "$bare/dirname"
    err=$( cd "$WORK" && PATH="$bare" "$BASH" "$REPO/scripts/ci-local.sh" "$1" 2>&1 >/dev/null ) || code=$?
    [[ $code -eq 3 ]] && grep -q docker <<< "$err"
    _verdict "$1 without docker on PATH exits 3 and names docker" $? "exit=$code $(tr '\n' ' ' <<< "$err" | head -c 300)"
}

_missing_docker --ubuntu
_missing_docker --hermes

printf 'changed\n' > "$REPO/tracked.txt"
_ci_local --ubuntu
[[ $CODE -eq 2 ]] && grep -q 'tracked.txt' <<< "$OUT" && _no_docker
_verdict "a modified tracked file refuses a container leg, names the file, never calls docker" $? "$(_detail)"
_ci_local --host
[[ $CODE -eq 0 ]] && grep -q '^HOST' "$CALL_LOG"
_verdict "the host leg alone runs on a modified tree" $? "$(_detail)"
git -C "$REPO" checkout -q -- tracked.txt

_ci_local --nope
[[ $CODE -eq 2 && "$OUT" == *--host* && "$OUT" == *--ubuntu* && "$OUT" == *--hermes* ]] && _no_docker
_verdict "an unknown flag exits 2 with a usage naming the three legs" $? "$(_detail)"
_ci_local --help
[[ $CODE -eq 0 && "$OUT" == *--host* && "$OUT" == *--ubuntu* && "$OUT" == *--hermes* ]] && _no_docker
_verdict "--help prints the usage and runs nothing" $? "$(_detail)"

DOCKERFILE="$ROOT_DIR/scripts/ci-local.Dockerfile"
head -n 40 "$DOCKERFILE" 2>/dev/null | grep -qE '^FROM ubuntu:24\.04@sha256:[0-9a-f]{64}$' \
    && grep -q 'PyYAML==6.0.3' "$DOCKERFILE" && grep -q 'ruff==0.16.4' "$DOCKERFILE"
_verdict "the container starts from ubuntu:24.04 pinned by digest, PyYAML and ruff pinned" $? "$DOCKERFILE"
last_user=$(sed -n 's/^USER[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$DOCKERFILE" | tail -1)
[[ -n "$last_user" && "$last_user" != root && "${last_user%%:*}" != 0 ]]
_verdict "the suite image ends on an unprivileged USER, as the removed GitHub leg ran" $? "last USER: '$last_user'"

# The hermes leg builds from the working tree, so the root .dockerignore is
# what keeps untracked trees out of its image (CR-460), and the .env files
# a checkout may hold (CR-461).
for ignored in .craftsman-factory '.audit-*' .env '.env.*'; do
    grep -qxF "$ignored" "$ROOT_DIR/.dockerignore"
    _verdict ".dockerignore keeps $ignored out of the hermes build context" $? "$ROOT_DIR/.dockerignore"
done

# A release runs the full suite once, on the host: the no-flag run adds the
# Ubuntu leg, a second full suite the maintainer asks for only (CR-461).
BUMP="$WORK/bump"
mkdir -p "$BUMP/scripts" "$BUMP/.claude-plugin"
cp "$ROOT_DIR/scripts/bump-version.sh" "$BUMP/scripts/"
printf '{"version": "9.9.9"}\n' > "$BUMP/.claude-plugin/plugin.json"
steps=$(bash "$BUMP/scripts/bump-version.sh" 9.9.10 2>&1 | grep ci-local)
grep -q 'bash scripts/ci-local.sh --host ' <<< "$steps" \
    && ! grep -qE 'bash scripts/ci-local.sh( +#|$)' <<< "$steps"
_verdict "the release steps bump-version.sh prints run ci-local.sh --host, never both legs" $? "steps: $steps"

echo ""
echo "=== A missing tool reads as not run, never as a pass ==="

_path_without() { # <tool>: PATH where every directory holding <tool> is a copy without it
    local dir farm entry index=0 path=""
    local -a dirs
    IFS=: read -r -a dirs <<< "$PATH"
    for dir in "${dirs[@]}"; do
        index=$((index + 1))
        if [[ -n "$dir" && -e "$dir/$1" ]]; then
            farm="$WORK/without-$1/$index"
            mkdir -p "$farm"
            for entry in "$dir"/*; do
                [[ "${entry##*/}" == "$1" ]] || ln -s "$entry" "$farm/${entry##*/}" 2>/dev/null
            done
            dir="$farm"
        fi
        path="${path:+$path:}$dir"
    done
    printf '%s' "$path"
}

_not_run_named() { # <label> <tool> <test script> [VAR=value]...
    local label="$1" tool="$2" script="$3" record="$WORK/not-run-$2"
    shift 3
    : > "$record"
    PATH="$(_path_without "$tool")" CRAFTSMAN_NOT_RUN_FILE="$record" env "$@" bash "$script" >/dev/null 2>&1
    grep -qi "$tool" "$record"
    _verdict "$label" $? "not-run file: $(tr '\n' '|' < "$record")"
}

_not_run_named "php absent: test-php001-autofix.sh reports the php -l judge as not run" php \
    "$ROOT_DIR/tests/core/test-php001-autofix.sh"
_not_run_named "npm absent: test-eslint-verdict.sh reports the real-tool leg as not run" npm \
    "$ROOT_DIR/tests/packs/test-eslint-verdict.sh" CRAFTSMAN_TEST_REAL_TOOLS=1

test_summary
