#!/usr/bin/env bash
# =============================================================================
# The CI gate, read from the workflow that defines it.
#
# Branch protection reads one check, `CI Summary`. Every other job counts only
# through that summary's `needs`, so a job missing from it can go red on every
# run and nothing stops a merge. That happened to Python Floor (3.9): absent
# from the hand-written list, red from 2026-11-02 behind a green summary.
#
# Three properties, each proved against a fixture that must fail it:
#   - every job of ci.yml is in the summary's `needs`
#   - the summary runs `if: always()`: skipped after a failed need, it would
#     report nothing, and GitHub counts a skipped required check as passed
#   - the summary fails over `needs.*.result`, not over a list to keep in sync
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORKFLOW="$ROOT_DIR/.github/workflows/ci.yml"
SUMMARY_JOB="summary"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-ci-gate.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# One reader for the three checks: no PyYAML on the floor this suite runs on,
# and the workflow keeps GitHub's two-space layout, which tests/meta/
# test-release.sh already reads the same way.
gate_facts() {
    python3 - "$1" "$2" <<'PY'
import re, sys
path, summary = sys.argv[1], sys.argv[2]
jobs, needs, body, current, in_jobs = [], [], [], None, False
for raw in open(path):
    line = raw.rstrip("\n")
    if not line.strip() or line.lstrip().startswith("#"):
        continue
    indent = len(line) - len(line.lstrip())
    if indent == 0:
        in_jobs, current = line.startswith("jobs:"), None
        continue
    if not in_jobs:
        continue
    if indent == 2 and line.rstrip().endswith(":"):
        current = line.strip()[:-1]
        jobs.append(current)
        continue
    if current != summary:
        continue
    body.append(line.strip())
    match = re.match(r"needs:\s*\[(.*)\]", line.strip())
    if indent == 4 and match:
        needs = [n.strip() for n in match.group(1).split(",") if n.strip()]
print("ungated " + " ".join(j for j in jobs if j != summary and j not in needs))
print("always " + str("if: always()" in body).lower())
print("generic " + str(any("contains(needs.*.result, 'failure')" in b for b in body)).lower())
PY
}

fact() {
    printf '%s\n' "$1" | sed -n "s/^$2 //p"
}

check_gate() {
    local label="$1" facts="$2"
    local ungated
    ungated="$(fact "$facts" ungated)"
    if [[ -z "$ungated" ]]; then
        log_pass "$label: every job is in the summary's needs"
    else
        log_fail "$label: every job is in the summary's needs" "not gated: $ungated"
    fi
    if [[ "$(fact "$facts" always)" == "true" ]]; then
        log_pass "$label: the summary runs if: always()"
    else
        log_fail "$label: the summary runs if: always()" "a failed need would skip it, and a skipped required check passes"
    fi
    if [[ "$(fact "$facts" generic)" == "true" ]]; then
        log_pass "$label: the summary fails over needs.*.result"
    else
        log_fail "$label: the summary fails over needs.*.result" "a hand-written list drifts from needs"
    fi
}

check_gate "ci.yml" "$(gate_facts "$WORKFLOW" "$SUMMARY_JOB")"

# --- Each check goes red on the shape it guards against ----------------------

cat > "$WORK/drifted.yml" <<'YAML'
jobs:
  tests:
    runs-on: ubuntu-24.04
  floor:
    runs-on: ubuntu-24.04
  summary:
    needs: [tests]
    runs-on: ubuntu-24.04
    steps:
      - name: Check
        run: |
          [[ "${{ needs.tests.result }}" == "failure" ]] && exit 1
YAML
drifted="$(gate_facts "$WORK/drifted.yml" "$SUMMARY_JOB")"
if [[ "$(fact "$drifted" ungated)" == "floor" ]]; then
    log_pass "needs check goes red on a job left out, and names it"
else
    log_fail "needs check goes red on a job left out, and names it" "got: $(fact "$drifted" ungated)"
fi
if [[ "$(fact "$drifted" always)" == "false" ]]; then
    log_pass "always check goes red on a summary without if: always()"
else
    log_fail "always check goes red on a summary without if: always()" "fixture passed"
fi
if [[ "$(fact "$drifted" generic)" == "false" ]]; then
    log_pass "generic check goes red on a hand-written result list"
else
    log_fail "generic check goes red on a hand-written result list" "fixture passed"
fi

# --- The light gates run on the release tag, and the release waits for them ---
# A run on every push to main and every pull request spent the whole CI
# allowance. The light gates are called by release.yml, whose publishing job
# needs them: a release never goes out without them, and nothing else starts
# them on its own. The full suite left GitHub (CR-460), see below.

trigger_facts() { # <ci.yml> <release.yml>: prints "<ci events> <release gate>"
    python3 - "$1" "$2" <<'PY'
import re, sys
ci, release = open(sys.argv[1]).read(), open(sys.argv[2]).read()
on = re.search(r"^on:\n((?:[ \t]+.*\n|\n)+)", ci, re.M)
events = sorted(set(re.findall(r"^  ([a-z_]+):", on.group(1), re.M))) if on else []
calls = re.search(r"^  ([\w-]+):\n(?:    .*\n)*?    uses: \./\.github/workflows/ci\.yml$", release, re.M)
gated = bool(calls) and bool(re.search(r"^  provenance:\n(?:    .*\n)*?    needs: \[[^\]]*\b" + re.escape(calls.group(1)) + r"\b", release, re.M))
print(",".join(events), "gated" if gated else "ungated")
PY
}

check_triggers() { # <label> <facts>
    local events="${2% *}" gate="${2#* }"
    if [[ "$events" == "workflow_call,workflow_dispatch" ]]; then
        log_pass "$1: the light gates start from a release or by hand, never on a push"
    else
        log_fail "$1: the light gates start from a release or by hand, never on a push" "events: $events"
    fi
    if [[ "$gate" == "gated" ]]; then
        log_pass "$1: publishing needs the light gates"
    else
        log_fail "$1: publishing needs the light gates" "release.yml publishes without them"
    fi
}

check_triggers "workflows" "$(trigger_facts "$WORKFLOW" "$ROOT_DIR/.github/workflows/release.yml")"

printf 'on:\n  push:\n    branches: [main]\n  workflow_call:\n\njobs:\n' > "$WORK/eager.yml"
printf 'jobs:\n  ci:\n    uses: ./.github/workflows/ci.yml\n  provenance:\n    runs-on: ubuntu-latest\n' > "$WORK/ungated.yml"
eager="$(trigger_facts "$WORK/eager.yml" "$WORK/ungated.yml")"
if [[ "${eager% *}" == "push,workflow_call" && "${eager#* }" == "ungated" ]]; then
    log_pass "trigger checks go red on a push trigger and on a release that does not wait"
else
    log_fail "trigger checks go red on a push trigger and on a release that does not wait" "got: $eager"
fi

# --- No blocking check lives only inline -------------------------------------
# The blocking ruff and ShellCheck passes lived inline in ci.yml, so the local
# suite never replayed them (CR-417). A blocking step is either a command of
# scripts/ci-gates.sh, which tests/meta/test-ci-gates.sh replays, or named
# below with the reason only the release run can judge it. When a step moves
# to ci-gates.sh, its entry goes: a stale entry fails too.

RELEASE_ONLY=(
    "secrets-scan/Run secrets scanner|scans this repository and its full history, tests/ci/test-secrets-scan.sh tests the scanner on seeded repositories only"
    "validate-json/Validate JSON syntax|three manifests parse as JSON"
    "validate-hooks-schema/Validate hooks.json schema|hook events, handler types and matcher-level keys of hooks.json"
    "validate-plugin-manifest/Validate plugin.json schema|required fields, string repository and semver version of plugin.json"
    "validate-shell-scripts/Discover shell scripts|not a check: writes the script list the bash -n step reads"
    "validate-shell-scripts/Check shell script syntax|bash -n over every script list-scripts prints"
    "validate-skills/Validate SKILL.md files|frontmatter, description, name and model of every skill"
    "validate-knowledge-base/Check knowledge base structure|core knowledge files, anti-patterns and pack canonical examples exist"
    "check-agents/Check agent files|frontmatter, name and tools field of every agent"
)

# A step is not a blocking inline check when it belongs to the summary, has
# no run:, only installs, says informational, calls a replayed ci-gates.sh
# command, or runs a path under tests/. Read the way gate_facts reads: steps
# open at indent 6, their keys sit at 8, a run: | body is everything deeper.
INLINE_READER=$(cat <<'PY'
import re, sys
INSTALL = re.compile(r"^(sudo )?(apt-get|pip|python3? -m pip) install\b")
GATE = re.compile(r"scripts/ci-gates\.sh\s+(?!list-scripts\b|previous-release\b)\w")
SUITE = re.compile(r"(^|[\s\"'/])tests/\S")
def blocking(step):
    run, name = step["run"], step["name"] or ""
    if step["job"] == "summary" or run is None or "informational" in name.lower():
        return False
    body = "\n".join(run)
    return not (all(INSTALL.match(l) for l in run) or GATE.search(body) or SUITE.search(body))
steps, job, step, in_jobs = [], None, None, False
for raw in open(sys.argv[1]):
    text, indent = raw.strip(), len(raw) - len(raw.lstrip())
    if not text or text.startswith("#"):
        continue
    if indent == 0:
        in_jobs, job, step = text.startswith("jobs:"), None, None
    if not in_jobs or indent == 0:
        continue
    if indent == 2:
        job = text.rstrip(":")
    if indent == 6 and text.startswith("- "):
        step = {"job": job, "name": None, "run": None, "open": False}
        steps.append(step)
        text, indent = text[2:], 8
    if indent <= 6:
        step = None
    if step is None:
        continue
    if indent == 8:
        key, _, value = text.partition(":")
        value = value.strip().strip("'\"")
        step["open"] = key == "run"
        step["name"] = value if key == "name" else step["name"]
        step["run"] = ([] if value[:1] in "|>" else [value]) if key == "run" else step["run"]
    elif step["open"]:
        step["run"].append(text)
for s in steps:
    if blocking(s):
        print(s["job"] + "/" + (s["name"] or "(unnamed)"))
PY
)

inline_checks() { # <workflow>: one <job>/<step name> per blocking inline step
    python3 -c "$INLINE_READER" "$1"
}

# Prints what the classifier finds and the list does not name ("unlisted"),
# then each list entry the classifier does not find ("stale").
compare_release_only() { # <workflow> <entry>...
    local workflow="$1" found
    shift
    found=$(inline_checks "$workflow")
    comm -23 <(sort <<< "$found") <(printf '%s\n' "${@%%|*}" | sort) | sed 's/^/unlisted /'
    comm -13 <(sort <<< "$found") <(printf '%s\n' "${@%%|*}" | sort) | sed 's/^/stale /'
}

cat > "$WORK/inline.yml" <<'YAML'
jobs:
  gates:
    steps:
      - uses: actions/checkout@v4
      - name: Install tools
        run: |
          sudo apt-get install -y shellcheck
          pip install 'ruff==0.16.4'
      - name: Replayed gate
        run: bash scripts/ci-gates.sh ruff-bugs
      - name: Style (informational)
        run: ruff check . || true
      - name: Suite
        run: bash tests/run-tests.sh
  extra:
    steps:
      - name: Count files
        run: |
          # a new blocking check nobody replays
          test "$(ls | wc -l)" -gt 0
  summary:
    steps:
      - name: Check
        run: exit 0
YAML
if [[ "$(inline_checks "$WORK/inline.yml")" == "extra/Count files" ]]; then
    log_pass "the classifier reports a new inline check and nothing else"
else
    log_fail "the classifier reports a new inline check and nothing else" "got: $(inline_checks "$WORK/inline.yml" | tr '\n' ',')"
fi

DRIFT=$(compare_release_only "$WORKFLOW" "${RELEASE_ONLY[@]}")
if [[ -z "$DRIFT" ]]; then
    log_pass "ci.yml: every blocking inline check is replayed locally or named release-only"
else
    log_fail "ci.yml: every blocking inline check is replayed locally or named release-only" "$(tr '\n' ',' <<< "$DRIFT")"
fi

STALE=$(compare_release_only "$WORK/inline.yml" "extra/Count files|seeded" "extra/Gone step|seeded")
if [[ "$STALE" == "stale extra/Gone step" ]]; then
    log_pass "a release-only entry for a step the workflow no longer holds fails, and is named"
else
    log_fail "a release-only entry for a step the workflow no longer holds fails, and is named" "got: $(tr '\n' ',' <<< "$STALE")"
fi

UNREASONED=""
for entry in "${RELEASE_ONLY[@]}"; do
    reason="${entry#*|}"
    [[ "$entry" == *"|"* && -n "${reason// /}" ]] || UNREASONED+="${entry%%|*},"
done
if [[ -z "$UNREASONED" ]]; then
    log_pass "every release-only entry carries a reason"
else
    log_fail "every release-only entry carries a reason" "no reason: $UNREASONED"
fi

# --- The full suite and macOS runners stay off GitHub (CR-460) ----------------
# The suite took 26 minutes on Ubuntu and 38 on macOS for every release, about
# all the Actions minutes this repository spent. It runs on the maintainer's
# machine through scripts/ci-local.sh. A workflow that runs tests/run-tests.sh
# or names a macos- runner brings the bill back, so it fails here. Comment
# lines and trailing comments do not count.

heavy_runs() { # <workflow>...: one "<file>:<line>: <offence>" per heavy line
    python3 - "$@" <<'PY'
import re, sys
SUITE = re.compile(r"(?:^|run:|[;&|(]|\bbash(?:\s+-\S+)*|\bsh|\bexec)\s*(?:\./)?tests/run-tests\.sh")
MACOS = re.compile(r"\bmacos-")
for path in sys.argv[1:]:
    for number, raw in enumerate(open(path), 1):
        code = re.split(r"(?:^|\s)#", raw.strip(), maxsplit=1)[0]
        if SUITE.search(code):
            print(f"{path}:{number}: runs tests/run-tests.sh")
        if MACOS.search(code):
            print(f"{path}:{number}: names a macos- runner")
PY
}

cat > "$WORK/heavy.yml" <<'YAML'
jobs:
  run-tests:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest]
    steps:
      - name: Run test suite
        run: |
          chmod +x tests/run-tests.sh
          ./tests/run-tests.sh
YAML
HEAVY=$(heavy_runs "$WORK/heavy.yml")
if [[ "$HEAVY" == "$WORK/heavy.yml:6: names a macos- runner"$'\n'"$WORK/heavy.yml:11: runs tests/run-tests.sh" ]]; then
    log_pass "the guard goes red on the removed run-tests job, and names each line"
else
    log_fail "the guard goes red on the removed run-tests job, and names each line" "got: $(tr '\n' ',' <<< "$HEAVY")"
fi

cat > "$WORK/commented.yml" <<'YAML'
# The suite (bash tests/run-tests.sh) left the macos-latest runner.
jobs:
  gates:
    runs-on: ubuntu-24.04 # not macos-latest
    steps:
      # ./tests/run-tests.sh runs locally now
      - run: bash scripts/ci-gates.sh exec-bits
YAML
COMMENTED=$(heavy_runs "$WORK/commented.yml")
if [[ -z "$COMMENTED" ]]; then
    log_pass "the guard ignores tests/run-tests.sh and macos- in comment lines"
else
    log_fail "the guard ignores tests/run-tests.sh and macos- in comment lines" "got: $(tr '\n' ',' <<< "$COMMENTED")"
fi

HEAVY_REPO=$(heavy_runs "$ROOT_DIR"/.github/workflows/*.yml)
if [[ -z "$HEAVY_REPO" ]]; then
    log_pass "no workflow runs tests/run-tests.sh or names a macos- runner"
else
    log_fail "no workflow runs tests/run-tests.sh or names a macos- runner" "$(tr '\n' ',' <<< "${HEAVY_REPO//$ROOT_DIR\//}")"
fi

test_summary
