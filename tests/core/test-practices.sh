#!/usr/bin/env bash
# =============================================================================
# The practices a project already follows, measured through the gate's own scan
# (CR-438).
#
# `craftsman-helper conventions practices` counts, per language, how many
# scanned files follow each rule a pack owns, and proposes `RULE: block` for a
# rule every measured language follows in 95% of its files, with 10 files in at
# least one of them. It writes nothing and asks nothing.
#
# The unit half feeds hooks/lib/practices.py synthetic inputs, with invented
# languages and packs, so the thresholds are tested on exact shares. The
# integration half runs the helper on PHP repositories built here, each with an
# empty global config directory so this machine's own file plays no part.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

PRACTICES_PY="$ROOT_DIR/hooks/lib/practices.py"
HELPER="$ROOT_DIR/bin/craftsman-helper"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-practices.XXXXXX")"
PREV_PWD="$PWD"
practices_cleanup() { cd "$PREV_PWD" || true; rm -rf "$WORK"; }
trap practices_cleanup EXIT

export CLAUDE_PLUGIN_ROOT="$ROOT_DIR"
export CLAUDE_PLUGIN_DATA="$WORK/data"
mkdir -p "$CLAUDE_PLUGIN_DATA" "$WORK/global"
export CRAFTSMAN_GLOBAL_CONFIG_DIR="$WORK/global"

PROPOSALS="$WORK/proposals.jsonl"
: > "$PROPOSALS"

# Every --json result this file sees is kept, so criterion 12 is checked on
# all of them at the end rather than on one.
keep_proposal() { # <json output>
    printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["proposal"]))' \
        >> "$PROPOSALS" 2>/dev/null
}

json_check() { # <label> <json> <python assertion over d>
    if printf '%s' "$2" | python3 -c "import json,sys; d=json.load(sys.stdin); assert $3" 2>/dev/null; then
        log_pass "$1"
    else
        log_fail "$1" "${2:0:600}"
    fi
}

echo "=== Practices: the fold (synthetic inputs) ==="

# synthetic <dir> <files_by_language as JSON> <findings as JSON list of
# [rule, language, file]>: the three inputs practices.py reads.
synthetic() {
    mkdir -p "$1"
    python3 - "$1" "$2" "$3" <<'PY'
import json, sys
folder, counts, findings = sys.argv[1], json.loads(sys.argv[2]), json.loads(sys.argv[3])
report = {
    "summary": {"files_scanned": sum(counts.values()), "files_by_language": counts},
    "violations": [
        {"rule": rule, "language": language, "file": name, "line": 0,
         "message": "m", "severity": "warning"}
        for rule, language, name in findings
    ],
}
with open(f"{folder}/report.json", "w") as handle:
    json.dump(report, handle)
PY
    printf 'alpha\tpk\nbeta\tpk\ngamma\tother\n' > "$1/languages.tsv"
}

rules_tsv() { # <dir> <rule rows, one per line: id owner current no_outcome text>
    printf '%s\n' "$2" | tr '|' '\t' > "$1/rules.tsv"
}

fold() { # <dir>: the --json result
    python3 "$PRACTICES_PY" "$1/report.json" "$1/rules.tsv" "$1/languages.tsv" --json
}

# 19 of 20 files follow the rule: 95%, proposed.
U="$WORK/u-share-95"
synthetic "$U" '{"alpha": 20}' '[["R1","alpha","a1"]]'
rules_tsv "$U" 'R1|pk|warn|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "19/20 is proposed" "$out" \
    "d['rules'][0]['verdict']=='proposed' and d['rules'][0]['action']=='raise' and d['proposal']=={'R1':'block'}"

# 18 of 20: 90%, broken. Two findings in one file still count one file.
U="$WORK/u-share-90"
synthetic "$U" '{"alpha": 20}' '[["R1","alpha","a1"],["R1","alpha","a1"],["R1","alpha","a2"]]'
rules_tsv "$U" 'R1|pk|block|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "18/20 is not proposed, reason broken" "$out" \
    "d['rules'][0]['verdict']=='not_proposed' and d['rules'][0]['reason']=='broken' and d['rules'][0]['languages'][0]['following']==18 and d['proposal']=={}"

# Two languages of one pack: one perfect, one at 7/12.
U="$WORK/u-two-languages"
synthetic "$U" '{"alpha": 12, "beta": 12}' \
    '[["R1","beta","b1"],["R1","beta","b2"],["R1","beta","b3"],["R1","beta","b4"],["R1","beta","b5"]]'
rules_tsv "$U" 'R1|pk|block|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "a language at 7/12 keeps the rule out, whatever the other does" "$out" \
    "d['rules'][0]['reason']=='broken' and [entry['language'] for entry in d['rules'][0]['languages']]==['alpha','beta'] and d['proposal']=={}"

# An ignored rule is not measured, perfect or broken.
U="$WORK/u-ignored"
synthetic "$U" '{"alpha": 20}' '[["R2","alpha","a1"],["R2","alpha","a2"],["R2","alpha","a3"]]'
rules_tsv "$U" 'R1|pk|ignore|no|rule one text
R2|pk|ignore|no|rule two text'
out=$(fold "$U"); keep_proposal "$out"
json_check "an ignored rule is not_measured, reason ignored, never proposed" "$out" \
    "all(rule['verdict']=='not_measured' and rule['reason']=='ignored' and 'action' not in rule for rule in d['rules']) and len(d['rules'])==2 and d['proposal']=={}"

# Core rules and no_outcome rules are never in the measure.
U="$WORK/u-excluded"
synthetic "$U" '{"alpha": 20}' '[]'
rules_tsv "$U" 'CORE1|core|warn|no|a core rule
NOOUT1|pk|warn|yes|an analyser rule
R1|pk|warn|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "a core rule and a no_outcome rule appear nowhere" "$out" \
    "[rule['rule'] for rule in d['rules']]==['R1'] and d['proposal']=={'R1':'block'}"

# Too few files in every measured language.
U="$WORK/u-too-few"
synthetic "$U" '{"alpha": 9, "beta": 4}' '[]'
rules_tsv "$U" 'R1|pk|warn|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "fewer than 10 files everywhere is too_few_files" "$out" \
    "d['rules'][0]['verdict']=='not_proposed' and d['rules'][0]['reason']=='too_few_files' and d['proposal']=={}"

# A pack none of whose languages was scanned is not measured at all.
U="$WORK/u-absent-pack"
synthetic "$U" '{"alpha": 12}' '[]'
rules_tsv "$U" 'R9|other|warn|no|other pack rule
R1|pk|block|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "a rule whose pack has no scanned language is left out, confirm on block" "$out" \
    "[rule['rule'] for rule in d['rules']]==['R1'] and d['rules'][0]['action']=='confirm' and [entry['language'] for entry in d['rules'][0]['languages']]==['alpha']"

# The shape of --json: keys, thresholds, sorting.
U="$WORK/u-shape"
synthetic "$U" '{"beta": 12, "alpha": 12}' '[]'
rules_tsv "$U" 'R2|pk|warn|no|rule two text
R1|pk|block|no|rule one text'
out=$(fold "$U"); keep_proposal "$out"
json_check "--json carries thresholds, files_by_language, rules and proposal" "$out" \
    "set(d)=={'thresholds','files_by_language','rules','proposal'} and d['thresholds']=={'share':0.95,'min_files':10} and d['files_by_language']=={'alpha':12,'beta':12}"
json_check "--json sorts rules and languages by id, with each documented key" "$out" \
    "[rule['rule'] for rule in d['rules']]==['R1','R2'] and [entry['language'] for entry in d['rules'][0]['languages']]==['alpha','beta'] and set(d['rules'][0])=={'rule','text','current','languages','verdict','action'} and set(d['rules'][0]['languages'][0])=={'language','files','following','share'} and d['rules'][0]['text']=='rule one text'"

echo ""
echo "=== Practices: the command on real repositories ==="

# php_repo <dir> <compliant count> <non-final count>: a Symfony project.
php_repo() {
    local index
    mkdir -p "$1/src"
    printf 'v: 4\nstack: symfony\nstrictness: strict\n' > "$1/.craft-config.yml"
    for ((index = 1; index <= $2; index++)); do
        printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace App;\n\nfinal class Good%s\n{\n}\n' \
            "$index" > "$1/src/Good${index}.php"
    done
    for ((index = 1; index <= $3; index++)); do
        printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace App;\n\nclass Open%s\n{\n}\n' \
            "$index" > "$1/src/Open${index}.php"
    done
}

tree_sums() { # <dir>: every file and its checksum, sorted
    (cd "$1" && find . -type f -print0 | sort -z | xargs -0 shasum)
}

run_practices() { # <dir> [args...]: stdout, stderr to <dir>.err
    local repo="$1"
    shift
    (cd "$repo" && bash "$HELPER" conventions practices "$@" 2>"${repo}.err")
}

FULL="$WORK/full"
php_repo "$FULL" 12 0
before=$(tree_sums "$FULL")
out=$(run_practices "$FULL" --json); keep_proposal "$out"
after=$(tree_sums "$FULL")
json_check "12 final classes under strict: PHP002 confirmed" "$out" \
    "[rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['verdict']=='proposed' and [rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['action']=='confirm' and [rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['languages']==[{'language':'php','files':12,'following':12,'share':1.0}] and d['proposal']['PHP002']=='block'"
json_check "PHP003 (advisory by default) is raised" "$out" \
    "[rule for rule in d['rules'] if rule['rule']=='PHP003'][0]['action']=='raise' and d['proposal']['PHP003']=='block'"
if [[ "$before" == "$after" && ! -e "$FULL/.craftsman-baseline.json" ]]; then
    log_pass "the command writes nothing in the repository, no baseline mark either"
else
    log_fail "the command writes nothing in the repository" "$(diff <(echo "$before") <(echo "$after"))"
fi

text=$(run_practices "$FULL")
if [[ "$text" == *"not applied"* && "$text" == *"PHP002: block"* && "$text" == *"every class is final"* ]]; then
    log_pass "the text output shows the rule, its meaning and the proposal, not applied"
else
    log_fail "the text output" "${text:0:800}"
fi

OPEN="$WORK/open"
php_repo "$OPEN" 2 10
out=$(run_practices "$OPEN" --json); keep_proposal "$out"
json_check "10 open classes in 12: PHP002 not proposed, broken, 2 following" "$out" \
    "[rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['reason']=='broken' and [rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['languages'][0]['following']==2 and 'PHP002' not in d['proposal']"

FEW="$WORK/few"
php_repo "$FEW" 3 0
before=$(tree_sums "$FEW")
out=$(run_practices "$FEW" --json); keep_proposal "$out"
after=$(tree_sums "$FEW")
json_check "3 files: nothing proposed, every rule too_few_files" "$out" \
    "d['proposal']=={} and len(d['rules'])>0 and all(rule['reason']=='too_few_files' for rule in d['rules'])"
text=$(run_practices "$FEW")
if [[ "$text" == *"No rule proposed."* && "$before" == "$after" ]]; then
    log_pass "3 files: the text output says no rule is proposed, nothing written"
else
    log_fail "3 files text output" "${text:0:600}"
fi

MARKED="$WORK/marked"
php_repo "$MARKED" 12 0
(cd "$MARKED" && git init -q && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src >/dev/null 2>&1)
if [[ -f "$MARKED/.craftsman-baseline.json" ]]; then
    mark_before=$(shasum "$MARKED/.craftsman-baseline.json" | cut -d' ' -f1)
    run_practices "$MARKED" --json >/dev/null
    mark_after=$(shasum "$MARKED/.craftsman-baseline.json" | cut -d' ' -f1)
    if [[ "$mark_before" == "$mark_after" ]]; then
        log_pass "an existing baseline mark is left as it was"
    else
        log_fail "an existing baseline mark is left as it was" "checksum changed"
    fi
else
    log_fail "an existing baseline mark is left as it was" "the fixture could not take its mark"
fi

status=0
run_practices "$FULL" --changed-only >/dev/null || status=$?
if [[ "$status" -eq 2 && "$(cat "$FULL.err")" == *"Usage"* ]]; then
    log_pass "an unknown option is a usage error, exit 2"
else
    log_fail "an unknown option is a usage error" "exit $status: $(cat "$FULL.err")"
fi

EMPTY="$WORK/empty"
mkdir -p "$EMPTY"
status=0
out=$(run_practices "$EMPTY") || status=$?
err_lines=$(grep -c . "$EMPTY.err")
if [[ "$status" -eq 1 && "$err_lines" -eq 1 && -z "$out" ]]; then
    log_pass "an empty directory: exit 1, one stderr line, nothing measured"
else
    log_fail "an empty directory" "exit $status, $err_lines stderr line(s): $(cat "$EMPTY.err") / $out"
fi

echo ""
echo "=== Practices: one scan, the baseline's report reused ==="

# The baseline keeps the report its scan produced, and the mark is still taken.
KEPT="$WORK/kept"
php_repo "$KEPT" 12 0
(cd "$KEPT" && git init -q && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src --report "$WORK/kept-report.json" >/dev/null 2>&1)
if [[ -f "$KEPT/.craftsman-baseline.json" ]] && python3 -c '
import json, sys
summary = json.load(open(sys.argv[1]))["summary"]
assert summary["files_scanned"] == 12 and summary["files_by_language"] == {"php": 12}, summary
' "$WORK/kept-report.json" 2>/dev/null; then
    log_pass "craftsman-ci baseline --report keeps its scan's report and still takes the mark"
else
    log_fail "craftsman-ci baseline --report" "mark or report missing: $(head -c 300 "$WORK/kept-report.json" 2>/dev/null)"
fi

status=0
(cd "$KEPT" && bash "$ROOT_DIR/ci/craftsman-ci.sh" baseline src --report >/dev/null 2>&1) || status=$?
if [[ "$status" -eq 2 ]]; then
    log_pass "craftsman-ci baseline --report without a file is refused, exit 2"
else
    log_fail "craftsman-ci baseline --report without a file" "exit $status"
fi

# From a directory with no source file a scan measures nothing (exit 1), so a
# measurement here can only come from the report: no second scan ran.
NOSCAN="$WORK/noscan"
mkdir -p "$NOSCAN"
before=$(tree_sums "$NOSCAN")
status=0
out=$(run_practices "$NOSCAN" --report "$WORK/kept-report.json" --json) || status=$?
after=$(tree_sums "$NOSCAN")
keep_proposal "$out"
json_check "--report folds the given report and runs no scan" "$out" \
    "d['files_by_language']=={'php':12} and [rule for rule in d['rules'] if rule['rule']=='PHP002'][0]['languages'][0]['following']==12 and d['proposal']['PHP002']=='block'"
if [[ "$status" -eq 0 && "$before" == "$after" ]]; then
    log_pass "--report exits 0 and writes nothing"
else
    log_fail "--report exits 0 and writes nothing" "exit $status: $(cat "$NOSCAN.err")"
fi

for refused in "--report" "--report $WORK/kept-report.json src"; do
    status=0
    # shellcheck disable=SC2086
    run_practices "$NOSCAN" $refused >/dev/null || status=$?
    if [[ "$status" -eq 2 && "$(cat "$NOSCAN.err")" == *"Usage"* ]]; then
        log_pass "'$refused' is a usage error, exit 2"
    else
        log_fail "'$refused' is a usage error" "exit $status: $(cat "$NOSCAN.err")"
    fi
done

status=0
run_practices "$NOSCAN" --report "$WORK/absent.json" >/dev/null || status=$?
if [[ "$status" -eq 1 && "$(grep -c . "$NOSCAN.err")" -eq 1 ]]; then
    log_pass "--report on a missing report: exit 1, one stderr line"
else
    log_fail "--report on a missing report" "exit $status: $(cat "$NOSCAN.err")"
fi

echo ""
echo "=== Practices: every proposal is block ==="
if [[ -s "$PROPOSALS" ]] && python3 -c '
import json, sys
seen = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
assert all(value == "block" for proposal in seen for value in proposal.values())
assert any(proposal for proposal in seen)
' "$PROPOSALS" 2>/dev/null; then
    log_pass "every value in every proposal is block"
else
    log_fail "every value in every proposal is block" "$(cat "$PROPOSALS")"
fi

echo ""
echo "=== Practices: analyser-only rules carry no_outcome ==="
if bash -c 'source "$1/hooks/lib/rule-registry.sh"; rule_registry_init "$1/rules/core.yml" "$1/packs/go/pack.yml"; rule_no_outcome ERRCHECK001' _ "$ROOT_DIR"; then
    log_pass "ERRCHECK001 is no_outcome, as CLIPPY001 is"
else
    log_fail "ERRCHECK001 is no_outcome" "packs/go/pack.yml does not declare it"
fi

test_summary
