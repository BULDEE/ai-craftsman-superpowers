#!/usr/bin/env bash
# =============================================================================
# CI Adapter Tests
# Tests auto-detection, adapter loading, comment formatting, and exit codes.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
ADAPTER_BASE="$ROOT_DIR/ci/adapters/adapter.sh"
CI_DIR="$ROOT_DIR/ci"

source "$SCRIPT_DIR/../lib/test-helpers.sh"

# =============================================================================
# Guard: adapter.sh must exist
# =============================================================================
if [[ ! -f "$ADAPTER_BASE" ]]; then
    echo "FATAL: adapter.sh not found at $ADAPTER_BASE" >&2
    exit 1
fi

TEMP_DIR=$(mktemp -d "/tmp/craftsman-adapter-tests.XXXXXX")
mkdir -p "$TEMP_DIR"
cleanup() { rm -rf "$TEMP_DIR"; cleanup_test_env; }
trap cleanup EXIT

# =============================================================================
# 1. Auto-detection tests
# =============================================================================
echo ""
echo "=== Auto-Detection Tests ==="

# No env vars -> generic
(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    result=$(adapter_auto_detect)
    if [[ "$result" == "generic" ]]; then
        echo "PASS:no-env-generic"
    else
        echo "FAIL:no-env-generic:got $result"
    fi
)
result_line=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_auto_detect
)
if [[ "$result_line" == "generic" ]]; then
    log_pass "No CI env vars -> generic"
else
    log_fail "No CI env vars should detect generic" "got $result_line"
fi

# GITHUB_ACTIONS -> github
result_line=$(
    export GITHUB_ACTIONS=true
    unset GITLAB_CI BITBUCKET_BUILD_NUMBER 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_auto_detect
)
if [[ "$result_line" == "github" ]]; then
    log_pass "GITHUB_ACTIONS=true -> github"
else
    log_fail "GITHUB_ACTIONS should detect github" "got $result_line"
fi

# GITLAB_CI -> gitlab
result_line=$(
    export GITLAB_CI=true
    unset GITHUB_ACTIONS BITBUCKET_BUILD_NUMBER 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_auto_detect
)
if [[ "$result_line" == "gitlab" ]]; then
    log_pass "GITLAB_CI=true -> gitlab"
else
    log_fail "GITLAB_CI should detect gitlab" "got $result_line"
fi

# BITBUCKET_BUILD_NUMBER -> bitbucket
result_line=$(
    export BITBUCKET_BUILD_NUMBER=42
    unset GITHUB_ACTIONS GITLAB_CI 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_auto_detect
)
if [[ "$result_line" == "bitbucket" ]]; then
    log_pass "BITBUCKET_BUILD_NUMBER=42 -> bitbucket"
else
    log_fail "BITBUCKET_BUILD_NUMBER should detect bitbucket" "got $result_line"
fi

# Priority: GitHub wins when multiple are set
result_line=$(
    export GITHUB_ACTIONS=true
    export GITLAB_CI=true
    export BITBUCKET_BUILD_NUMBER=42
    source "$ADAPTER_BASE"
    adapter_auto_detect
)
if [[ "$result_line" == "github" ]]; then
    log_pass "Multiple env vars -> github wins (first in chain)"
else
    log_fail "GitHub should win when multiple set" "got $result_line"
fi

# =============================================================================
# 2. Adapter loading tests
# =============================================================================
echo ""
echo "=== Adapter Loading Tests ==="

# Load github adapter
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "github"
)
if [[ "$loaded" == "github" ]]; then
    log_pass "adapter_load 'github' returns 'github'"
else
    log_fail "adapter_load github" "got '$loaded'"
fi

# Load gitlab adapter
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "gitlab"
)
if [[ "$loaded" == "gitlab" ]]; then
    log_pass "adapter_load 'gitlab' returns 'gitlab'"
else
    log_fail "adapter_load gitlab" "got '$loaded'"
fi

# Load bitbucket adapter
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "bitbucket"
)
if [[ "$loaded" == "bitbucket" ]]; then
    log_pass "adapter_load 'bitbucket' returns 'bitbucket'"
else
    log_fail "adapter_load bitbucket" "got '$loaded'"
fi

# Load generic adapter
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "generic"
)
if [[ "$loaded" == "generic" ]]; then
    log_pass "adapter_load 'generic' returns 'generic'"
else
    log_fail "adapter_load generic" "got '$loaded'"
fi

# Auto-detect load (no arg, no env)
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load
)
if [[ "$loaded" == "generic" ]]; then
    log_pass "adapter_load (no args, no env) auto-detects generic"
else
    log_fail "adapter_load no args should auto-detect" "got '$loaded'"
fi

# Invalid provider falls back to generic
loaded=$(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "nonexistent"
)
if [[ "$loaded" == "generic" ]]; then
    log_pass "adapter_load 'nonexistent' falls back to 'generic'"
else
    log_fail "Unknown provider should fallback to generic" "got '$loaded'"
fi

# =============================================================================
# 3. Required functions exist after loading
# =============================================================================
echo ""
echo "=== Severity parity across the three renderers ==="

# The engine emits `critical` and `warning` today, so the three renderers agree
# by luck on those two. They used to disagree on everything else: GitHub and
# GitLab demoted an unrecognised severity, Jenkins promoted it, and one report
# then produced two verdicts. `craftsman-ci.sh` can emit a third value, so the
# case is reachable rather than hypothetical.
SEV_WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-sev.XXXXXX")"
trap 'rm -rf "$SEV_WORK"; cleanup' EXIT

_sev_rank_github() {
    ( cd "$SEV_WORK" && CI_DIR="$ROOT_DIR/ci" bash -c \
        "source '$ADAPTER_BASE'; source '$ROOT_DIR/ci/adapters/github.sh'; adapter_annotate '$1'" 2>/dev/null ) \
        | sed -E 's/^::([a-z]+) .*/\1/' | head -1
}

_sev_rank_gitlab() {
    ( cd "$SEV_WORK" && CI_DIR="$ROOT_DIR/ci" bash -c \
        "source '$ADAPTER_BASE'; source '$ROOT_DIR/ci/adapters/gitlab.sh'; adapter_annotate '$1' '$SEV_WORK/gl.json'" >/dev/null 2>&1 )
    python3 -c "import json,sys; print(json.load(open(sys.argv[1]))[0]['severity'])" "$SEV_WORK/gl.json" 2>/dev/null
}

_sev_rank_jenkins() {
    python3 "$ROOT_DIR/ci/adapters/checkstyle_report.py" < "$1" 2>/dev/null \
        | sed -nE 's/.*severity="([a-z]+)".*/\1/p' | head -1
}

# Each renderer speaks its provider's vocabulary, so the assertion is on the
# RANK: does this finding block, or is it advice.
_sev_blocking() {
    case "$1" in
        error|critical) echo "blocking" ;;
        warning|minor|info) echo "advisory" ;;
        *) echo "unknown($1)" ;;
    esac
}

for severity_case in "critical:blocking" "warning:advisory" "unheard-of:blocking"; do
    declared="${severity_case%%:*}"
    expected="${severity_case##*:}"
    printf '{"violations":[{"file":"a.php","line":1,"rule":"X1","message":"m","severity":"%s"}]}' \
        "$declared" > "$SEV_WORK/report.json"

    ranks=""
    for provider in github gitlab jenkins; do
        raw="$(_sev_rank_${provider} "$SEV_WORK/report.json")"
        ranks="${ranks}${provider}=$(_sev_blocking "$raw") "
    done

    if [[ "$ranks" == "github=${expected} gitlab=${expected} jenkins=${expected} " ]]; then
        log_pass "severity '${declared}' is ${expected} in all three renderers"
    else
        log_fail "severity '${declared}' is ${expected} in all three renderers" "$ranks"
    fi
done

echo ""
echo "=== Contract Verification Tests ==="

for provider in github gitlab bitbucket jenkins generic; do
    (
        unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
        source "$ADAPTER_BASE"
        adapter_load "$provider" >/dev/null

        missing=""
        for fn in adapter_detect adapter_run adapter_annotate adapter_comment adapter_exit; do
            if ! type "$fn" &>/dev/null; then
                missing="$missing $fn"
            fi
        done

        if [[ -z "$missing" ]]; then
            echo "PASS"
        else
            echo "FAIL:$missing"
        fi
    )
    result=$( (
        unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
        source "$ADAPTER_BASE"
        adapter_load "$provider" >/dev/null

        missing=""
        for fn in adapter_detect adapter_run adapter_annotate adapter_comment adapter_exit; do
            if ! type "$fn" &>/dev/null; then
                missing="$missing $fn"
            fi
        done

        if [[ -z "$missing" ]]; then
            echo "PASS"
        else
            echo "FAIL:$missing"
        fi
    ) )
    if [[ "$result" == "PASS" ]]; then
        log_pass "$provider adapter has all required functions"
    else
        log_fail "$provider adapter missing functions" "${result#FAIL:}"
    fi
done

# =============================================================================
# 4. Comment formatting tests
# =============================================================================
echo ""
echo "=== Comment Formatting Tests ==="

# Create mock report: clean (no violations)
cat > "$TEMP_DIR/clean-report.json" <<'JSON'
{
  "version": "2.6.0",
  "timestamp": "2025-01-01T00:00:00Z",
  "config": {
    "strictness": "strict",
    "stack": "fullstack"
  },
  "summary": {
    "files_scanned": 5,
    "violations": 0,
    "warnings": 0
  },
  "violations": []
}
JSON

# Create mock report: violations
cat > "$TEMP_DIR/violations-report.json" <<'JSON'
{
  "version": "2.6.0",
  "timestamp": "2025-01-01T00:00:00Z",
  "config": {
    "strictness": "strict",
    "stack": "fullstack"
  },
  "summary": {
    "files_scanned": 3,
    "violations": 2,
    "warnings": 0
  },
  "violations": [
    {"rule": "PHP001", "file": "src/Entity/User.php", "line": 1, "message": "Missing declare(strict_types=1)", "severity": "critical"},
    {"rule": "PHP002", "file": "src/Entity/User.php", "line": 5, "message": "Class should be final", "severity": "critical"}
  ]
}
JSON

# Create mock report: warnings only
cat > "$TEMP_DIR/warnings-report.json" <<'JSON'
{
  "version": "2.6.0",
  "timestamp": "2025-01-01T00:00:00Z",
  "config": {
    "strictness": "strict",
    "stack": "fullstack"
  },
  "summary": {
    "files_scanned": 2,
    "violations": 0,
    "warnings": 1
  },
  "violations": [
    {"rule": "PARAM001", "file": "src/Service/Foo.php", "line": 10, "message": "Method with 4+ parameters", "severity": "warning"}
  ]
}
JSON

source "$ADAPTER_BASE"

# Clean report: status = Passed
comment=$(adapter_format_comment "$TEMP_DIR/clean-report.json")
if echo "$comment" | grep -q "Craftsman Quality Gate -- Passed"; then
    log_pass "Clean report: title shows 'Passed'"
else
    log_fail "Clean report title" "expected 'Passed' in title"
fi

# Clean report: metrics table present
if echo "$comment" | grep -q "Files scanned | 5"; then
    log_pass "Clean report: metrics table has correct files_scanned"
else
    log_fail "Clean report metrics" "expected 'Files scanned | 5'"
fi

# Clean report: no Issues section
if ! echo "$comment" | grep -q "### Issues"; then
    log_pass "Clean report: no Issues section when clean"
else
    log_fail "Clean report" "should not have Issues section"
fi

# Clean report: footer present
if echo "$comment" | grep -q "craftsman v2.6.0"; then
    log_pass "Clean report: footer has version"
else
    log_fail "Clean report footer" "expected 'craftsman v2.6.0'"
fi

# Violations report: status = Failed
comment=$(adapter_format_comment "$TEMP_DIR/violations-report.json")
if echo "$comment" | grep -q "Craftsman Quality Gate -- Failed"; then
    log_pass "Violations report: title shows 'Failed'"
else
    log_fail "Violations report title" "expected 'Failed'"
fi

# Violations report: has Issues section
if echo "$comment" | grep -q "### Issues"; then
    log_pass "Violations report: has Issues section"
else
    log_fail "Violations report" "should have Issues section"
fi

# Violations report: issues table has rules
if echo "$comment" | grep -q "PHP001" && echo "$comment" | grep -q "PHP002"; then
    log_pass "Violations report: issues table lists PHP001 and PHP002"
else
    log_fail "Violations report issues" "expected PHP001 and PHP002 in table"
fi

# Violations report: metrics are correct
if echo "$comment" | grep -q "Violations | 2"; then
    log_pass "Violations report: metrics table shows 2 violations"
else
    log_fail "Violations report metrics" "expected 'Violations | 2'"
fi

# Warnings report: status = Passed with warnings
comment=$(adapter_format_comment "$TEMP_DIR/warnings-report.json")
if echo "$comment" | grep -q "Craftsman Quality Gate -- Passed with warnings"; then
    log_pass "Warnings report: title shows 'Passed with warnings'"
else
    log_fail "Warnings report title" "expected 'Passed with warnings'"
fi

# Warnings report: config in metrics
if echo "$comment" | grep -q "strict / fullstack"; then
    log_pass "Warnings report: config shows 'strict / fullstack'"
else
    log_fail "Warnings report config" "expected 'strict / fullstack'"
fi

# Formatting: docs link present
if echo "$comment" | grep -q "https://github.com/BULDEE/ai-craftsman-superpowers"; then
    log_pass "Comment has docs link"
else
    log_fail "Comment docs link" "expected docs link in footer"
fi

# =============================================================================
# 5. Exit code logic tests
# =============================================================================
echo ""
echo "=== Exit Code Logic Tests ==="

# Clean -> 0
adapter_compute_exit "$TEMP_DIR/clean-report.json"
ec=$?
if [[ "$ec" -eq 0 ]]; then
    log_pass "Clean report -> exit 0"
else
    log_fail "Clean report exit code" "expected 0, got $ec"
fi

# Violations -> 2
adapter_compute_exit "$TEMP_DIR/violations-report.json"
ec=$?
if [[ "$ec" -eq 2 ]]; then
    log_pass "Violations report -> exit 2"
else
    log_fail "Violations report exit code" "expected 2, got $ec"
fi

# Warnings only -> 1
adapter_compute_exit "$TEMP_DIR/warnings-report.json"
ec=$?
if [[ "$ec" -eq 1 ]]; then
    log_pass "Warnings-only report -> exit 1"
else
    log_fail "Warnings-only report exit code" "expected 1, got $ec"
fi

# =============================================================================
# 6. GitHub adapter annotation format
# =============================================================================
echo ""
echo "=== GitHub Adapter Annotation Tests ==="

(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "github" >/dev/null
    output=$(adapter_annotate "$TEMP_DIR/violations-report.json")
    echo "$output" > "$TEMP_DIR/gh-annotations.txt"
)

gh_annotations=$(cat "$TEMP_DIR/gh-annotations.txt")

if echo "$gh_annotations" | grep -q "::error file="; then
    log_pass "GitHub adapter emits ::error annotations"
else
    log_fail "GitHub annotations" "expected ::error annotations"
fi

if echo "$gh_annotations" | grep -q "PHP001"; then
    log_pass "GitHub annotations include rule ID"
else
    log_fail "GitHub annotations rule ID" "expected PHP001 in annotation"
fi

# =============================================================================
# 7. GitLab adapter codequality report
# =============================================================================
echo ""
echo "=== GitLab Adapter Codequality Tests ==="

(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "gitlab" >/dev/null
    adapter_annotate "$TEMP_DIR/violations-report.json" "$TEMP_DIR/gl-codequality.json" >/dev/null
)

if [[ -f "$TEMP_DIR/gl-codequality.json" ]]; then
    if python3 -c "import json; d=json.load(open('$TEMP_DIR/gl-codequality.json')); assert len(d) == 2" 2>/dev/null; then
        log_pass "GitLab codequality JSON has 2 issues"
    else
        log_fail "GitLab codequality" "expected 2 issues in JSON"
    fi

    if python3 -c "import json; d=json.load(open('$TEMP_DIR/gl-codequality.json')); assert d[0]['check_name'] == 'PHP001'" 2>/dev/null; then
        log_pass "GitLab codequality issue has correct check_name"
    else
        log_fail "GitLab codequality check_name" "expected PHP001"
    fi

    if python3 -c "import json; d=json.load(open('$TEMP_DIR/gl-codequality.json')); assert 'fingerprint' in d[0]" 2>/dev/null; then
        log_pass "GitLab codequality issue has fingerprint"
    else
        log_fail "GitLab codequality fingerprint" "expected fingerprint field"
    fi
else
    log_fail "GitLab codequality file" "gl-codequality.json not created"
fi

# =============================================================================
# 8. Generic adapter writes markdown file
# =============================================================================
echo ""
echo "=== Generic Adapter Tests ==="

(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "generic" >/dev/null
    adapter_comment "$TEMP_DIR/violations-report.json" "$TEMP_DIR/generic-comment.md" >/dev/null
)

if [[ -f "$TEMP_DIR/generic-comment.md" ]]; then
    log_pass "Generic adapter writes craftsman-comment.md"

    if grep -q "Craftsman Quality Gate" "$TEMP_DIR/generic-comment.md"; then
        log_pass "Generic comment file contains Quality Gate title"
    else
        log_fail "Generic comment content" "expected Quality Gate title"
    fi
else
    log_fail "Generic adapter file" "craftsman-comment.md not created"
fi

# Generic adapter annotate outputs plain text
(
    unset GITHUB_ACTIONS GITLAB_CI BITBUCKET_BUILD_NUMBER JENKINS_URL 2>/dev/null || true
    source "$ADAPTER_BASE"
    adapter_load "generic" >/dev/null
    adapter_annotate "$TEMP_DIR/violations-report.json" > "$TEMP_DIR/generic-annotations.txt"
)

generic_ann=$(cat "$TEMP_DIR/generic-annotations.txt")

if echo "$generic_ann" | grep -q "CRITICAL:"; then
    log_pass "Generic adapter annotate outputs CRITICAL: prefix"
else
    log_fail "Generic annotate format" "expected 'CRITICAL:' prefix"
fi

if echo "$generic_ann" | grep -q "PHP001"; then
    log_pass "Generic annotate includes rule ID"
else
    log_fail "Generic annotate rule" "expected PHP001"
fi

# =============================================================================
# 9. Comment format missing file
# =============================================================================
echo ""
echo "=== Edge Case Tests ==="

error_output=$(adapter_format_comment "/nonexistent/file.json" 2>&1)
ec=$?
if [[ "$ec" -ne 0 ]]; then
    log_pass "adapter_format_comment with missing file returns error"
else
    log_fail "Missing file should error" "got exit $ec"
fi

# An unreadable report has no verdict, and its comment must not invent one. It
# fell back to zero counters and printed "Passed", 0 files, 0 violations, while
# adapter_compute_exit failed the job on the same file (review of eb54d13, R6;
# CR-177): the pull request showed a pass on a red pipeline.
printf '{broken' > "$TEMP_DIR/unreadable-report.json"
: > "$TEMP_DIR/empty-report.json"
printf '{}' > "$TEMP_DIR/nosummary-report.json"
for bad in unreadable empty nosummary; do
    comment=$(adapter_format_comment "$TEMP_DIR/${bad}-report.json" 2>/dev/null)
    bad_exit=0
    adapter_compute_exit "$TEMP_DIR/${bad}-report.json" 2>/dev/null || bad_exit=$?
    if [[ "$comment" == *"Craftsman Quality Gate -- Error"* && "$comment" != *Passed* \
        && "$comment" != *"| Violations |"* && "$bad_exit" -eq 2 ]]; then
        log_pass "$bad report: the comment states an error with no counters, and the exit is 2"
    else
        log_fail "$bad report comment" "exit $bad_exit, comment: $(printf '%s' "$comment" | head -1)"
    fi
done

# The heading says what the exit decides. It was recomputed from the two
# counters, so a report that scanned no file read "Passed" above a job the exit
# failed with 2 (CR-211). Each shape is checked against adapter_compute_exit
# itself; the --changed-only empty diff is the one zero-file run that passes.
cat > "$TEMP_DIR/zero-report.json" <<'JSON'
{"version": "4.12.2", "config": {}, "summary": {"files_scanned": 0, "violations": 0, "warnings": 0}, "violations": []}
JSON
cat > "$TEMP_DIR/zero-changed-report.json" <<'JSON'
{"version": "4.12.2", "config": {}, "scope": {"changed_only": true}, "summary": {"files_scanned": 0, "violations": 0, "warnings": 0}, "violations": []}
JSON
for shape in clean violations warnings zero zero-changed; do
    comment=$(adapter_format_comment "$TEMP_DIR/${shape}-report.json" 2>/dev/null)
    heading=$(printf '%s\n' "$comment" | grep -m1 '^## Craftsman Quality Gate -- ')
    shape_exit=0
    adapter_compute_exit "$TEMP_DIR/${shape}-report.json" 2>/dev/null || shape_exit=$?
    case "$shape_exit" in
        0) expected="## Craftsman Quality Gate -- Passed" ;;
        1) expected="## Craftsman Quality Gate -- Passed with warnings" ;;
        *) expected="## Craftsman Quality Gate -- Failed" ;;
    esac
    if [[ "$heading" == "$expected" ]]; then
        log_pass "$shape report: the heading agrees with exit $shape_exit"
    else
        log_fail "$shape report heading" "exit $shape_exit, heading '$heading', expected '$expected'"
    fi
done
zero_comment=$(adapter_format_comment "$TEMP_DIR/zero-report.json" 2>/dev/null)
if [[ "$zero_comment" == *"No source file was scanned"* ]]; then
    log_pass "a zero-file report says no file was scanned"
else
    log_fail "zero-file report" "the comment does not say why the run failed"
fi

# Every provider builds its comment from that helper. Each is asked, through
# its own adapter_comment, for the body it would deliver: github through a gh
# stand-in that records the POST, gitlab and bitbucket on their no-token path,
# jenkins and generic into their comment file.
# The stand-in names its file through delivered_file: bash scopes dynamically,
# and _gh_post_comment declares a local `body` that would shadow a shorter name.
provider_comment_body() {
    local provider="$1" report="$2" delivered_file="$TEMP_DIR/delivered-$1.md"
    rm -f "$delivered_file"
    (
        unset GITLAB_TOKEN CI_PROJECT_ID CI_MERGE_REQUEST_IID BITBUCKET_TOKEN BITBUCKET_PR_ID
        source "$ADAPTER_BASE"
        adapter_load "$provider" >/dev/null
        gh() { [[ "$*" == *"--method POST"* ]] && printf '%s\n' "$@" > "$delivered_file"; return 0; }
        export GITHUB_PR_NUMBER=7 GITHUB_REPOSITORY=owner/repo
        case "$provider" in
            gitlab|bitbucket) adapter_comment "$report" > "$delivered_file" 2>/dev/null ;;
            *) adapter_comment "$report" "$delivered_file" >/dev/null 2>&1 ;;
        esac
    )
    cat "$delivered_file" 2>/dev/null
}
for provider in github gitlab bitbucket jenkins generic; do
    clean_body=$(provider_comment_body "$provider" "$TEMP_DIR/clean-report.json")
    broken_body=$(provider_comment_body "$provider" "$TEMP_DIR/unreadable-report.json")
    if [[ "$clean_body" == *"Craftsman Quality Gate -- Passed"* \
        && "$broken_body" == *"Craftsman Quality Gate -- Error"* && "$broken_body" != *Passed* ]]; then
        log_pass "$provider: an unreadable report delivers an error comment, never a Passed one (control: a clean report still reads Passed)"
    else
        log_fail "$provider comment on an unreadable report" "clean: $(printf '%s' "$clean_body" | grep -m1 'Quality Gate') / unreadable: $(printf '%s' "$broken_body" | grep -m1 'Quality Gate')"
    fi
done

# Bitbucket: the request each path sends (#159). A stand-in curl records the
# method and the URL, and answers the comment listing with the gate's own
# earlier comment or with none.
bb_request() { # <existing id or empty>: prints "METHOD URL" of the write
    local existing="$1" log="$TEMP_DIR/bb-curl.log"
    : > "$log"
    (
        source "$ADAPTER_BASE"; adapter_load bitbucket >/dev/null
        export BITBUCKET_WORKSPACE=ws BITBUCKET_REPO_SLUG=repo BITBUCKET_PR_ID=5 BITBUCKET_TOKEN=tok
        curl() {
            if [[ "$*" == *"-X"* ]]; then
                local method="" url="" arg prev=""
                for arg in "$@"; do
                    [[ "$prev" == "-X" ]] && method="$arg"
                    url="$arg"; prev="$arg"
                done
                printf '%s %s\n' "$method" "$url" >> "$log"
            elif [[ -n "$existing" ]]; then
                printf '{"values":[{"id":%s,"content":{"raw":"Craftsman Quality Gate -- Passed"}}]}' "$existing"
            else
                printf '{"values":[]}'
            fi
            return 0
        }
        adapter_comment "$TEMP_DIR/clean-report.json" >/dev/null 2>&1
    )
    cat "$log"
}
bb_new=$(bb_request "")
bb_edit=$(bb_request "77")
[[ "$bb_new" == "POST https://api.bitbucket.org/2.0/repositories/ws/repo/pullrequests/5/comments" ]] \
    && log_pass "bitbucket: a first run POSTs a new comment on the pull request" \
    || log_fail "bitbucket first comment" "sent: $bb_new"
[[ "$bb_edit" == "PUT https://api.bitbucket.org/2.0/repositories/ws/repo/pullrequests/5/comments/77" ]] \
    && log_pass "bitbucket: a rerun PUTs over the gate's own earlier comment" \
    || log_fail "bitbucket rerun comment" "sent: $bb_edit"

# =============================================================================
# 10. Contract parity (static, auto-discovered)
# -----------------------------------------------------------------------------
# Section 3 checks the 4 KNOWN providers at runtime. This section auto-discovers
# every provider file on disk, so a newly-added adapter (e.g. azure.sh) that
# forgets a contract function is caught without editing this test. AST/graph
# tooling cannot see the dynamic `source "${provider}.sh"` dispatch, so parity
# is enforced here or nowhere.
# =============================================================================
echo ""
echo "=== Contract Parity (static, auto-discovered) ==="

ADAPTER_DIR="$ROOT_DIR/ci/adapters"
CONTRACT_FNS=(adapter_detect adapter_run adapter_annotate adapter_comment adapter_exit)

provider_count=0
for pfile in "$ADAPTER_DIR"/*.sh; do
    pname="$(basename "$pfile" .sh)"
    [[ "$pname" == "adapter" ]] && continue
    provider_count=$((provider_count + 1))

    missing=""
    for fn in "${CONTRACT_FNS[@]}"; do
        # Top-level function definition: `adapter_run() {`
        if ! grep -qE "^${fn}\(\)" "$pfile"; then
            missing="$missing $fn"
        fi
    done

    if [[ -z "$missing" ]]; then
        log_pass "$pname.sh statically defines all 5 contract functions"
    else
        log_fail "$pname.sh missing contract functions" "${missing# }"
    fi
done

# Guard against an empty glob or a moved directory silently passing.
if [[ "$provider_count" -ge 4 ]]; then
    log_pass "Auto-discovered $provider_count provider adapters"
else
    log_fail "Provider adapter discovery" "expected >=4, found $provider_count"
fi

# The base adapter.sh owns shared helpers, NOT the provider contract.
BASE_FNS=(adapter_auto_detect adapter_load adapter_compute_exit adapter_format_comment)
missing_base=""
for fn in "${BASE_FNS[@]}"; do
    if ! grep -qE "^${fn}\(\)" "$ADAPTER_BASE"; then
        missing_base="$missing_base $fn"
    fi
done
if [[ -z "$missing_base" ]]; then
    log_pass "adapter.sh base defines all shared helpers"
else
    log_fail "adapter.sh base missing helpers" "${missing_base# }"
fi

# =============================================================================
# 11. Exit-code delegation parity
# -----------------------------------------------------------------------------
# Exit semantics (0 clean / 1 warnings / 2 violations) are contract-critical.
# Every provider must route adapter_exit through the base adapter_compute_exit
# instead of reimplementing the 0/1/2 logic and drifting.
# =============================================================================
echo ""
echo "=== Exit-Code Delegation Parity ==="

for pfile in "$ADAPTER_DIR"/*.sh; do
    pname="$(basename "$pfile" .sh)"
    [[ "$pname" == "adapter" ]] && continue
    if sed -n '/^adapter_exit()/,/^}/p' "$pfile" | grep -q 'adapter_compute_exit'; then
        log_pass "$pname.sh adapter_exit delegates to adapter_compute_exit"
    else
        log_fail "$pname.sh adapter_exit divergent" "must call adapter_compute_exit"
    fi
done

# =============================================================================
# Summary
# =============================================================================
echo ""
echo "=== Shipped template hardening (supply chain) ==="

TEMPLATE="$ROOT_DIR/ci/templates/craftsman-quality-gate.yml"

# Every action must be pinned to a 40-char commit SHA. A mutable tag lets an
# attacker who compromises the action repository run code in every user's
# pipeline with their GITHUB_TOKEN.
UNPINNED=$(grep -oE "uses: [^@]+@[^ ]+" "$TEMPLATE" | grep -vE "@[0-9a-f]{40}" || true)
if [[ -z "$UNPINNED" ]]; then
    log_pass "every action in the shipped template is pinned to a commit SHA"
else
    log_fail "unpinned action in shipped template" "$UNPINNED"
fi

# The template must declare its own permissions: inheriting the repository
# default can mean read/write on everything.
if grep -q "^permissions:" "$TEMPLATE"; then
    log_pass "shipped template declares explicit permissions"
else
    log_fail "template permissions" "no permissions block: inherits repository default"
fi

if grep -qE "^\s+contents: read" "$TEMPLATE"; then
    log_pass "shipped template grants read-only access to contents"
else
    log_fail "template least privilege" "contents is not read-only"
fi

# pull_request_target on a quality gate would expose secrets to fork PRs.
if ! grep -q "pull_request_target" "$TEMPLATE"; then
    log_pass "shipped template avoids pull_request_target"
else
    log_fail "dangerous trigger" "pull_request_target exposes secrets to forks"
fi

echo ""
echo "=== Bitbucket reports a failure the API can accept ==="

# An unreadable report must still reach the commit as FAILED. A negative
# sentinel read well to a human, but the Reports API is not documented to
# accept one in a NUMBER field, and a rejected report is a verdict that never
# arrives: worse than the green gate this path exists to prevent.
if ! grep -qE '(violations|warnings|files_scanned)=-1' "$ROOT_DIR/ci/adapters/bitbucket.sh"; then
    log_pass "no negative value is sent to a Bitbucket NUMBER field"
else
    log_fail "unaccepted payload" "a negative sentinel risks the report being rejected"
fi

if grep -qE '[Dd][Ee][Tt][Aa][Ii][Ll][Ss]="Craftsman gate FAILED' "$ROOT_DIR/ci/adapters/bitbucket.sh"; then
    log_pass "the unreadable case carries its reason in the free-form details field"
else
    log_fail "silent failure" "FAILED is reported with no reason a human can read"
fi

test_summary
