#!/usr/bin/env bash
# =============================================================================
# Inherited debt reports; new debt blocks.
#
# The structural ratchet already answered "is this file worse than it was" for
# complexity and size. This is the same question for rules, and it is the half
# whose absence made the plugin unusable on a codebase with history: measured
# on a real Symfony application, 98% of files have no `declare(strict_types=1)`
# and 88% are not `final`, so under the default `strict` the first edit to
# nearly every file was refused for code the user did not write.
#
# Both directions are asserted, and the second is the one that matters. A
# baseline that stops blocking everything is easy; a baseline that stops
# blocking everything AND still refuses a newly added violation is the feature.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-rule-baseline.XXXXXX")"
PREV_PWD="$PWD"
cleanup() { cd "$PREV_PWD" || true; rm -rf "$WORK"; }
trap cleanup EXIT

export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export CLAUDE_PLUGIN_DATA="$WORK/data"
mkdir -p "$CLAUDE_PLUGIN_DATA"

echo "=== Rule baseline ==="

REPO="$WORK/repo"
mkdir -p "$REPO/src/Domain"

# The shape a three-year-old codebase actually has: no strict_types, not final.
write_legacy() {
    cat > "$REPO/src/Domain/Legacy.php" <<'PHP'
<?php
namespace App\Domain;
class Legacy {
    public function total($amount) { return $amount * 2; }
}
PHP
}

hook_on() {
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
        "$REPO/src/Domain/Legacy.php" "$REPO" \
        | ( cd "$REPO" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

write_legacy
( cd "$REPO" && git init -q && git add -A ) >/dev/null 2>&1

# --- Before the mark: the gate refuses what the user did not write ------------

before="$(hook_on)"
if echo "$before" | grep -q "BLOCKED"; then
    log_pass "without a baseline, inherited debt blocks (the problem being fixed)"
else
    log_fail "without a baseline, inherited debt blocks" "expected a block, got: $(echo "$before" | head -2)"
fi

# --- Taking the mark ----------------------------------------------------------

baseline_out="$( cd "$REPO" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src 2>&1 )"

if [[ -f "$REPO/.craftsman-baseline.json" ]]; then
    log_pass "craftsman-ci baseline writes the baseline file"
else
    log_fail "craftsman-ci baseline writes the baseline file" "$baseline_out"
fi

# The rule counts and the structural metrics are one row. `ratchet.py init`
# rewrites each row from its own measurement, so folding the counts in BEFORE
# it silently loses them: the first version of this feature printed both
# success lines and produced a baseline with no rules in it at all.
recorded="$(python3 -c "
import json, sys
for line in open(sys.argv[1]):
    line = line.strip().rstrip(',')
    if not line.startswith('{'):
        continue
    row = json.loads(line)
    if row.get('path', '').endswith('Legacy.php'):
        print('%s|%s' % (sorted((row.get('rules') or {}).items()), 'complexity' in row))
" "$REPO/.craftsman-baseline.json" 2>/dev/null)"

assert_contains "the baseline records the rules the file carried" \
    "$recorded" "PHP001"
assert_contains "it records every occurrence, not just the first rule" \
    "$recorded" "PHP002"
assert_contains "the structural metrics survive the fold" "$recorded" "True"

# --- After the mark: the same file reports, and does not block ----------------

after="$(hook_on)"
if echo "$after" | grep -q "BLOCKED"; then
    log_fail "inherited debt no longer blocks" "still blocked: $(echo "$after" | head -2)"
else
    log_pass "inherited debt no longer blocks"
fi

# Reported, not silenced. A gate that hides the debt lies about the state of
# the file; one that blocks on it cannot be used. Neither is the answer.
assert_contains "the finding is still reported" "$after" "PHP001"
assert_contains "and says why it is not blocking" "$after" "already present at the baseline"

# --- The direction that makes it a feature ------------------------------------
#
# The comparison is ordinal: the Nth occurrence of a rule in a file is
# pre-existing when the mark recorded at least N. That gives a real guarantee
# for every rule the validators report per line or per function, which is most
# of them.
#
# It gives a WEAKER one for a rule that fires once per file whatever the file
# contains. PHP002 is one: a file with ten classes and none of them final
# produces exactly one PHP002, so adding an eleventh cannot raise the count and
# cannot be distinguished from the ten that were already there. That limit is
# asserted here rather than hidden, because a reader who assumes otherwise will
# trust the gate for something it does not do.
cat > "$REPO/src/Domain/Legacy.php" <<'PHP'
<?php
namespace App\Domain;
class Legacy {
    public function total($amount) { return $amount * 2; }
}
class Added {
    public function extra($value) { return $value; }
}
PHP

added="$(hook_on)"
if echo "$added" | grep -q "BLOCKED"; then
    log_fail "a file-level rule cannot see a second occurrence" \
        "PHP002 blocked, so the count is per occurrence after all and this note is stale"
else
    log_pass "a file-level rule stays reported, not blocked, when a class is added"
fi

# PHP004 counted once per file up to 4.21. A mark taken then records 1 for a
# file holding two `new DateTime()`; counting per occurrence would read the
# second as new debt and block a file nobody touched (the 4.22.0 regression).
UPGRADE="$WORK/upgrade"
mkdir -p "$UPGRADE/src/Domain"
cat > "$UPGRADE/src/Domain/Clocked.php" <<'PHP'
<?php
declare(strict_types=1);
namespace App\Domain;
final class Clocked {
    public function a(): \DateTime { return new \DateTime(); }
    public function b(): \DateTime { return new \DateTime(); }
}
PHP
( cd "$UPGRADE" && git init -q && git add -A && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src ) >/dev/null 2>&1
python3 - "$UPGRADE/.craftsman-baseline.json" <<'PY'
import json, sys
path = sys.argv[1]
out = []
for line in open(path):
    body = line.strip().rstrip(",")
    if body.startswith("{") and "Clocked.php" in body:
        row = json.loads(body)
        row.setdefault("rules", {})["PHP004"] = 1
        line = line.replace(body, json.dumps(row))
    out.append(line)
open(path, "w").write("".join(out))
PY
upgraded="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$UPGRADE/src/Domain/Clocked.php" "$UPGRADE" \
    | ( cd "$UPGRADE" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
if echo "$upgraded" | grep -q "BLOCKED"; then
    log_fail "a mark from before 4.22 does not block the DateTimes it already held" \
        "$(echo "$upgraded" | grep -m2 -E 'BLOCKED|PHP004')"
else
    log_pass "a mark from before 4.22 does not block the DateTimes it already held"
fi

# A rule that DOES count per occurrence keeps the full guarantee. PY004 fires
# once per bare except, so a second one is a second count and blocks.
mkdir -p "$REPO/src/py"
cat > "$REPO/src/py/legacy.py" <<'PY_SRC'
def one():
    try:
        pass
    except:
        pass
PY_SRC
( cd "$REPO" && git add -A ) >/dev/null 2>&1
# A second mark on the same repository is refused unless it is asked for by
# name, so this one says why: a language was added after the first mark, which
# is exactly the case --re-baseline exists for.
( cd "$REPO" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src \
    --re-baseline --reason "python files added after the first mark" >/dev/null 2>&1 )

py_hook() {
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
        "$REPO/src/py/legacy.py" "$REPO" \
        | ( cd "$REPO" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

py_before="$(py_hook)"
if echo "$py_before" | grep -q "BLOCKED"; then
    log_fail "the recorded bare except no longer blocks" "$(echo "$py_before" | head -2)"
else
    log_pass "the recorded bare except no longer blocks"
fi

cat > "$REPO/src/py/legacy.py" <<'PY_SRC'
def one():
    try:
        pass
    except:
        pass


def two():
    try:
        pass
    except:
        pass
PY_SRC
py_after="$(py_hook)"
if echo "$py_after" | grep -q "BLOCKED"; then
    log_pass "a SECOND bare except in the same file still blocks"
else
    log_fail "a SECOND bare except in the same file still blocks" \
        "the ordinal comparison let it through: $(echo "$py_after" | head -3)"
fi

# --- And a file nobody photographed is unaffected ------------------------------

mkdir -p "$REPO/src/Domain/New"
cat > "$REPO/src/Domain/New/Fresh.php" <<'PHP'
<?php
namespace App\Domain\New;
class Fresh {
    public function run($value) { return $value; }
}
PHP
fresh="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$REPO/src/Domain/New/Fresh.php" "$REPO" \
    | ( cd "$REPO" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
if echo "$fresh" | grep -q "BLOCKED"; then
    log_pass "a file with no recorded mark still blocks"
else
    log_fail "a file with no recorded mark still blocks" \
        "an unphotographed file was let through: $(echo "$fresh" | head -2)"
fi

# --- The lookup itself ---------------------------------------------------------

lookup="$( cd "$REPO" && python3 "$ROOT_DIR/hooks/lib/rule_baseline.py" get \
    "src/Domain/Legacy.php" PHP002 2>/dev/null )"
if [[ "$lookup" == "1" ]]; then
    log_pass "rule_baseline get returns the recorded count"
else
    log_fail "rule_baseline get returns the recorded count" "got '$lookup', expected 1"
fi

unknown="$( cd "$REPO" && python3 "$ROOT_DIR/hooks/lib/rule_baseline.py" get \
    "src/Domain/Legacy.php" NOSUCH001 2>/dev/null )"
if [[ "$unknown" == "0" ]]; then
    log_pass "an unrecorded rule reads as zero, so it blocks"
else
    log_fail "an unrecorded rule reads as zero" "got '$unknown'"
fi

# --- The baseline must not become a way around the ratchet ---------------------
#
# `ratchet.py init` refuses to re-photograph a file without an explicit
# --reason, which is what makes ADR-0025 a one-way ratchet. This subcommand
# supplies the canonical reason itself, so pointed at a single file it turned
# that into a two-way door AND recorded a reason that is false the second time.
RATCHET_GUARD="$WORK/guard"
mkdir -p "$RATCHET_GUARD/src"
printf '<?php\nclass A { public function x() { return 1; } }\n' > "$RATCHET_GUARD/src/A.php"
( cd "$RATCHET_GUARD" && git init -q && git add -A ) >/dev/null 2>&1

guard_out="$( cd "$RATCHET_GUARD" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src/A.php 2>&1 )"
guard_code=0
( cd "$RATCHET_GUARD" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src/A.php >/dev/null 2>&1 ) || guard_code=$?

if [[ "$guard_code" -ne 0 ]]; then
    log_pass "baseline refuses a single file, so the ratchet guard still stands"
else
    log_fail "baseline refuses a single file" "it accepted one and re-photographed it"
fi

assert_contains "and it says how to re-mark one file on purpose" \
    "$guard_out" "ratchet.py init"

# A directory is the unit of a baseline, and that still works.
dir_code=0
( cd "$RATCHET_GUARD" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 ) || dir_code=$?
if [[ "$dir_code" -eq 0 ]]; then
    log_pass "a directory is still accepted"
else
    log_fail "a directory is still accepted" "exit $dir_code"
fi

# --- The two front-ends agree, which is the whole point of one engine ----------
#
# The first version of this feature lived in post-write-check.sh alone. The
# hook then reported without blocking while `craftsman-ci` refused the same
# file: a change that passes at the keyboard and fails in the pipeline, which
# is exactly the drift the parity tests exist to prevent. The decision moved
# into rules-engine.sh so both front-ends inherit it, and this asserts they do.
PARITY="$WORK/parity"
mkdir -p "$PARITY/src"
cat > "$PARITY/src/Legacy.php" <<'PHP'
<?php
namespace App;
class Legacy {
    public function total($amount) { return $amount * 2; }
}
PHP
( cd "$PARITY" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$PARITY" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )

parity_hook="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$PARITY/src/Legacy.php" "$PARITY" \
    | ( cd "$PARITY" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
parity_ci="$( cd "$PARITY" && bash "$ROOT_DIR/ci/craftsman-ci.sh" src 2>&1 )"

hook_blocks=no; echo "$parity_hook" | grep -q "BLOCKED" && hook_blocks=yes
ci_blocks=no; echo "$parity_ci" | grep -qE "^x [1-9]" && ci_blocks=yes

if [[ "$hook_blocks" == "$ci_blocks" ]]; then
    log_pass "the hook and the pipeline agree on a baselined file (both: blocks=$hook_blocks)"
else
    log_fail "the hook and the pipeline agree on a baselined file" \
        "hook blocks=$hook_blocks, ci blocks=$ci_blocks"
fi

assert_contains "and the pipeline says why it is not blocking, like the hook" \
    "$parity_ci" "already present at the baseline"

# --- Four ways the mark was read for the wrong file, or not at all -------------
#
# Every one of these ended the same way: recorded debt reported as new, a red
# build on code the user did not write, and nothing in the output saying the
# baseline had been missed. Each is asserted here because each was silent.
REACH="$WORK/reach"
mkdir -p "$REACH/bin" "$REACH/src/sub"
cat > "$REACH/src/Legacy.php" <<'PHP'
<?php
namespace App;
class Legacy {
    public function total($amount) { return $amount * 2; }
}
PHP
cp "$REACH/src/Legacy.php" "$REACH/src/sub/Deep.php"
( cd "$REACH" && git init -q && git add -A ) >/dev/null 2>&1
ln -sf "$ROOT_DIR/ci/craftsman-ci.sh" "$REACH/bin/craftsman-ci"

# 1. Reached through a symlink. `bin/craftsman-ci -> ../ci/craftsman-ci.sh` is
#    the ordinary way to put this on a PATH, and the unresolved dirname sent the
#    helper lookups to bin/, where nothing lives: the command printed its two
#    success lines and wrote no baseline at all.
( cd "$REACH" && bash bin/craftsman-ci baseline src >/dev/null 2>&1 )
if [[ -s "$REACH/.craftsman-baseline.json" ]]; then
    log_pass "invoked through a symlink, the baseline is still written"
else
    log_fail "invoked through a symlink, the baseline is still written" \
        "no .craftsman-baseline.json after baseline through bin/craftsman-ci"
fi

# 2. Overlapping roots. `craftsman-ci src src/sub` is an ordinary thing to type.
#    The occurrence counter had no caller resetting it, so the second pass over
#    a file read its own recorded debt as one occurrence too many and failed the
#    build. The file was also counted twice in "in N file(s)".
overlap="$( cd "$REACH" && bash bin/craftsman-ci src src/sub 2>&1 )"
if echo "$overlap" | grep -qE "^x [1-9]"; then
    log_fail "overlapping scan roots do not turn recorded debt into a violation" \
        "$(echo "$overlap" | grep -E '^x ')"
else
    log_pass "overlapping scan roots do not turn recorded debt into a violation"
fi
assert_contains "and the same file is not counted twice" "$overlap" "in 2 file(s)"

# 3. Run from a subdirectory. The anchor was the working directory, so a
#    pipeline doing `cd packages/api && craftsman-ci src` looked for the mark
#    beside itself, found none, and reported every recorded violation as new.
sub_out="$( cd "$REACH/src" && bash "$REACH/bin/craftsman-ci" Legacy.php 2>&1 )"
if echo "$sub_out" | grep -qE "^x [1-9]"; then
    log_fail "the mark is found from a subdirectory" \
        "$(echo "$sub_out" | grep -E '^x ')"
else
    log_pass "the mark is found from a subdirectory"
fi

# The anchor is what makes that work, so pin it in both directions: forcing the
# old behaviour must bring the failure back, or this test proves nothing.
old_anchor="$( cd "$REACH/src" && CRAFTSMAN_PROJECT_ROOT="$REACH/src" \
    bash "$REACH/bin/craftsman-ci" Legacy.php 2>&1 )"
if echo "$old_anchor" | grep -qE "^x [1-9]"; then
    log_pass "and anchoring on the working directory brings the failure back"
else
    log_fail "and anchoring on the working directory brings the failure back" \
        "the guardrail was never seen red: $(echo "$old_anchor" | tail -1)"
fi

# 4. An explicit promotion outranks the mark. Writing a rule id down by name in
#    .craft-rules.yml is a decision about this repository; staying advisory
#    because the file was marked is a setting silently ignored.
printf 'rules:\n  PHP001: block\n' > "$REACH/.craft-rules.yml"
promoted="$( cd "$REACH" && bash bin/craftsman-ci src 2>&1 )"
if echo "$promoted" | grep -qE "^x [1-9]"; then
    log_pass "an explicit promotion still blocks a recorded violation"
else
    log_fail "an explicit promotion still blocks a recorded violation" \
        "$(echo "$promoted" | tail -1)"
fi
rm -f "$REACH/.craft-rules.yml"

promoted_off="$( cd "$REACH" && bash bin/craftsman-ci src 2>&1 )"
if echo "$promoted_off" | grep -qE "^x [1-9]"; then
    log_fail "and without it the same file is pardoned again" \
        "$(echo "$promoted_off" | tail -1)"
else
    log_pass "and without it the same file is pardoned again"
fi

# 5. A zone is not a naming (CR-439). `zone: clean` resolves PHP001 as strict
#    does, and so does a clean profile entry, but neither is a human writing
#    the rule id down for this directory: recorded debt stays pardoned.
printf 'zone: clean\n' > "$REACH/.craft-rules.yml"
zoned="$( cd "$REACH" && bash bin/craftsman-ci src 2>&1 )"
if echo "$zoned" | grep -qE "^x [1-9]"; then
    log_fail "a clean zone still pardons a recorded violation" "$(echo "$zoned" | grep -E '^x ')"
else
    log_pass "a clean zone still pardons a recorded violation"
fi
printf 'zones:\n  clean:\n    PHP001: block\n' > "$REACH/.craft-config.yml"
profiled="$( cd "$REACH" && bash bin/craftsman-ci src 2>&1 )"
if echo "$profiled" | grep -qE "^x [1-9]"; then
    log_fail "and so does a clean profile entry naming the rule" "$(echo "$profiled" | grep -E '^x ')"
else
    log_pass "and so does a clean profile entry naming the rule"
fi
assert_contains "and the pardoned finding names its zone" "$profiled" "[clean zone: hold the strict rules]"
rm -f "$REACH/.craft-rules.yml" "$REACH/.craft-config.yml"

# --- A path is not a regex, and the suite has to be able to see that ----------
#
# The occurrence counter keyed a `grep -c` on the path itself, so `[` opened a
# character class and `app/[slug]/page.tsx` never matched itself: the count came
# back 0 for every occurrence and every finding in such a file was pardoned as
# its own first one. The fix was one flag; it had no guardrail, and a review
# proved it by putting the defect back and watching the suite stay green. No
# fixture in the repository used a metacharacter path.
META="$WORK/meta"
mkdir -p "$META/src/[slug]"
printf 'def one():\n    try:\n        pass\n    except:\n        pass\n' > "$META/src/[slug]/page.py"
( cd "$META" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$META" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )

meta_hook() {
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
        "$META/src/[slug]/page.py" "$META" \
        | ( cd "$META" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

meta_marked="$(meta_hook)"
if echo "$meta_marked" | grep -q "BLOCKED"; then
    log_fail "a metacharacter path finds its mark" "$(echo "$meta_marked" | head -2)"
else
    log_pass "a metacharacter path finds its mark"
fi

# The assertion that actually holds the fix. The one above stays green with the
# defect reintroduced, because pardoning everything looks exactly like
# pardoning the right thing until a second occurrence arrives.
printf 'def two():\n    try:\n        pass\n    except:\n        pass\n' >> "$META/src/[slug]/page.py"
meta_second="$(meta_hook)"
if echo "$meta_second" | grep -q "BLOCKED"; then
    log_pass "and a SECOND occurrence under it still blocks"
else
    log_fail "and a SECOND occurrence under it still blocks" \
        "the count came back 0, so every finding in this file is pardoned"
fi

# --- The default has to reach the gate, not just the banner --------------------
#
# `config_default_strictness` was consumed by `config_strictness` alone, which
# only feeds the session line and the verify command. `rules_init` seeded the
# literal `strict`, so a repository with history was TOLD `moderate` and still
# had every write resolved under `strict`. A setting two surfaces disagree
# about is worse than no setting, and no test caught it because every existing
# case wrote `strictness:` into `.craft-config.yml` explicitly.
GATE="$WORK/gate"
mkdir -p "$GATE/src"
( cd "$GATE" && git init -q && for i in $(seq 1 25); do git commit -q --allow-empty -m "c$i"; done ) >/dev/null 2>&1

# The one place the ambient default is the subject, so the pin the shared
# helpers apply is cleared here and nowhere else.
gate_severity() {
    ( cd "$1" && CLAUDE_PLUGIN_OPTION_strictness="" bash -c "source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init . ${2:-} >/dev/null 2>&1; rules_severity_for_file src/X.php ${3}" )
}

aged_php002="$(gate_severity "$GATE" "" PHP002)"
if [[ "$aged_php002" == "warn" ]]; then
    log_pass "with history and no config, the gate itself resolves moderate"
else
    log_fail "with history and no config, the gate itself resolves moderate" \
        "PHP002 resolved to '$aged_php002'"
fi

# Moderate is not a weaker gate for a boundary or for a secret, and this is the
# path where that carve-out actually has to hold.
for pair in LAYER001 SEC001; do
    got="$(gate_severity "$GATE" "" "$pair")"
    if [[ "$got" == "block" ]]; then
        log_pass "and $pair still blocks under the seeded moderate"
    else
        log_fail "and $pair still blocks under the seeded moderate" "got '$got'"
    fi
done

FRESH="$WORK/gate-fresh"
mkdir -p "$FRESH/src"
( cd "$FRESH" && git init -q && git commit -q --allow-empty -m one ) >/dev/null 2>&1
fresh_php002="$(gate_severity "$FRESH" "" PHP002)"
if [[ "$fresh_php002" == "block" ]]; then
    log_pass "a new repository still resolves strict at the gate"
else
    log_fail "a new repository still resolves strict at the gate" "got '$fresh_php002'"
fi

# A seed loses to anything declared, wherever it is declared. The merge used to
# let a global override only the literal `strict`, so a seeded `moderate` would
# have silently outranked a global `strictness: strict`.
GLOBAL="$WORK/gate-global"
mkdir -p "$GLOBAL"
printf 'strictness: strict\n' > "$GLOBAL/.craft-config.yml"
global_wins="$(gate_severity "$GATE" "$GLOBAL" PHP002)"
if [[ "$global_wins" == "block" ]]; then
    log_pass "a global strictness still outranks the seeded default"
else
    log_fail "a global strictness still outranks the seeded default" "got '$global_wins'"
fi

printf 'strictness: relaxed\n' > "$GATE/.craft-config.yml"
project_wins="$(gate_severity "$GATE" "$GLOBAL" PHP002)"
if [[ "$project_wins" == "warn" ]]; then
    log_pass "and an explicit project strictness outranks both"
else
    log_fail "and an explicit project strictness outranks both" "got '$project_wins'"
fi
rm -f "$GATE/.craft-config.yml"

# --- The mark is taken once, and never rises on its own ------------------------
#
# The subcommand supplies its own reason, "the state this repository arrived
# in", which is true once and false every time after. Run twice, or wired into
# CI, it would adopt the current state as inherited and pardon everything
# written since.
TWICE="$WORK/twice"
mkdir -p "$TWICE/src"
printf 'def one():\n    try:\n        pass\n    except:\n        pass\n' > "$TWICE/src/a.py"
( cd "$TWICE" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$TWICE" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )

second_code=0
second_out="$( cd "$TWICE" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src 2>&1 )" || second_code=$?
if [[ "$second_code" -ne 0 ]]; then
    log_pass "a second baseline run is refused"
else
    log_fail "a second baseline run is refused" "exit 0: $second_out"
fi
assert_contains "and it says how to re-mark on purpose" "$second_out" "--re-baseline"

reason_code=0
( cd "$TWICE" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src --re-baseline >/dev/null 2>&1 ) || reason_code=$?
if [[ "$reason_code" -ne 0 ]]; then
    log_pass "and a re-mark without a reason is refused too"
else
    log_fail "and a re-mark without a reason is refused too" "exit 0"
fi

# Even asked for by name, an existing count goes down and never up. Two more
# bare excepts, then a deliberate re-mark: the recorded count stays 1.
printf 'def two():\n    try:\n        pass\n    except:\n        pass\n    try:\n        pass\n    except:\n        pass\n' >> "$TWICE/src/a.py"
( cd "$TWICE" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src \
    --re-baseline --reason "deliberate" >/dev/null 2>&1 )
remarked="$( cd "$TWICE" && python3 "$ROOT_DIR/hooks/lib/rule_baseline.py" get src/a.py PY004 )"
if [[ "$remarked" == "1" ]]; then
    log_pass "a deliberate re-mark still does not raise a recorded count"
else
    log_fail "a deliberate re-mark still does not raise a recorded count" \
        "PY004 recorded as '$remarked', so new debt was absorbed as inherited"
fi

# --- The anchor stops at the repository ----------------------------------------
#
# The walk looked for a baseline before looking for the `.git`, so a stray
# `.craftsman-baseline.json` in a workspace directory or in $HOME outranked the
# project root: this repository's marks were written into another tree's file,
# keyed against an anchor outside the project.
STRAY="$WORK/stray"
mkdir -p "$STRAY/repo/src"
printf '[]\n' > "$STRAY/.craftsman-baseline.json"
( cd "$STRAY/repo" && git init -q ) >/dev/null 2>&1
anchored="$( cd "$STRAY/repo/src" && python3 -c "import sys; sys.path.insert(0, '$ROOT_DIR/hooks/lib'); import ratchet; print(ratchet.project_root())" )"
if [[ "$anchored" == *"/repo" ]]; then
    log_pass "a baseline above the repository does not become the anchor"
else
    log_fail "a baseline above the repository does not become the anchor" \
        "anchored on '$anchored'"
fi

# --- The two halves must not cancel each other out ----------------------------
#
# Measured by an adversarial run: under `moderate` only LAYER* and SEC* block,
# SEC* is exempt from the baseline by design, so on any repository past 20
# commits the whole mechanism was inert and a brand new file full of violations
# passed with warnings. Taking the mark is the measurement that makes `strict`
# survivable, so taking it is what buys `strict` back.
BUYS="$WORK/buys"
mkdir -p "$BUYS/src"
printf '<?php\nclass Old { public function setX($v) { $this->x = $v; } }\n' > "$BUYS/src/Old.php"
( cd "$BUYS" && git init -q && for i in $(seq 1 25); do git commit -q --allow-empty -m "c$i"; done ) >/dev/null 2>&1
( cd "$BUYS" && git add -A ) >/dev/null 2>&1

unmarked_default="$( cd "$BUYS" && CLAUDE_PLUGIN_OPTION_strictness="" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness" )"
if [[ "$unmarked_default" == "moderate" ]]; then
    log_pass "a repository with history and no mark defaults to moderate"
else
    log_fail "a repository with history and no mark defaults to moderate" "got '$unmarked_default'"
fi

# Setup writes its file before Step D takes the mark, so it judges strictness
# as it will be once the mark is taken (CR-445), through the same function.
once_marked="$( cd "$BUYS" && CLAUDE_PLUGIN_OPTION_strictness="" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness_once_marked" )"
if [[ "$once_marked" == "strict" ]]; then
    log_pass "the same unmarked repository defaults to strict once marked"
else
    log_fail "the same unmarked repository defaults to strict once marked" "got '$once_marked'"
fi

( cd "$BUYS" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )
marked_default="$( cd "$BUYS" && CLAUDE_PLUGIN_OPTION_strictness="" bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness" )"
if [[ "$marked_default" == "strict" ]]; then
    log_pass "and taking the mark buys strict back"
else
    log_fail "and taking the mark buys strict back" \
        "got '$marked_default', so the baseline is inert under the default"
fi

printf '<?php\nclass BrandNew { public function setY($v) { $this->y = $v; } }\n' > "$BUYS/src/BrandNew.php"
new_debt="$( cd "$BUYS" && CLAUDE_PLUGIN_OPTION_strictness="" bash "$ROOT_DIR/ci/craftsman-ci.sh" src 2>&1 )"
if echo "$new_debt" | grep -qE "^x [1-9]"; then
    log_pass "so a file written after the mark still blocks under the default"
else
    log_fail "so a file written after the mark still blocks under the default" \
        "$(echo "$new_debt" | tail -1)"
fi

# --- The guard cannot be walked past, and a mark cannot grow in silence -------
#
# `craftsman-ci baseline nope .` made the guard's `cd` fail, left its variable
# empty, and sailed through: exit 0, the success banner, and every violation
# written since the first mark adopted as inherited.
bogus_code=0
( cd "$BUYS" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline nope . >/dev/null 2>&1 ) || bogus_code=$?
if [[ "$bogus_code" -ne 0 ]]; then
    log_pass "a path that does not exist does not walk past the guard"
else
    log_fail "a path that does not exist does not walk past the guard" "exit 0"
fi

# A file written after the mark has no rule row, and `min()` cannot protect a
# row that is not there. `ratchet.py init` runs first and gives it a structural
# row, so the test has to be about the `rules` key and not about the entry.
remark_out="$( cd "$BUYS" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src \
    --re-baseline --reason "adopting the new file on purpose" 2>&1 )"
assert_contains "a deliberate re-mark says what it absorbs" \
    "$remark_out" "written since the mark"
assert_contains "and names the file" "$remark_out" "BrandNew.php"

# --- Two spellings of one path are one path ------------------------------------
for form in "src" "./src src" ". src"; do
    counted="$( cd "$BUYS" && bash "$ROOT_DIR/ci/craftsman-ci.sh" $form 2>&1 | grep -oE "in [0-9]+ file" | tail -1 )"
    if [[ "$counted" == "in 2 file" ]]; then
        log_pass "craftsman-ci $form scans each file once"
    else
        log_fail "craftsman-ci $form scans each file once" "$counted"
    fi
done

# --- A committed artifact carries no machine paths -----------------------------
OUTSIDE="$WORK/outside"
mkdir -p "$OUTSIDE"
printf '<?php\nclass Out { public function setQ($v) { $this->q = $v; } }\n' > "$OUTSIDE/Out.php"
( cd "$BUYS" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src "$OUTSIDE" \
    --re-baseline --reason "a directory outside the project" >/dev/null 2>&1 )
if grep -q '"path":"/' "$BUYS/.craftsman-baseline.json"; then
    log_fail "a file outside the project is not recorded" \
        "an absolute path reached the committed baseline"
else
    log_pass "a file outside the project is not recorded"
fi

# --- Whose promotion outranks the mark -----------------------------------------
#
# A `PHP001: block` in ~/.claude/.craft-config.yml is a preference across every
# repository on the machine, and it silently turned the mark off in all of them.
GLOBAL_PROMO="$WORK/global-promo"
mkdir -p "$GLOBAL_PROMO"
printf 'rules:\n  PHP001: block\n' > "$GLOBAL_PROMO/.craft-config.yml"
if ( cd "$BUYS" && bash -c "source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init . '$GLOBAL_PROMO' >/dev/null 2>&1; rules_severity_is_explicit src/Old.php PHP001" ); then
    log_fail "a global promotion does not outrank the mark" "it did"
else
    log_pass "a global promotion does not outrank the mark"
fi
printf 'rules:\n  PHP001: block\n' > "$BUYS/.craft-rules.yml"
if ( cd "$BUYS" && bash -c "source '$ROOT_DIR/hooks/lib/rules-engine.sh'; rules_init . >/dev/null 2>&1; rules_severity_is_explicit src/Old.php PHP001" ); then
    log_pass "and this repository's own promotion still does"
else
    log_fail "and this repository's own promotion still does" "it did not"
fi
rm -f "$BUYS/.craft-rules.yml"

# --- The verdict does not depend on where the shell is -------------------------
#
# A repository holding another repository with its own mark answered "blocked"
# from one directory and "clean" from the other, because the anchor was the
# working directory. It is the file's own directory now.
NESTED="$WORK/nested"
mkdir -p "$NESTED/libs/mod/src"
( cd "$NESTED" && git init -q ) >/dev/null 2>&1
printf 'def one():\n    try:\n        pass\n    except:\n        pass\n' > "$NESTED/libs/mod/src/m.py"
( cd "$NESTED/libs/mod" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$NESTED/libs/mod" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )
inner="$( cd "$NESTED/libs/mod" && bash "$ROOT_DIR/ci/craftsman-ci.sh" src 2>&1 | grep -cE "^x [1-9]" )"
outer="$( cd "$NESTED" && bash "$ROOT_DIR/ci/craftsman-ci.sh" libs/mod/src 2>&1 | grep -cE "^x [1-9]" )"
if [[ "$inner" == "$outer" ]]; then
    log_pass "a nested repository's mark reads the same from both directories"
else
    log_fail "a nested repository's mark reads the same from both directories" \
        "inner blocked=$inner, outer blocked=$outer"
fi

# --- The two front-ends agree on a file-level ignore ---------------------------
#
# `file_has_ignore` was defined in the pipeline and never called: the hook
# suppressed the finding at the keyboard while the build went red on it.
IGN="$WORK/ignore-parity"
mkdir -p "$IGN/src"
printf '<?php\n// craftsman-ignore: PHP002\nclass Ign { public function go() { return 1; } }\n' > "$IGN/src/Ign.php"
( cd "$IGN" && git init -q && git add -A ) >/dev/null 2>&1
ign_ci="$( cd "$IGN" && bash "$ROOT_DIR/ci/craftsman-ci.sh" src 2>&1 )"
ign_hook="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$IGN/src/Ign.php" "$IGN" | ( cd "$IGN" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
ci_php002=no; echo "$ign_ci" | grep -q "PHP002" && ci_php002=yes
hook_php002=no; echo "$ign_hook" | grep -q "PHP002" && hook_php002=yes
if [[ "$ci_php002" == "no" && "$hook_php002" == "no" ]]; then
    log_pass "a file-level craftsman-ignore is honoured by both front-ends"
else
    log_fail "a file-level craftsman-ignore is honoured by both front-ends" \
        "ci reports PHP002=$ci_php002, hook reports PHP002=$hook_php002"
fi

# --- What the committed artifact must not become -------------------------------
#
# A mark that records SEC001 is a map of where this repository keeps its
# credentials, one line per path, committed and cloned by everyone. The lookup
# ignores those rules anyway, so recording them was worse than useless.
NOSEC="$WORK/nosec"
mkdir -p "$NOSEC/src" "$NOSEC/vendor/acme"
SEC_PREFIX2="sk"; SEC_ENV2="live"
printf '<?php\nclass K { private const KEY = "%s_%s_4eC39HqLyjWDarjtT1zdp7dc"; }\n' \
    "$SEC_PREFIX2" "$SEC_ENV2" > "$NOSEC/src/K.php"
printf '<?php\nclass Junk { public function setJ($v) { $this->j = $v; } }\n' > "$NOSEC/vendor/acme/Junk.php"
( cd "$NOSEC" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$NOSEC" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline . >/dev/null 2>&1 )

if grep -q "SEC001" "$NOSEC/.craftsman-baseline.json"; then
    log_fail "a secret's location is not written into the baseline" \
        "SEC001 recorded, so the artifact maps the credentials"
else
    log_pass "a secret's location is not written into the baseline"
fi

# The structural half and the rule half walk the same tree, or the file holds
# rows nobody can act on: `vendor/acme/Junk.php` had a structural mark and no
# rule mark.
if grep -q "vendor/" "$NOSEC/.craftsman-baseline.json"; then
    log_fail "a dependency tree is in neither half of the mark" \
        "a vendor/ row reached the baseline"
else
    log_pass "a dependency tree is in neither half of the mark"
fi

# One list, two languages. The shell answers the lookup and Python writes the
# file, so a rule dropped from one and kept in the other reopens the hole.
py_never="$(grep -c 'rule.startswith("SEC") or rule == "RATCHET001"' "$ROOT_DIR/hooks/lib/rule_baseline.py")"
sh_never="$(grep -c 'SEC\*|RATCHET001' "$ROOT_DIR/hooks/lib/rule-baseline.sh")"
if [[ "$py_never" -ge 1 && "$sh_never" -ge 1 ]]; then
    log_pass "the never-held list says the same thing on both sides"
else
    log_fail "the never-held list says the same thing on both sides" \
        "python=$py_never shell=$sh_never"
fi

# --- A relaxed directory does not disarm its neighbours ------------------------
#
# `rules_severity_is_explicit` treats any named rule as a promotion, and a
# directory override naming a rule to RELAX it is the same syntax. The question
# is whether it reaches the file next door.
RELAX="$WORK/relax"
mkdir -p "$RELAX/src/legacy" "$RELAX/src/other"
for d in legacy other; do
    printf 'def one():\n    try:\n        pass\n    except:\n        pass\n' > "$RELAX/src/$d/a.py"
done
( cd "$RELAX" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$RELAX" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )
printf 'rules:\n  PY004: warn\n' > "$RELAX/src/legacy/.craft-rules.yml"
printf 'def two():\n    try:\n        pass\n    except:\n        pass\n' >> "$RELAX/src/other/a.py"

relax_neighbour="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$RELAX/src/other/a.py" "$RELAX" \
    | ( cd "$RELAX" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
if echo "$relax_neighbour" | grep -q "BLOCKED"; then
    log_pass "a relaxed directory does not disarm the file next door"
else
    log_fail "a relaxed directory does not disarm the file next door" \
        "a new second occurrence went through"
fi

relax_inside="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$RELAX/src/legacy/a.py" "$RELAX" \
    | ( cd "$RELAX" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
if echo "$relax_inside" | grep -q "BLOCKED"; then
    log_fail "and inside it the rule still only reports" "it blocked"
else
    log_pass "and inside it the rule still only reports"
fi

# --- The limit an adversarial review found, asserted rather than hidden --------
#
# The comparison is blind to content: a marked file replaced wholesale by a
# different class violating the same rules comes back as pre-existing debt.
# Hashing the file would catch it and would also turn every legitimate edit
# into a re-mark, which is the behaviour this feature exists to remove. So the
# limit stands, and it is written down in rule-baseline.sh and asserted here,
# because a reader who assumes otherwise will trust the gate for something it
# does not do.
REWRITE="$WORK/rewrite"
mkdir -p "$REWRITE/src"
printf '<?php\nnamespace App;\nclass One { public function a($v) { return $v; } }\n' > "$REWRITE/src/File.php"
( cd "$REWRITE" && git init -q && git add -A ) >/dev/null 2>&1
( cd "$REWRITE" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1 )

printf '<?php\nnamespace App;\nclass Different { public function b($v) { return $v * 3; } }\n' > "$REWRITE/src/File.php"
rewrite_out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$REWRITE/src/File.php" "$REWRITE" \
    | ( cd "$REWRITE" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"

if echo "$rewrite_out" | grep -q "BLOCKED"; then
    log_fail "a wholesale rewrite is not distinguished from the original" \
        "it blocked, so the comparison is content-aware after all and this note is stale"
else
    log_pass "a wholesale rewrite is not distinguished from the original (documented limit)"
fi

baseline_lib_text="$(cat "$ROOT_DIR/hooks/lib/rule-baseline.sh")"
assert_contains "and the limit is written where the next reader will look" \
    "$baseline_lib_text" "blind to content"

# --- What a baseline may never hold back ---------------------------------------
#
# The premise of the mechanism is that inherited debt is paid down on your own
# schedule. A hardcoded secret is not that: it is a live credential, the only
# correct response is to rotate it now, and recording one at the mark would
# have the plugin wave it through on every later edit to that file. Measured
# before the exemption existed: SEC001 was demoted exactly like PHP001.
mkdir -p "$REPO/src/Sec"
# Assembled here rather than written out, so this repository never carries a
# provider-shaped literal. GitHub push protection reads the fixture, not its
# intent, and refused the branch that first shipped this test.
SEC_PREFIX="sk"; SEC_ENV="live"
SEC_FIXTURE_KEY="${SEC_PREFIX}_${SEC_ENV}_4eC39HqLyjWDarjtT1zdp7dc"
cat > "$REPO/src/Sec/Keys.php" <<PHP
<?php
declare(strict_types=1);
final class Keys {
    private const KEY = "${SEC_FIXTURE_KEY}";
    public function query(string \$id): string { return "SELECT id FROM u WHERE id = " . \$id; }
}
PHP
( cd "$REPO" && git add -A ) >/dev/null 2>&1
( cd "$REPO" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src \
    --re-baseline --reason "a secret fixture added after the first mark" >/dev/null 2>&1 )

sec_out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$REPO/src/Sec/Keys.php" "$REPO" \
    | ( cd "$REPO" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"

if echo "$sec_out" | grep -q "BLOCKED"; then
    log_pass "a recorded secret still blocks: security is not debt"
else
    log_fail "a recorded secret still blocks: security is not debt" \
        "SEC001 was held back by the baseline: $(echo "$sec_out" | head -2)"
fi

assert_contains "and it is SEC001 that blocks, not something else" "$sec_out" "SEC001"

# The exemption is a list, and a list is the kind of thing that goes stale.
baseline_lib="$(cat "$ROOT_DIR/hooks/lib/rule-baseline.sh")"
if printf '%s' "$baseline_lib" | grep -qF 'SEC*|RATCHET001'; then
    log_pass "the exemption covers every SEC rule, not one of them"
else
    log_fail "the exemption covers every SEC rule, not one of them" \
        "the case arm no longer matches the SEC prefix"
fi

# --- A repository without a mark pays nothing to be told so --------------------
#
# Most repositories never take a mark, and every blocking finding in them
# started an interpreter plus a dozen forks to learn that nothing was recorded:
# 130ms on a write with three findings, on the path the latency benchmark says
# scales with the debt. The answer now costs no process. Asserted with a shim
# that counts interpreter starts, in both directions: never started without a
# mark, started once a mark exists above the file.
SHIM="$WORK/shim"
mkdir -p "$SHIM"
REAL_PYTHON="$(command -v python3)"
cat > "$SHIM/python3" <<SHIM_EOF
#!/usr/bin/env bash
[[ "\${1##*/}" == "rule_baseline.py" ]] && echo "started" >> "$WORK/py-starts"
exec "$REAL_PYTHON" "\$@"
SHIM_EOF
chmod +x "$SHIM/python3"

UNMARKED="$WORK/unmarked"
mkdir -p "$UNMARKED/src"
printf '<?php\nclass U { public function setA($v) { $this->a = $v; } }\n' > "$UNMARKED/src/U.php"
( cd "$UNMARKED" && git init -q && git add -A ) >/dev/null 2>&1

baseline_probe() {
    ( cd "$UNMARKED" && CRAFTSMAN_PROJECT_ROOT="" PATH="$SHIM:$PATH" bash -c "
        source '$ROOT_DIR/hooks/lib/rules-engine.sh'
        rules_init '$UNMARKED' '$WORK/nohome'
        rules_baseline_holds '$UNMARKED/src/U.php' PHP001 block; echo \"holds=\$?\"
        rules_baseline_holds '$UNMARKED/src/U.php' PHP002 block; echo \"holds=\$?\"
    " 2>/dev/null )
}

rm -f "$WORK/py-starts"
unmarked_out="$(baseline_probe)"
if [[ ! -f "$WORK/py-starts" ]]; then
    log_pass "without a mark anywhere above the file, the interpreter is never started"
else
    log_fail "without a mark anywhere above the file, the interpreter is never started" \
        "$(wc -l < "$WORK/py-starts" | tr -d ' ') start(s)"
fi
assert_contains "and every occurrence is new" "$unmarked_out" "holds=1"

printf '[{"path":"src/U.php","rules":{"PHP001":1}}]\n' > "$UNMARKED/.craftsman-baseline.json"
rm -f "$WORK/py-starts"
marked_out="$(baseline_probe)"
if [[ "$(wc -l < "$WORK/py-starts" 2>/dev/null | tr -d ' ')" == "1" ]]; then
    log_pass "with a mark above the file, the interpreter is consulted once per file"
else
    log_fail "with a mark above the file, the interpreter is consulted once per file" \
        "$(cat "$WORK/py-starts" 2>/dev/null | wc -l | tr -d ' ') start(s)"
fi
assert_contains "and the recorded occurrence holds" "$marked_out" "holds=0"

# The shell walks for the file name the Python side writes; a rename on one
# side would make every mark invisible to the other, silently.
shell_name="$(grep -oE '^_RULE_BASELINE_NAME="[^"]+"' "$ROOT_DIR/hooks/lib/rule-baseline.sh" | cut -d'"' -f2)"
python_name="$(grep -oE '^BASELINE_NAME = "[^"]+"' "$ROOT_DIR/hooks/lib/ratchet.py" | cut -d'"' -f2)"
if [[ -n "$shell_name" && "$shell_name" == "$python_name" ]]; then
    log_pass "rule-baseline.sh walks for the file ratchet.py writes ($shell_name)"
else
    log_fail "rule-baseline.sh walks for the file ratchet.py writes" \
        "shell '$shell_name' vs python '$python_name'"
fi

# --- The setup default that made this necessary --------------------------------
#
# The mapping sent "It is going to production" to `strict`, and a codebase with
# three years of history is in production, so the truthful answer selected the
# setting that refuses most of the repository.
setup_text="$(cat "$ROOT_DIR/skills/setup/SKILL.md")"
# Then setup wrote that `moderate` before Step D took the mark, and the line
# outranked the `strict` the mark buys back (CR-445). The command decides now.
assert_contains "production leaves strictness to the derived default" \
    "$setup_text" "| Going to production | no \`strictness\` line, the derived default (\`strict\` once Step D has taken the mark) |"
assert_contains "and the reason is written down, with the measurement" \
    "$setup_text" "98%"

# The mapping is enforced by a function, not by a model reading a table. That
# distinction is the finding: a decision that opens or closes the front door of
# the gate cannot depend on prose being obeyed.
DEFAULTS="$WORK/defaults"
mkdir -p "$DEFAULTS"
( cd "$DEFAULTS" && git init -q && git commit -q --allow-empty -m one ) >/dev/null 2>&1
fresh_default="$( cd "$DEFAULTS" && bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness" )"
if [[ "$fresh_default" == "strict" ]]; then
    log_pass "a new project still defaults to strict"
else
    log_fail "a new project still defaults to strict" "got '$fresh_default'"
fi
fresh_once_marked="$( cd "$DEFAULTS" && bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness_once_marked" )"
if [[ "$fresh_once_marked" == "strict" ]]; then
    log_pass "and a new project defaults to strict once marked"
else
    log_fail "and a new project defaults to strict once marked" "got '$fresh_once_marked'"
fi

( cd "$DEFAULTS" && for i in $(seq 2 21); do git commit -q --allow-empty -m "c$i"; done ) >/dev/null 2>&1
aged_default="$( cd "$DEFAULTS" && bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_default_strictness" )"
if [[ "$aged_default" == "moderate" ]]; then
    log_pass "a project with history defaults to moderate"
else
    log_fail "a project with history defaults to moderate" "got '$aged_default'"
fi

# An explicit setting always wins: the default is a default, not a ceiling.
printf 'strictness: strict\n' > "$DEFAULTS/.craft-config.yml"
explicit="$( cd "$DEFAULTS" && bash -c "source '$ROOT_DIR/hooks/lib/config.sh'; config_strictness" )"
if [[ "$explicit" == "strict" ]]; then
    log_pass "an explicit strictness still wins over the default"
else
    log_fail "an explicit strictness still wins over the default" "got '$explicit'"
fi

# =============================================================================
# One row, one cadence: debt paid on a green pass stays paid
# =============================================================================
# The structural mark tightens on every green pass (ratchet update); the rule
# counts were written by `craftsman-ci baseline` and never moved again. So a
# file whose debt was paid kept its count, and the next regression to the same
# rule was reported as "already present at the baseline, not blocking" on the
# very write the ratchet refused as a regression: two verdicts, one file, one
# write. Measured on a 62-line function fixed to 7 and regrown to 72.
#
# The green pass now tightens the rule counts to what it observed, so the
# regression that follows is new debt and blocks.
PAID="$WORK/paid"
mkdir -p "$PAID/src/Domain"
paid_hook() {
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
        "$PAID/src/Domain/Paid.php" "$PAID" \
        | ( cd "$PAID" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}
paid_recorded() {
    ( cd "$PAID" && python3 "$ROOT_DIR/hooks/lib/rule_baseline.py" get "src/Domain/Paid.php" "$1" 2>/dev/null )
}
# Eight lines at the mark, so the fix below (which adds the declaration the
# mark lacked) does not grow the file. The ratchet refused a longer file until
# CR-288 retired file_lines; a refused write is not the green pass this
# scenario is about, so the fixture keeps the margin.
cat > "$PAID/src/Domain/Paid.php" <<'PHP'
<?php

namespace App\Domain;

class Paid {
    public function total($amount) { return $amount * 2; }
}

PHP
( cd "$PAID" && git init -q && git add -A && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src ) >/dev/null 2>&1

if [[ "$(paid_recorded PHP001)" == "1" ]]; then
    log_pass "paid: the mark records the inherited PHP001"
else
    log_fail "paid: the mark records the inherited PHP001" "got '$(paid_recorded PHP001)'"
fi

# Write 1: the debt is paid.
cat > "$PAID/src/Domain/Paid.php" <<'PHP'
<?php
declare(strict_types=1);
namespace App\Domain;
final class Paid {
    public function total(int $amount): int { return $amount * 2; }
}
PHP
paid_green="$(paid_hook; echo "rc=$?")"
if echo "$paid_green" | grep -q "rc=0"; then
    log_pass "paid: the clean rewrite passes"
else
    log_fail "paid: the clean rewrite passes" "$(echo "$paid_green" | tail -3)"
fi

if [[ "$(paid_recorded PHP001)" == "0" ]]; then
    log_pass "paid: a green pass tightens the rule count to what it observed (PHP001 1 -> 0)"
else
    log_fail "paid: a green pass tightens the rule count to what it observed" \
        "PHP001 still recorded at '$(paid_recorded PHP001)' after a pass that saw none"
fi

# Write 2: the same debt comes back. It is new now.
cat > "$PAID/src/Domain/Paid.php" <<'PHP'
<?php
namespace App\Domain;
final class Paid {
    public function total(int $amount): int { return $amount * 2; }
}
PHP
paid_back="$(paid_hook; echo "rc=$?")"
if echo "$paid_back" | grep -q "rc=2" && ! echo "$paid_back" | grep -q "already present at the baseline"; then
    log_pass "paid: debt that was paid and comes back blocks as new"
else
    log_fail "paid: debt that was paid and comes back blocks as new" \
        "$(echo "$paid_back" | grep -E 'PHP001|rc=' | head -3)"
fi

# The tightening never raises a count: a rule that fires MORE than recorded on
# a green pass (advisory, so the pass is still green) keeps its recorded count.
PHP003_RECORDED="$(paid_recorded PHP002)"
if [[ "$PHP003_RECORDED" == "0" ]]; then
    log_pass "paid: PHP002 was tightened with PHP001 on the same pass"
else
    log_fail "paid: PHP002 was tightened with PHP001 on the same pass" "got '$PHP003_RECORDED'"
fi

# --- A renamed file keeps its mark ------------------------------------------
# `check` photographs a path it has no row for ("born clean", right for a file
# that did not exist). After `git mv` that made the renamed file re-marked at
# whatever state the first write left it in: a regression adopted as the mark.
# The rename is read from the index, so the row moves and the regression is
# judged against the mark the file had.
( cd "$PAID" && git add -A && git -c user.email=t@t -c user.name=t commit -qm m && git mv src/Domain/Paid.php src/Domain/Moved.php ) >/dev/null 2>&1
# Clean on every rule, so the only finding is the structural one: a blocking
# PHP001 would own the message and hide the warning this assertion reads. The
# regression is a function that gained branches: file length alone is no
# longer ratcheted (CR-288).
cat > "$PAID/src/Domain/Moved.php" <<'PHP'
<?php
declare(strict_types=1);
namespace App\Domain;
final class Moved {
    public function total(int $amount): int
    {
        if ($amount > 100) {
            return $amount * 3;
        }
        if ($amount > 10) {
            return $amount * 2;
        }
        return $amount;
    }
}
PHP
moved_out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"cwd":"%s"}' \
    "$PAID/src/Domain/Moved.php" "$PAID" \
    | ( cd "$PAID" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 ))"
if echo "$moved_out" | grep -q "RATCHET001"; then
    log_pass "paid: a renamed file is judged against the mark it had (RATCHET001 on the regression)"
else
    log_fail "paid: a renamed file is judged against the mark it had" \
        "no RATCHET001: $(echo "$moved_out" | grep -E 'RATCHET|PHP001|BLOCK|WARN' | head -3)"
fi
if grep -q '"src/Domain/Moved.php"' "$PAID/.craftsman-baseline.json" 2>/dev/null \
    && ! grep -q '"src/Domain/Paid.php"' "$PAID/.craftsman-baseline.json" 2>/dev/null; then
    log_pass "paid: the row moved with the file, the old path has none"
else
    log_fail "paid: the row moved with the file, the old path has none" \
        "rows: $(grep -o '"path":"[^"]*"' "$PAID/.craftsman-baseline.json" | tr '\n' ' ')"
fi

test_summary
