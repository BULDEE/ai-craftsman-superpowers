#!/usr/bin/env bash
# =============================================================================
# Pre-Write/Edit Validation Hook for Claude Code
# Validates BEFORE file is written: layer imports, path conventions.
#
# TRIGGERS: PreToolUse for Write and Edit tools
# EXIT CODES: 0 = pass, 2 = block with reason
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/exported-gate.sh" # one gate per write on Grok (CR-310)

# A gate that cannot run is not a clean verdict (ADR-0029, which the Hermes
# adapter honoured and this hook did not: a crash here used to exit 0 and let
# the write land). Refused, with the line and the retry advice. Malformed or
# empty input is not a crash: it names no file, and the read below tolerates
# it so that nothing is refused for nothing.
trap 'echo "The craftsman pre-write gate could not run (pre-write-check.sh, line $LINENO). Retry the write once; if it repeats, the gate needs attention, not the write." >&2; exit 2' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# A newline and a tab, written as the characters themselves. The Claude
# directory reads any backslash escape in a PreToolUse hook as an answer it
# cannot inspect (CR-422): nothing in this file is written with a backslash.
NL='
'
TAB='	'
source "${SCRIPT_DIR}/lib/session-files.sh"
INPUT=$(cat)
session_files_bind "$INPUT"
source "${SCRIPT_DIR}/lib/hook-runs.sh"
hook_runs_begin "$INPUT"
source "${SCRIPT_DIR}/lib/config.sh"
# Severity is the rules engine's decision, resolved per file (CLAUDE.md).
# This hook used to resolve it through config.sh's strictness table and a
# hand-kept advisory list instead: the same file, rule and .craft-rules.yml
# gave "BLOCKED" before the write and nothing after it, two verdicts inside
# one front-end, and the parity suite could not see it because it ran the
# relaxation case through post-write only.
source "${SCRIPT_DIR}/lib/rules-engine.sh"
rules_init "$PWD" "$(rules_global_dir)"
# Needed for the language registry: which extensions are source files is the
# packs' answer, not this hook's. The registry is cached on disk, so the extra
# load costs a file read on the steady path.
source "${SCRIPT_DIR}/lib/pack-loader.sh"

# Validate and decode the bound tool input
command -v jq >/dev/null 2>/dev/null || false
FILE_PATH=$(echo "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null || true)
# The tool name matters only when no path came with the call (a patch), so a
# write that names its file never pays this process (a path may hold a newline:
# one jq per field, never one line per field).
TOOL_NAME=""
[[ -z "$FILE_PATH" ]] && TOOL_NAME=$(echo "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null || true)

# A Write/Edit names its file here. A Codex apply_patch names its files inside
# `tool_input.command` and has no `file_path`: exiting on the missing field
# waved every patch through (audit CR-117, C1). The mirror helper reads both
# shapes; only a call that names no file at all is not this gate's.
[[ -z "$FILE_PATH" && "$TOOL_NAME" != "apply_patch" ]] && exit 0

# The whole content a write carries, when it carries one. It feeds a pack's
# fixer below and nothing else: the would-be file the validators judge is
# laid out by the mirror helper, for every shape (a Write, an Edit applied to
# the file on disk, a patch), so the edit branch that used to be computed here
# fed nobody. Read with jq, and only once a fixer is in reach: most writes
# never get there, so they pay no extra process.

# Only check source files, as declared by the loaded packs. A patch is
# filtered per file below, since it may name several languages at once.
pack_loader_init
# No registry is not "no pack claims this file": without one the gate cannot
# tell which files are source, so it judges none (CR-473: a python3 that did
# not run took the silent pass below on a file it refuses). Refused like the
# placement helper's crash further down, with the reason.
if lang_registry_unbuilt; then
    REGISTRY_WHY=$(lang_registry_unbuilt_reason)
    echo "🚫 BLOCKED by AI Craftsman - the pre-write gate could not build its language registry (${REGISTRY_WHY}), so it cannot judge this write. Retry the write once; if it repeats, the gate needs attention, not the write." >&2
    jq -n --arg why "$REGISTRY_WHY" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: ("the pre-write gate could not build its language registry (" + $why + "), so it cannot judge this write; retry once, then report the gate")}}'
    exit 2
fi
LANG_ID=""
if [[ -n "$FILE_PATH" ]]; then
    LANG_ID=$(lang_for_file "$FILE_PATH")
    [[ -z "$LANG_ID" ]] && exit 0
fi

VIOLATIONS=""
VIOLATION_COUNT=0

# =============================================================================
# The would-be file, judged by the packs themselves
#
# These detectors used to be a fork of the pack validators, written for the
# content in hand: "App" hardcoded where packs/symfony reads composer.json's
# psr-4 root, path-only where the pack is path-or-namespace, PHP001 only on a
# file declaring a class. Measured: an Acme project passed here and was
# refused post-write on the same file, two verdicts inside one front-end.
#
# The content is laid out under a mirror of its workspace (hooks/lib/
# write_mirror.py, shared with the Hermes write gate) with the rule files,
# the namespace roots and the baseline mark the engine reads for it, and the
# same pack validators post-write and CI run are run on the mirror. One set
# of detectors; the shims below are post-write's emit contract without the
# precedence hold and the Level 2/3 analysers, neither of which belongs before
# a write. The metrics are recorded once the verdict is in, for a refusal only
# (see "A refusal is a finding" below).
# =============================================================================
# Grok cuts the long strings of a tool input over 128 KiB and sets
# toolInputTruncated (CR-311). Judging the cut text would wave through whatever
# sat in the missing end, so the write is refused with the reason: an unread
# mutation is not a pass, the same stance as an UNJUDGED hunk below.
# A bash match first, so the payloads of every other host pay no extra process.
TRUNCATED_MARK='"toolInputTruncated"[[:space:]]*:[[:space:]]*true'
if [[ "$INPUT" =~ $TRUNCATED_MARK ]] &&
    [[ "$(jq -r '.toolInputTruncated // false' <<< "$INPUT" 2>/dev/null)" == "true" ]]; then
    echo "🚫 BLOCKED by AI Craftsman - the host truncated this write's content (toolInputTruncated), so the gate cannot judge all of it. Split the file or write it in smaller edits." >&2
    jq -n '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: "the host truncated this write (toolInputTruncated), so the gate cannot judge all of it: split it into smaller edits"}}'
    exit 2
fi
# A path with a control character (a newline above all) cannot be judged: every
# helper that carries paths as lines splits it, and `src/x.txt<newline>Bad.php`
# was written with no verdict while `Bad.php` was refused (CR-372). Read from
# the decoded path, a bash match with no extra process. `$(...)` drops a trailing
# newline, so that one case reaches the gate as the plain name and its content is
# judged like any other. No codebase needs such a name: refused, never guessed at.
if [[ "$FILE_PATH" == *[[:cntrl:]]* ]]; then
    echo "🚫 BLOCKED by AI Craftsman - this file name holds a control character (a newline, a tab), which the gate cannot judge. Rename the file." >&2
    jq -n '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: "the file name holds a control character (a newline, a tab), so the gate cannot judge it: rename the file"}}'
    exit 2
fi
# One helper start makes the mirror, lays the would-be file in it and holds it
# until this hook releases it at exit (CR-472: three starts did it, two of them
# to make and drop a directory). It answers on fd 6: `HOLD <pid> <mirror>`, the
# placement lines, then `END`. A helper that ends without END placed nothing,
# and the subshell prints `EXIT <status>` after it, so the refusal below still
# names the status. The release is a SIGTERM and a read of the helper's next
# line, DROPPED or the end of the pipe: the mirror is gone before this hook is.
MIRROR=""
MIRROR_HOLDER=""
_drop_mirror() {
    [[ -n "$MIRROR_HOLDER" ]] || return 0
    kill -TERM "$MIRROR_HOLDER" 2>/dev/null
    read -r -t 10 -u 6 _ 2>/dev/null
}
exit_actions_add _drop_mirror
# A relative file_path is relative to the session's working directory, which
# is this hook's; the helper is told, since the payload does not carry it.
exec 6< <(jq --arg cwd "$PWD" '. + {cwd: (.cwd // $cwd)}' <<< "$INPUT" 2>/dev/null |
    python3 "${SCRIPT_DIR}/lib/write_mirror.py" --hold "$$" 2>/dev/null; echo "EXIT $?")
PLACED=""
PLACED_RC=1
while IFS= read -r -u 6 PLACED_LINE; do
    case "$PLACED_LINE" in
        END) PLACED_RC=0; break ;;
        "EXIT "*) PLACED_RC="${PLACED_LINE#EXIT }"; break ;;
        "HOLD "*) MIRROR_HOLDER="${PLACED_LINE#HOLD }"; MIRROR="${MIRROR_HOLDER#* }"; MIRROR_HOLDER="${MIRROR_HOLDER%% *}" ;;
        *) PLACED="${PLACED}${PLACED_LINE}${NL}" ;;
    esac
done
# A helper that crashed placed nothing, and nothing is not a pass (ADR-0029;
# review F3: `|| true` here let a missing python3 wave every write through).
if [[ "$PLACED_RC" -ne 0 ]]; then
    echo "🚫 BLOCKED by AI Craftsman - the pre-write gate could not lay out the would-be file (write_mirror.py exit ${PLACED_RC}). Retry the write once; if it repeats, the gate needs attention, not the write." >&2
    jq -n --arg rc "$PLACED_RC" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: ("the pre-write gate could not lay out the would-be file (write_mirror.py exit " + $rc + "); retry once, then report the gate")}}'
    exit 2
fi
# One `MIRROR <relative path>` per would-be file (one for a Write/Edit, any
# number for a patch). GATE lines are config-protection.sh's to refuse. An
# UNJUDGED line is a write this gate could not read (an unplaceable hunk, a
# relative path with no workspace) and is refused here, with the reason: an
# unread mutation is not a pass.
UNJUDGED=$(awk '/^UNJUDGED /{print substr($0, 10); exit}' <<< "$PLACED")
if [[ -n "$UNJUDGED" ]]; then
    echo "🚫 BLOCKED by AI Craftsman - the write cannot be judged before it lands: ${UNJUDGED}" >&2
    jq -n --arg why "$UNJUDGED" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: ("the write cannot be judged before it lands: " + $why)}}'
    exit 2
fi
MIRROR_FILES=$(awk '/^MIRROR /{print substr($0, 8)}' <<< "$PLACED")
[[ -z "$MIRROR_FILES" ]] && exit 0
MIRROR_FILE_COUNT=$(grep -c . <<< "$MIRROR_FILES")

# Same order as post-write's add_violation: severity for THIS file, an
# explicit ignore leaves, a marker the rule accepts silences, a baseline mark
# demotes to a warning. Findings are keyed by rule, once each.
# The marker names the rule as a whole word: right after the colon, or after
# any text ending on a character that cannot be part of a rule id.
_rule_marker_honoured() {
    ! { declare -F rule_never_ignorable >/dev/null && rule_never_ignorable "$1"; }
}
_ignore_marker() { # <rule>
    echo 'craftsman-ignore:([^#]*[^[:alnum:]_])?'"$1"'([^[:alnum:]_]|$)'
}
line_has_ignore() {
    _rule_marker_honoured "$2" || return 1
    echo "$1" | grep -qE "$(_ignore_marker "$2")" 2>/dev/null
}
file_has_ignore() {
    _rule_marker_honoured "$1" || return 1
    grep -qE "$(_ignore_marker "$1")" "$MIRROR_FILE" 2>/dev/null
}
# =============================================================================
# The file on disk is an implicit mark (CR-306)
#
# This gate judges the whole would-be file, so a one-line edit to a file that
# already held a blocking finding was refused for code the edit did not touch:
# the adoption wall the rule baseline removes, back for every project that had
# not marked its debt. Before refusing, the file as it stands is judged the
# same way, and the Nth occurrence of a rule is held back (reported, not
# blocking) when the file already held N. What the edit brings still blocks, a
# new file holds nothing, the rules the baseline never holds (SEC*, RATCHET001)
# and a severity the user set by name still block. Ordinal and blind to
# content, like the mark it stands in for. Judged only on the way to a refusal,
# so a clean write pays nothing.
# =============================================================================
_SEEN_FINDINGS=""
_DISK_FINDINGS=""
_DISK_JUDGED=""
_TARGETS=""
_TARGETS_READ=false
# Every helper below sets globals instead of printing: called as $(...), a
# cache filled inside the subshell vanished with it (the CR-301 defect), and
# the counts handed to post-write came back empty.
DISK_TARGET=""
_disk_target() { # <mirror rel>: sets DISK_TARGET to the real file, if it exists
    if [[ "$_TARGETS_READ" == false ]]; then
        _TARGETS=$(jq --arg cwd "$PWD" '. + {cwd: (.cwd // $cwd)}' <<< "$INPUT" 2>/dev/null |
            python3 "${SCRIPT_DIR}/lib/write_mirror.py" --targets "$MIRROR" 2>/dev/null)
        _TARGETS_READ=true
    fi
    DISK_TARGET=$(awk -F"$TAB" -v mirror="$1" '$1 == mirror {print $2; exit}' <<< "$_TARGETS")
    [[ -f "$DISK_TARGET" ]] || DISK_TARGET=""
}
# One rule per occurrence the file HELD, through _pre_emit's own filters: a
# finding silenced by a marker or an `ignore` severity was suppressed, not held,
# and deleting the marker exposes it (tests/core/test-host-payloads.sh, F2).
_disk_findings() { # <real file>
    local lang
    lang=$(lang_for_file "$1")
    [[ -n "$lang" ]] || return 0
    (
        _disk_held() {
            [[ "$(rules_severity_for_file "$MIRROR_FILE" "$1")" == "ignore" ]] && return 0
            file_has_ignore "$1" || cat <<< "$1" >&3
        }
        add_violation() { _disk_held "$1"; }
        add_warning() { _disk_held "$1"; }
        MIRROR_FILE="$1"; FILE_PATH="$1"
        pack_dispatch_file "$1"
        rules_check_custom "$1" "$lang"
    ) 3>&1 >/dev/null 2>/dev/null
}
# The rules a write of this session left on the file, reported blocking by
# its post-write (CR-313). They are not the file's past: held as such, one
# Bash write that lands without the gate would let every later edit through.
LANDED_RULES=""
_session_landed() { # <real file>: sets LANDED_RULES, space-separated
    local state
    state=$(session_file session-state.json)
    LANDED_RULES=$(jq -r --arg key "$(session_pending_key "$1")" '.landed_violations[$key] // [] | join(" ")' "$state" 2>/dev/null)
}
_judge_disk() { # judges MIRROR_REL's file as it stands on disk, once
    grep -qxF "$MIRROR_REL" <<< "$_DISK_JUDGED" && return 0
    _DISK_JUDGED+="${MIRROR_REL}${NL}"
    _disk_target "$MIRROR_REL"
    [[ -n "$DISK_TARGET" ]] || return 0
    _session_landed "$DISK_TARGET"
    _DISK_FINDINGS+=$(_disk_findings "$DISK_TARGET" | awk -v landed=" ${LANDED_RULES} " 'index(landed, " " $0 " ") == 0' |
        sed "s|^|${MIRROR_REL}${TAB}|")"$NL"
}
_held_by_disk() { # <rule> <severity>
    [[ "$2" == "block" ]] || return 1
    _rule_baseline_never_holds "$1" && return 1
    rules_severity_is_explicit "$MIRROR_FILE" "$1" && return 1
    _judge_disk
    local key="${MIRROR_REL}${TAB}$1"
    [[ "$(grep -cxF "$key" <<< "$_SEEN_FINDINGS")" -le "$(grep -cxF "$key" <<< "$_DISK_FINDINGS")" ]]
}
# Sets HELD to why a blocking finding is held back, or empty. A global, not
# $(...): the disk judgement it may trigger is cached for the next finding.
HELD=""
_hold_reason() { # <rule> <severity>
    HELD=""
    if rules_baseline_holds "$MIRROR_FILE" "$1" "$2"; then
        HELD="already present at the baseline"
    elif _held_by_disk "$1" "$2"; then
        HELD="already in the file before this edit"
        _HELD_BY_DISK+="${MIRROR_REL}${TAB}$1${NL}"
    fi
}
_HELD_BY_DISK=""
# The post-write of the same file must agree, or the model reads a pass
# before the write and "BLOCKED" after it for the one finding. The disk count of
# every rule held here goes to the session state under the key post-write uses,
# and post-write takes it once (session_state.py hold / take-held).
_hand_held_to_post_write() {
    [[ -n "$_HELD_BY_DISK" ]] || return 0
    local rel target counts state
    state=$(session_file session-state.json)
    while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        _disk_target "$rel"
        target="$DISK_TARGET"
        counts=$(awk -F"$TAB" -v OFS="$TAB" -v rel="$rel" 'NR == FNR {if ($1 == rel) held[$2] = 1; next}
            $1 == rel && ($2 in held) {count[$2]++} END {for (r in count) print r, count[r]}' <(echo "${_HELD_BY_DISK%"$NL"}") <(echo "${_DISK_FINDINGS%"$NL"}") |
            jq -Rn --arg tab "$TAB" '[inputs | split($tab) | {(.[0]): (.[1] | tonumber)}] | add // {}')
        python3 "${SCRIPT_DIR}/lib/session_state.py" hold "$state" "$(session_pending_key "$target")" "$counts" 2>/dev/null || true
    done <<< "$(cut -f1 <<< "$_HELD_BY_DISK" | sort -u)"
}

BLOCKING_RULES=""
REFUSED_FINDINGS=""
# A blocking finding, kept with the file it names: one line per refusal to record.
_hold_blocking() {
    local rule="$1"
    BLOCKING_RULES="$BLOCKING_RULES ${MIRROR_REL}:${rule}"
    REFUSED_FINDINGS+="${MIRROR_REL}${TAB}${rule}${NL}"
}
_pre_emit() {
    local rule="$1" message="$2" severity
    severity=$(rules_severity_for_file "$MIRROR_FILE" "$rule")
    [[ "$severity" == "ignore" ]] && return 0
    file_has_ignore "$rule" && return 0
    _SEEN_FINDINGS+="${MIRROR_REL}${TAB}${rule}${NL}"
    _hold_reason "$rule" "$severity"
    [[ -n "$HELD" ]] && { severity="warn"; message="${message} (${HELD}, not blocking)"; }
    case " $BLOCKING_RULES " in *" ${MIRROR_REL}:${rule} "*) return 0 ;; esac
    [[ "$severity" == "block" ]] && _hold_blocking "$rule"
    # A patch names several files: the finding says which one.
    [[ "$MIRROR_FILE_COUNT" -gt 1 ]] && message="${message} [${MIRROR_REL#ws[0-9]*/}]"
    VIOLATIONS="${VIOLATIONS}${rule}: ${message}$(rules_zone_suffix "$MIRROR_FILE")${NL}"
    ((VIOLATION_COUNT++)) || true
}
add_violation() { _pre_emit "$1" "$2"; }
add_warning()   { _pre_emit "$1" "$2"; }
metrics_record_violation() { :; }
FILE_PATH_REAL="$FILE_PATH"
while IFS= read -r MIRROR_REL; do
    [[ -z "$MIRROR_REL" ]] && continue
    MIRROR_FILE="$MIRROR/$MIRROR_REL"
    LANG_ID=$(lang_for_file "$MIRROR_FILE")
    [[ -z "$LANG_ID" ]] && continue
    FILE_PATH="$MIRROR_FILE"
    pack_dispatch_file "$MIRROR_FILE"
    # The project's own rules too, the pass post-write and CI run (CR-171).
    rules_check_custom "$MIRROR_FILE" "$LANG_ID"
done <<< "$MIRROR_FILES"
FILE_PATH="$FILE_PATH_REAL"
_hand_held_to_post_write

local_should_block=false
[[ -n "$BLOCKING_RULES" ]] && local_should_block=true

# =============================================================================
# A pack's fixer (ADR-0018, CR-114, CR-419): a write whose one finding blocks,
# on a rule the file's language declares a fixer for (`fixers:` in pack.yml),
# is refused like any other, and the refusal carries the fixer's sentence so
# the model makes the fix itself in its next write. The hook never grants a
# call and never rewrites its input: granting one skipped the user's own
# permission prompt for that write, and the Claude plugin directory refuses a
# hook that grants a permission or changes a tool's input (CR-419). Being an
# ordinary refusal, it is recorded like one, so the correction learning loop
# sees the finding and the write that answers it. Only when the rule would
# have blocked: a directory that demoted it asked not to be policed on it.
#
# Offered only when verified (ADR-0029): the fixer's content is judged as the
# would-be file, and the sentence is offered only when that judgement finds
# nothing at all. A fixer that is missing, declines (any non-zero exit), prints
# no sentence or no content, or leaves any finding in what it returns offers
# nothing, and the refusal names the original finding and every new one. The
# fixer runs as a subprocess, never sourced, so its exit code is its verdict
# and it cannot touch this hook's state.
# =============================================================================

FIX_SENTENCE=""
FIX_CONTENT=""
FIX_ADVICE=""
# A call that carries the whole file is a write, whatever the host names it
# (Write, write_file, Grok's `write`); the fixer reads its `content`.
# Contract: the content on stdin; on exit 0, one sentence line, then the fixed
# content. A non-zero exit is captured here, never left to the ERR trap: a
# fixer that declines is a refusal, not a gate that could not run.
_run_fixer() {
    local fixer content out
    fixer=$(lang_fixer "$LANG_ID" "${BLOCKING_RULES##*:}")
    [[ -f "$fixer" ]] || return 1
    content=$(jq -r '.tool_input.content // empty' <<< "$INPUT" 2>/dev/null || true)
    [[ -n "$content" ]] || return 1
    out=$(bash "$fixer" <<< "$content" 2>/dev/null) || return 1
    _split_fix_output "$out"
}
# <fixer stdout>: sets FIX_SENTENCE and FIX_CONTENT, or returns 1 when either
# is missing.
_split_fix_output() {
    local out="$1"
    [[ "$out" == *"$NL"* ]] || return 1
    FIX_SENTENCE="${out%%"$NL"*}"
    FIX_CONTENT="${out#*"$NL"}"
    [[ -n "$FIX_SENTENCE" && -n "$FIX_CONTENT" ]]
}
# Judged as it lands (CR-314): a fix moves code, where a rule anchored on a
# line start may see it, and the post-write judges what landed. Any finding
# refuses the write: a new one joins the original, and the original found
# again is counted here, where _pre_emit records it before its de-duplication.
# The judging loop's last read emptied MIRROR_REL, and _pre_emit keys every
# finding by it: restored from the one mirror file, so the original rule found
# again is the same finding and a new one names its file. The content is laid
# down by the mirror helper, which writes only inside the mirror and refuses
# any other path (CR-419): a refusal is a fix that was not judged, so not clean.
_fix_judged_clean() {
    local seen_before="$_SEEN_FINDINGS"
    MIRROR_REL="${MIRROR_FILE#"$MIRROR"/}"
    python3 "${SCRIPT_DIR}/lib/write_mirror.py" --rewrite "$MIRROR" "$MIRROR_REL" <<< "$FIX_CONTENT" 2>/dev/null ||
        return 1
    FILE_PATH="$MIRROR_FILE"
    pack_dispatch_file "$MIRROR_FILE"
    rules_check_custom "$MIRROR_FILE" "$LANG_ID"
    FILE_PATH="$FILE_PATH_REAL"
    [[ "$_SEEN_FINDINGS" == "$seen_before" ]]
}
if [[ $VIOLATION_COUNT -eq 1 && "$local_should_block" == true ]] && _run_fixer && _fix_judged_clean; then
    FIX_ADVICE="Fix checked by the gate: ${FIX_SENTENCE}"
fi

# =============================================================================
# A refusal is a finding (CR-300)
#
# This gate used to drop its findings, metrics being post-write's. Since every
# pack rule is judged here (a9b0f51), a blocking finding almost never lands, so
# post-write never saw one and the correction learning starved: 176 fixes
# recorded in August, 3 in November, under daily use. A refused finding is now
# recorded as blocking and left pending on its file, the shape post-write gives
# a blocked write, so the next accepted write answers it through
# _check_corrections like any other. Warnings stay post-write's: their file
# lands, and recording them here as well would count them twice.
# =============================================================================
REFUSED_MAP=""
# The real file a mirror path stands for, from the mirror's own resolution:
# the payload's cwd, the workspace of each file of a patch.
_refused_target() {
    awk -F"$TAB" -v mirror="$1" '$1 == mirror {print $2; exit}' <<< "$REFUSED_MAP"
}
_record_refused_file() {
    local target rules
    target=$(_refused_target "$1")
    [[ -n "$target" ]] || return 0
    rules=$(awk -F"$TAB" -v mirror="$1" '$1 == mirror {print $2}' <<< "${REFUSED_FINDINGS%"$NL"}")
    _record_refused_metrics "$target" "$rules"
    _leave_refusal_pending "$target" "$rules"
}
_record_refused_metrics() {
    local rule
    for rule in $2; do
        metrics_record_violation "$rule" "$(metrics_file_pattern "$1")" critical 1 0 "$1"
    done
}
# Pending on the file exactly as post-write leaves a blocked write.
_leave_refusal_pending() {
    local state folder rules_json
    state=$(session_file session-state.json)
    mkdir -p "$(dirname "$state")"
    folder=$(dirname "$1" | sed -E "s|${PWD}/||")
    rules_json=$(jq -Rnc '[inputs | select(length > 0)]' <<< "$2")
    python3 "${SCRIPT_DIR}/lib/session_state.py" record-violation "$state" "$(session_pending_key "$1")" "$folder" "$rules_json" --keep
}
_record_refusals() {
    source "${SCRIPT_DIR}/lib/metrics-db.sh"
    metrics_init_once
    metrics_project_resolve
    REFUSED_MAP=$(jq --arg cwd "$PWD" '. + {cwd: (.cwd // $cwd)}' <<< "$INPUT" |
        python3 "${SCRIPT_DIR}/lib/write_mirror.py" --targets "$MIRROR")
    metrics_violations_queue_open
    local mirror_rel
    while IFS= read -r mirror_rel; do
        [[ -n "$mirror_rel" ]] && _record_refused_file "$mirror_rel"
    done <<< "$(cut -f1 <<< "${REFUSED_FINDINGS%"$NL"}" | sort -u)"
    metrics_violations_queue_flush
}
# Recorded in a subshell: a recording that fails costs the learning one
# finding and says so, it never costs the refusal.
_record_refusals_or_say() {
    local errors
    errors=$( { _record_refusals 3>&1 1>/dev/null 2>&3 3>&-; } ) || true
    [[ -z "$errors" ]] || echo "craftsman: this refusal was not recorded for correction learning: ${errors%%"$NL"*}" >&2
}

# =============================================================================
# Output Decision
# =============================================================================

if [[ $VIOLATION_COUNT -gt 0 ]]; then
    # One finding per line, without the newline after the last.
    VIOLATION_LINES="${VIOLATIONS%"$NL"}"
    if [[ "$local_should_block" == true ]]; then
        _record_refusals_or_say
        # Human-readable message on stderr (shown in Claude Code UI)
        echo "🚫 BLOCKED by AI Craftsman - ${VIOLATION_COUNT} violation(s) detected before write:" >&2
        while IFS= read -r vline; do
            [[ -n "$vline" ]] && echo "  ✗ $vline" >&2
        done <<< "$VIOLATION_LINES"
        MARKER_ADVICE=$(rule_marker_advice "$VIOLATION_LINES")
        echo "Fix these before writing." >&2
        [[ -n "$FIX_ADVICE" ]] && echo "$FIX_ADVICE" >&2
        echo "$MARKER_ADVICE" >&2

        # Structured JSON on stdout. Exit 2 is the refusal on every host; the
        # deny is stated as well, since a host that reads the JSON before the
        # exit code (Codex) must not read an advisory additionalContext as
        # the whole verdict.
        jq -n --arg v "$VIOLATION_LINES" --arg c "$VIOLATION_COUNT" --arg f "$FIX_ADVICE" --arg a "$MARKER_ADVICE" --arg nl "$NL" '
        ("BLOCKED before write: " + $c + " violation(s):" + $nl + $v + $nl + "Fix the code before writing." + $nl
          + (if $f == "" then "" else $f + $nl end) + $a) as $why
         | {
            hookSpecificOutput: {
                hookEventName: "PreToolUse",
                permissionDecision: "deny",
                permissionDecisionReason: $why,
                additionalContext: $why
            }
        }'
        exit 2
    else
        # See session-start.sh: systemMessage is user-facing only, so a warning
        # sent on that channel alone never reaches the model it is meant to steer.
        jq -n --arg v "$VIOLATION_LINES" --arg c "$VIOLATION_COUNT" --arg nl "$NL" '
        (("PRE-WRITE WARNING: " + $c + " issue(s) detected:" + $nl + $v)) as $body
         | {
            systemMessage: $body,
            hookSpecificOutput: {
                hookEventName: "PreToolUse",
                additionalContext: $body
            }
        }'
        exit 0
    fi
fi

exit 0
