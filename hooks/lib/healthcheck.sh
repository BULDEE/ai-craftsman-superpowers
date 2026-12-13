#!/usr/bin/env bash
# =============================================================================
# Healthcheck Library - Plugin health verification functions
#
# Usage:
#   source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/healthcheck.sh"
#   hc_run_all          # Run all checks, populate _HC_NAMES/_HC_STATUSES/_HC_MESSAGES arrays
#   hc_summary          # One-line summary for SessionStart
#   hc_full_report      # Full formatted report for /craftsman:healthcheck
# =============================================================================

# This library names the host, so it brings the library that reads it rather
# than trusting its caller to have sourced it: skills/healthcheck/SKILL.md
# sources config.sh, pack-loader.sh and this file, and `host_detect` was
# undefined there, so a Claude Code session reported "unknown host" and
# "load status unknown" about itself (measured 2026-09-20).
_HC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
type host_detect >/dev/null 2>&1 || source "${_HC_LIB_DIR}/host.sh"
type skill_locked_files >/dev/null 2>&1 || source "${_HC_LIB_DIR}/skill-frontmatter.sh"
declare -F plugin_dirs_resolve >/dev/null || source "${_HC_LIB_DIR}/plugin-dirs.sh"

declare -a _HC_NAMES=()
declare -a _HC_STATUSES=()
declare -a _HC_MESSAGES=()
_HC_PASS=0
_HC_TOTAL=0

_hc_record() {
    local name="$1" status="$2" message="$3"
    _HC_NAMES+=("$name")
    _HC_STATUSES+=("$status")
    _HC_MESSAGES+=("$message")
    (( _HC_TOTAL++ ))
    [[ "$status" == "ok" ]] && (( _HC_PASS++ ))
}

# --- Individual checks ---

# python3 is started, not looked for: a version manager's stand-in with no
# version selected is on PATH and exits 127, and every write hook that needs
# it judged nothing while this check said ok (CR-473).
hc_check_system_deps() {
    local missing="" broken="" python_status=0
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '' >/dev/null 2>&1 || python_status=$?
        [[ "$python_status" -eq 0 ]] || broken="python3 does not start (exit ${python_status})"
    else
        missing="${missing} python3"
    fi
    command -v jq >/dev/null 2>&1 || missing="${missing} jq"
    command -v sqlite3 >/dev/null 2>&1 || missing="${missing} sqlite3"

    if [[ -z "$missing" && -z "$broken" ]]; then
        _hc_record "system" "ok" "python3 jq sqlite3"
    elif [[ -z "$missing" ]]; then
        _hc_record "system" "error" "$broken"
    else
        _hc_record "system" "error" "missing:${missing}${broken:+, ${broken}}"
    fi
}

hc_check_node() {
    if ! command -v node >/dev/null 2>&1; then
        _hc_record "node" "error" "missing"
        return
    fi

    local version
    version=$(node --version 2>/dev/null | sed 's/^v//')
    local major
    major=$(echo "$version" | cut -d. -f1)

    if [[ "$major" -ge 20 ]]; then
        _hc_record "node" "ok" "v${version}"
    else
        _hc_record "node" "warn" "v${version} (need >=20)"
    fi
}

# Present is not valid: a pre-v4 file with a `stack:` mapping was reported ok
# while the resolver ignored the stack it set. Each file is judged by
# config_validate, the schema read with the resolver's own reader.
hc_check_config() {
    type config_validate >/dev/null 2>&1 || source "${_HC_LIB_DIR}/config.sh"
    local file found="" problems="" problem
    for file in "${PWD}/.craft-config.yml" "$(config_global_file)"; do
        [[ -n "$file" && -f "$file" ]] || continue
        [[ " $found " == *" ${file} "* ]] && continue
        found="${found:+$found }${file}"
        while IFS= read -r problem; do
            problems+="${file}: ${problem};"
        done < <(config_validate "$file")
    done
    # A file without the v4 marker is every config written before 4.12.2:
    # warned with what the resolver ignores and how to migrate. An error is
    # for a v4 file whose values are wrong, which no upgrade explains.
    if [[ -z "$found" ]]; then
        _hc_record "config" "warn" "missing - run /craftsman:setup"
    elif [[ "$problems" == *"a format before v4"* ]]; then
        _hc_record "config" "warn" "${problems%;} - run /craftsman:setup"
    elif [[ -n "$problems" ]]; then
        _hc_record "config" "error" "${problems%;} - run /craftsman:setup"
    else
        _hc_record "config" "ok" "v4: ${found}"
    fi
}

hc_check_packs() {
    local loaded
    loaded=$(pack_loaded 2>/dev/null || echo "")

    if [[ -z "$loaded" ]]; then
        _hc_record "packs" "warn" "none loaded"
        return
    fi

    local pack_list
    pack_list=$(echo "$loaded" | tr '\n' ' ' | sed 's/ $//')
    _hc_record "packs" "ok" "$pack_list"
}

hc_check_metrics_db() {
    local db_path counts
    # The data directory session-files.sh already bound in this shell, which is
    # where metrics-db.sh puts the database; a python3 start only without one.
    db_path=""
    [[ -n "${_CRAFTSMAN_SESSION_DATA_DIR:-}" ]] && db_path="${_CRAFTSMAN_SESSION_DATA_DIR}/metrics.db"
    if [[ -z "$db_path" ]] && ! db_path=$(python3 "${_HC_LIB_DIR}/runtime_paths.py" metrics 2>/dev/null); then
        _hc_record "metrics" "warn" "native session data binding unavailable"
        return
    fi
    if [[ -f "$db_path" ]]; then
        counts=$(sqlite3 -separator ' ' "$db_path" "SELECT (SELECT COUNT(*) FROM sessions), (SELECT COUNT(*) FROM violations);" 2>/dev/null) || counts="0 0"
        _hc_record "metrics" "ok" "${counts%% *} sessions, ${counts##* } violations (${db_path})"
    else
        _hc_record "metrics" "warn" "DB not found"
    fi
}

# The enabled hook handlers that never ran in 30 days (CR-443, CR-457): a
# count and the pointer to the report, never a name, so the summary every
# session start prints keeps a fixed size. A handler switched off by
# configuration (the agent hooks while they are off), a skill, an agent and
# the instinct queue never hold the row in warn: the report lists them. The
# database is resolved as hc_check_metrics_db resolves it.
hc_check_mechanisms() {
    local db_path="" answer silent enabled off=""
    [[ -n "${_CRAFTSMAN_SESSION_DATA_DIR:-}" ]] && db_path="${_CRAFTSMAN_SESSION_DATA_DIR}/metrics.db"
    [[ -n "$db_path" ]] || db_path=$(python3 "${_HC_LIB_DIR}/runtime_paths.py" metrics 2>/dev/null) || db_path=""
    if [[ -z "$db_path" || ! -f "$db_path" ]]; then
        _hc_record "mechanisms" "warn" "no metrics database"
        return
    fi
    declare -F config_agent_hooks_enabled >/dev/null || source "${_HC_LIB_DIR}/config.sh"
    config_agent_hooks_enabled || off="--agent-hooks-off"
    answer=$(python3 "${_HC_LIB_DIR}/mechanisms_report.py" "$db_path" "${_HC_LIB_DIR%/*/*}" 30 --silent ${off:+"$off"} 2>/dev/null) || answer=""
    silent="${answer%%$'\t'*}"
    enabled="${answer#*$'\t'}"
    if [[ ! "$silent" =~ ^[0-9]+$ || ! "$enabled" =~ ^[0-9]+$ ]]; then
        _hc_record "mechanisms" "warn" "the mechanisms report could not run"
        return
    fi
    if [[ "$silent" == 0 ]]; then
        _hc_record "mechanisms" "ok" "every enabled handler ran in 30 days"
        return
    fi
    _hc_record "mechanisms" "warn" "${silent} of ${enabled} enabled handlers never ran in 30 days. Report: craftsman-helper mechanisms"
}

# The installed plugin keeps its manifest at .claude-plugin/plugin.json, the
# root plugin.json is the fallback (CR-449). A version neither yields is said
# as such, naming the manifest the plugin ships, never printed as vunknown.
hc_check_superpowers() {
    local sp_dir="" d manifest version=""
    for d in "${HOME}/.claude/plugins/cache/claude-plugins-official/superpowers"/* "${HOME}/.claude/plugins/superpowers"; do
        [[ -d "$d" ]] && sp_dir="$d" && break
    done
    if [[ -z "$sp_dir" ]]; then
        _hc_record "superpowers" "ok" "not installed (optional)"
        return
    fi
    for manifest in "${sp_dir}/.claude-plugin/plugin.json" "${sp_dir}/plugin.json"; do
        [[ -f "$manifest" ]] || continue
        version=$(jq -r '.version // empty' "$manifest" 2>/dev/null) || version=""
        [[ -n "$version" ]] && break
    done
    if [[ -z "$version" ]]; then
        _hc_record "superpowers" "ok" "version not readable at ${sp_dir}/.claude-plugin/plugin.json - synergy active"
        return
    fi
    _hc_record "superpowers" "ok" "v${version} - synergy active"
}

# /craftsman:team's native mode depends on an experimental env flag; without it
# the skill degrades to parallel subagent dispatch. Status is "ok" either way:
# absence is a mode, not a fault. The message tells the user which mode they get.
hc_check_agent_teams() {
    local host="${CRAFTSMAN_SESSION_HOST:-}"
    [[ -n "$host" ]] || host=$(host_detect "")
    if [[ "$host" != "claude-code" ]]; then
        _hc_record "agent-teams" "ok" "${host}: host-native subagents; Claude team flag does not apply"
        return
    fi
    if [[ -n "${CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS:-}" ]]; then
        _hc_record "agent-teams" "ok" "native teams enabled"
    else
        _hc_record "agent-teams" "ok" "env flag not set - /craftsman:team runs in degraded parallel mode"
    fi
}

# The bridge is Claude Code's: its skills run in a Bash tool that carries no
# plugin data directory, so session-start.sh writes the path there for them.
# Another host has no such file and must not be judged by it: a Codex session
# read this row as a bridge into the wrong home (measured 2026-09-20). There,
# what matters is that this installation has a data directory it can write.
# On a host that is not Claude Code, what matters is that this installation
# has a data directory it can write; the ~/.claude bridge belongs to another
# host and judging Codex by it reported a bridge into the wrong home
# (measured 2026-09-20).
_hc_bridge_elsewhere() {
    local host="$1" data
    data=$(python3 "${_HC_LIB_DIR}/runtime_paths.py" data 2>/dev/null) || data=""
    if [[ -z "$data" ]]; then
        _hc_record "session-bridge" "warn" "${host}: no plugin data directory in this process; session state is unavailable until trusted SessionStart runs"
    elif [[ -d "$data" && -w "$data" ]]; then
        _hc_record "session-bridge" "ok" "${host}: session state under ${data} (the ~/.claude bridge is Claude Code's and is not written here)"
    else
        _hc_record "session-bridge" "error" "${host}: plugin data directory ${data} is not writable"
    fi
}

# Claude Code reads agents/ from the plugin itself; Codex reads TOML roles
# from its own home, and installing the plugin does not put them there. The
# export writes them (`craftsman-ci export --target codex-agents --into
# "$CODEX_HOME/agents"`), and once written all twelve are offered to
# spawn_agent and spawn (measured 2026-09-20). Until then a Codex session has
# the skills and none of the roles, which is worth a line rather than a
# silence.
hc_check_agent_roles() {
    local host="${CRAFTSMAN_SESSION_HOST:-}" dir count
    [[ -z "$host" ]] && type host_detect >/dev/null 2>&1 && host=$(host_detect "")
    if [[ "$host" != "codex" ]]; then
        _hc_record "agent-roles" "ok" "read from the plugin by this host"
        return
    fi
    dir="${CODEX_HOME:-}"
    [[ -n "$dir" ]] || dir="${HOME}/.codex"
    dir="${dir}/agents"
    count=$(ls "$dir"/craftsman-*.toml 2>/dev/null | wc -l | tr -d ' ')
    if [[ "${count:-0}" -gt 0 ]]; then
        _hc_record "agent-roles" "warn" "${count} craftsman role files in ${dir}; native role loading not measured here"
    else
        _hc_record "agent-roles" "warn" "no craftsman role in ${dir}: Codex 0.155.1 loads roles from config layers, not plugins. The missions stay in agents/"
    fi
}

# The bridge is Claude Code's: its skills run in a Bash tool that carries no
# plugin data directory, so session-start.sh writes the path there for them.
hc_check_session_bridge() {
    local bridge="${HOME}/.claude/craftsman-session-state-path" host="${CRAFTSMAN_SESSION_HOST:-}" target
    [[ -z "$host" ]] && type host_detect >/dev/null 2>&1 && host=$(host_detect "")
    if [[ "$host" != "claude-code" && "$host" != "unknown" ]]; then
        _hc_bridge_elsewhere "$host"
        return
    fi
    [[ -f "$bridge" ]] || { _hc_record "session-bridge" "warn" "missing - restart session to create"; return; }
    target=$(< "$bridge")
    [[ -n "$target" ]] || { _hc_record "session-bridge" "error" "empty - restart session to fix"; return; }
    [[ -d "$(dirname "$target")" ]] || { _hc_record "session-bridge" "warn" "target dir missing: $(dirname "$target")"; return; }
    _hc_record "session-bridge" "ok" "$target"
}

# The host this session runs under, and what the plugin can observe there.
# One number ("9/11") hid the loss of the main gate (research CR-131, R11);
# this row says, per capability, whether it is measured on this host. The
# facts are the captured ones (tests/fixtures/hosts/PROVENANCE.md): Codex
# sends no exit code for a shell command and ignores the `ask` decision,
# Claude Code sends both. `CRAFTSMAN_SESSION_HOST` is set by session-start.sh
# from its payload; a skill running later reads the environment instead.
# What the host can do is read from the matrix, never from a case per host:
# the case here knew Claude Code and Codex, and a Grok session (captured
# 2026-09-15) was reported "unknown host" while the same file already said
# what Copilot could not do. A host absent from the matrix is unqualified and
# said so; one present is described by what was measured for it.
hc_check_host() {
    local host="${CRAFTSMAN_SESSION_HOST:-}" capabilities row
    plugin_dirs_resolve
    capabilities="${PLUGIN_HOOKS_DIR}/host-capabilities.json"
    if [[ -z "$host" ]] && type host_detect >/dev/null 2>&1; then
        host=$(host_detect "")
    fi
    row=$(jq -r --arg h "$host" '
        .hosts[$h] // empty
        | [ $h + " (qualified " + (.version // "?") + ")",
            (if .exit_code_observable then "test exit codes observable (verification loop live)" else "shell exit codes NOT observable (a test run grants and revokes nothing)" end),
            (if .ask_supported then "PreToolUse ask honoured" else "PreToolUse ask unsupported (gate config denied instead)" end),
            ("skills read from " + (.skills_dir // "?")) ]
        | .[0] + ": " + (.[1:] | join(", "))' "$capabilities" 2>/dev/null)
    if [[ -n "$row" ]]; then
        local version="${CODEX_VERSION:-}"
        [[ "$host" != "codex" ]] && version=""
        [[ -n "$version" ]] && row="running ${host} ${version}; ${row}"
        _hc_record "host" "ok" "$row"
    else
        [[ -n "$host" ]] || host="unknown"
        _hc_record "host" "warn" "${host} host: capabilities not qualified in hooks/host-capabilities.json. Gates run, ask is treated as unsupported"
    fi
}

# Declared is not loaded, loaded is not triggered. hooks.json declares N
# handlers on M events; which of those events the host loads is measured per
# host in hooks/host-capabilities.json (Codex 0.154.0 loads 9 of the 11 kinds
# this plugin declares on: not TaskCompleted or PostToolUseFailure, audit
# CR-117 C10). A handler on an event the host does not load
# is named here with the function it carries, so a declaration ignored never
# counts as an active function. Triggered is this session's evidence only.
# Grok (and any host whose matrix sets plugin_hooks_executed to false) lists
# a plugin's hooks/hooks.json and runs none of it. The write gate is live
# there only when a project or global hooks file actually calls
# pre-write-check.sh. The gate path is the row's gate_file.
# host_hooks.py --gate-rel answers the same lookup; this runs on every
# SessionStart, where its python3 start was the healthcheck's largest cost to
# learn that Claude Code and Codex declare no gate file.
_hc_gate_relpath() {
    local capabilities="$1" host="$2"
    jq -r --arg host "$host" '.hosts[$host].gate_file // empty | strings' "$capabilities" 2>/dev/null
}

_hc_host_gate_file() {
    local host="$1" capabilities="$2" rel f
    rel=$(_hc_gate_relpath "$capabilities" "$host")
    [[ -n "$rel" ]] || return 1
    for f in "${PWD}/${rel}" "${HOME}/${rel}"; do
        [[ -f "$f" ]] || continue
        jq -e '.. | strings | select(test("pre-write-check\\.sh"))' "$f" >/dev/null 2>&1 || continue
        printf '%s' "$f"
        return 0
    done
    return 1
}

# jq's // treats boolean false as missing, so a host that does not run
# plugin hooks would be read as "they run". has() then the value.
_hc_plugin_hooks_run() {
    jq -r --arg h "$1" '
        .hosts[$h] | if has("plugin_hooks_executed") then .plugin_hooks_executed else true end' "$2" 2>/dev/null
}

hc_check_hooks_declared() {
    local manifest capabilities host declared events missing head who
    plugin_dirs_resolve
    manifest="${PLUGIN_HOOKS_DIR}/hooks.json"
    capabilities="${PLUGIN_HOOKS_DIR}/host-capabilities.json"
    [[ -f "$manifest" ]] || { _hc_record "hooks" "error" "hooks.json missing"; return; }
    declared=$(jq '[.hooks[][] | .hooks[]] | length' "$manifest" 2>/dev/null || echo "?")
    events=$(jq -r '.hooks | keys | join(",")' "$manifest" 2>/dev/null)
    host="${CRAFTSMAN_SESSION_HOST:-}"
    [[ -z "$host" ]] && type host_detect >/dev/null 2>&1 && host=$(host_detect "")
    head="${declared} handlers declared on ${events}"
    who="$host"
    [[ -n "$who" ]] || who="this host"
    # No evidence is not "every event loads": an unknown host, or a host the
    # matrix does not record, is said so (review of 5cc64f4, F2).
    if [[ ! -f "$capabilities" ]] || ! jq -e --arg h "$host" '.hosts[$h]' "$capabilities" >/dev/null 2>&1; then
        _hc_record "hooks" "warn" "${head}. hooks/host-capabilities.json has not recorded which of them ${who} loads, so none counts as active"
        return
    fi
    if ! missing=$(_hc_events_not_loaded "$host" "$manifest" "$capabilities"); then
        _hc_record "hooks" "warn" "${declared} handlers declared, but the capability query failed: loaded events unknown"
        return
    fi
    if [[ -n "$missing" ]]; then
        _hc_record "hooks" "warn" "${head}. NOT loaded by ${host}: ${missing}. Trust is the host's /hooks view, not measured here"
        return
    fi
    _hc_record "hooks" "ok" "${head}: every event is one ${who} loads. Trust is the host's /hooks view, not measured here"
}

# Each event the manifest declares and the host does not load, with the
# function its handlers carry.
_hc_events_not_loaded() {
    jq -r --arg h "$1" --slurpfile m "$2" '
        .event_functions as $f
        | (($m[0].hooks | keys) - .hosts[$h].events_loaded)
        | map(. + " (" + ($f[.] // "function not named") + ")")
        | join("; ")' "$3" 2>/dev/null
}

# A host whose matrix row records a trust step runs installed hooks only after
# that step. Codex writes that step down, so the row reads it there. Another
# host's trust this process cannot observe: warn and name /hooks. A host with
# no trust step runs them on install, so the row is ok.
_hc_record_plugin_gate() {
    local trust
    trust=$(jq -r --arg h "$1" '.hosts[$h].trust // empty' "$2" 2>/dev/null)
    if [[ -z "$trust" ]]; then
        _hc_record "write-gate" "ok" "${1}: plugin hooks run on install"
        return
    fi
    if [[ "$1" == "codex" ]] && _hc_record_codex_trust "$2"; then
        return
    fi
    _hc_record "write-gate" "warn" "${1}: installing does not trust plugin hooks; trust is not measured here. Check the native /hooks view"
}

# The install's own root, physical, read off its hooks folder. Two helpers
# take it by contract: codex_hook_trust.py names the plugin from its cache
# path, host_hooks.py writes it into the gate it generates. It is also what a
# gate's marker is compared with. Every file this library reads names its
# folder instead (CR-422).
_hc_install_root() {
    local hooks
    plugin_dirs_resolve
    hooks=$(cd "$PLUGIN_HOOKS_DIR" 2>/dev/null && pwd -P) || return 1
    printf '%s' "${hooks%/hooks}"
}

# Codex runs a plugin hook only once its exact definition is trusted, keyed
# by its position in hooks.json (hooks/lib/codex_hook_trust.py). Measured on
# Codex 0.163.0 (2026-11-19): handlers inserted at the head of three groups
# since the approvals left the git guard, the end-of-turn gate, the dismissal
# guard and the Bash write check "modified", and five more were never
# approved, 9 of 19 skipped while this row said trust was not measured (CR-317).
# Returns 1 when the record cannot be read, so the caller says so.
_hc_record_codex_trust() {
    local codex_home config install events lines verdict key script words total=0 skipped=0 off=""
    codex_home="${CODEX_HOME:-}"
    [[ -n "$codex_home" ]] || codex_home="${HOME}/.codex"
    config="${codex_home}/config.toml"
    install=$(_hc_install_root) || return 1
    events=$(jq -r '.hosts.codex.events_loaded | join(",")' "$1" 2>/dev/null) || return 1
    lines=$(python3 "${_HC_LIB_DIR}/codex_hook_trust.py" "$install" "$config" "$events" 2>/dev/null) || return 1
    while IFS=$'\t' read -r verdict key script; do
        [[ -n "$verdict" ]] || continue
        total=$((total + 1))
        [[ "$verdict" == "trusted" ]] && continue
        skipped=$((skipped + 1))
        words=$(_hc_codex_verdict_words "$verdict")
        [[ -n "$off" ]] && off="${off}; "
        off="${off}${script} (${key}) ${words}"
    done <<< "$lines"
    if [[ $skipped -eq 0 ]]; then
        [[ "$config" == "$HOME"/* ]] && config="~${config#"$HOME"}"
        _hc_record "write-gate" "ok" "codex: ${total} of ${total} plugin hooks trusted in ${config}"
        return 0
    fi
    _hc_record "write-gate" "warn" "codex: ${skipped} of ${total} plugin hooks do not run until reviewed in /hooks: ${off}"
    return 0
}

_hc_codex_verdict_words() {
    case "$1" in
        modified) echo "changed since approval" ;;
        untrusted) echo "never approved" ;;
        *) echo "$1" ;;
    esac
}

# Plugin hooks listed is not plugin hooks executed. Grok 1.0.30 and 1.0.34
# list hooks/hooks.json and run none of it; the write gate is live only
# through a project or global craftsman.json that calls pre-write-check.sh.
hc_check_write_gate() {
    local capabilities host plugin_run gate
    plugin_dirs_resolve
    capabilities="${PLUGIN_HOOKS_DIR}/host-capabilities.json"
    host="${CRAFTSMAN_SESSION_HOST:-}"
    [[ -z "$host" ]] && type host_detect >/dev/null 2>&1 && host=$(host_detect "")
    if [[ ! -f "$capabilities" ]] || ! jq -e --arg h "$host" '.hosts[$h]' "$capabilities" >/dev/null 2>&1; then
        _hc_record "write-gate" "ok" "host not in matrix; hooks row covers this"
        return
    fi
    plugin_run=$(_hc_plugin_hooks_run "$host" "$capabilities")
    if [[ "$plugin_run" != "false" && "$plugin_run" != "not observed"* ]]; then
        _hc_record_plugin_gate "$host" "$capabilities"
        return
    fi
    gate=$(_hc_host_gate_file "$host" "$capabilities") || gate=""
    if [[ -n "$gate" ]]; then
        _hc_record_gate_owner "$host" "$gate"
        return
    fi
    _hc_record_gate_unwired "$host" "$capabilities"
}

# The files a Bash command wrote reach the gate two ways: Claude Code lists
# them when `bashEditDiffEnabled` is on, and post-write-check.sh finds them
# with `git status` otherwise (CR-442). Outside both, a shell write is never
# judged. User settings only: managed settings are not read.
hc_check_shell_writes() {
    local host top
    host="${CRAFTSMAN_SESSION_HOST:-}"
    [[ -n "$host" ]] || host=$(host_detect "")
    if [[ "$host" == "claude-code" ]] \
        && jq -e '.bashEditDiffEnabled == true' "${HOME}/.claude/settings.json" >/dev/null 2>&1; then
        _hc_record "shell-writes" "ok" "listed by the host (bashEditDiffEnabled)"
        return
    fi
    if top=$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null) && [[ -n "$top" ]]; then
        _hc_record "shell-writes" "ok" "found by the hook with git status in ${top}"
        return
    fi
    local remedy="run git init in the project"
    [[ "$host" == "claude-code" ]] \
        && remedy="add \"bashEditDiffEnabled\": true to ~/.claude/settings.json, or run git init in the project"
    _hc_record "shell-writes" "warn" "not seen: files a shell command writes are not judged here. To judge them, ${remedy}"
}

_hc_record_gate_unwired() {
    local host="$1" rel installer remedy
    rel=$(_hc_gate_relpath "$2" "$host")
    installer=$(jq -r --arg h "$host" '.hosts[$h].gate_export.installer // empty' "$2" 2>/dev/null)
    remedy="craftsman-ci export --target ${host}-hooks writes ~/${rel}"
    [[ -n "$installer" ]] && remedy="${remedy} (${installer} does this)"
    _hc_record "write-gate" "warn" "${host}: no plugin hook runs here, so the write gate is inert until ${remedy}"
}

# A generated gate names the install that wrote it. Same root and same
# commit: ok. Same root, older commit or version: warn, and say how to
# refresh. Another root, or no marker: error, and name both paths. A file
# that merely calls pre-write-check.sh is not owned.
_hc_physical_dir() {
    local path="$1"
    if [[ -d "$path" ]]; then
        (cd "$path" && pwd -P)
        return 0
    fi
    printf '%s' "$path"
}

_hc_record_gate_owner() {
    local host="$1" gate="$2" marker here marker_commit marker_version
    here=$(_hc_install_root)
    marker=$(jq -r '.craftsman.root // empty' "$gate" 2>/dev/null)
    if [[ -z "$marker" ]]; then
        _hc_record_unmarked_gate "$host" "$gate" "$here"
        return 0
    fi
    marker=$(_hc_physical_dir "$marker")
    if [[ "$marker" != "$here" ]]; then
        _hc_record "write-gate" "error" "${host}: gate ${gate} belongs to ${marker}, this install is ${here}"
        return 0
    fi
    marker_commit=$(jq -r '.craftsman.commit // empty' "$gate" 2>/dev/null)
    marker_version=$(jq -r '.craftsman.version // empty' "$gate" 2>/dev/null)
    if ! _hc_gate_matches "$marker_commit" "$marker_version"; then
        _hc_record "write-gate" "warn" "${host}: gate ${gate} is behind this install. craftsman-ci export --target ${host}-hooks"
        return 0
    fi
    _hc_record "write-gate" "ok" "engine wired via ${gate}"
}

# A gate's commit and version against this install's, read from its
# .claude-plugin folder (git finds the checkout from there).
_hc_gate_matches() { # <marker commit> <marker version>
    local here_commit here_version
    here_version=$(jq -r '.version // empty' "${PLUGIN_MANIFEST_DIR}/plugin.json" 2>/dev/null)
    here_commit=$(git -C "$PLUGIN_MANIFEST_DIR" rev-parse --short=12 HEAD 2>/dev/null || printf 'unknown')
    [[ "$1" == "$here_commit" && "$2" == "$here_version" ]]
}

# A gate without a marker: one written before markers names its root in the
# plugin-root assignment it carries, any other is nobody's.
_hc_record_unmarked_gate() {
    local host="$1" gate="$2" here="$3" legacy hint
    hint="craftsman-ci export --target ${host}-hooks"
    legacy=$(_hc_legacy_root "$gate")
    if [[ -n "$legacy" && "$(_hc_physical_dir "$legacy")" == "$here" ]]; then
        _hc_record "write-gate" "warn" "${host}: gate ${gate} has no owner marker. ${hint}"
        return 0
    fi
    [[ -n "$legacy" ]] || legacy="nowhere"
    _hc_record "write-gate" "error" "${host}: gate ${gate} belongs to ${legacy}, this install is ${here}. ${hint}"
}

# Rewrite the host's global gate only when the marker root is this install.
# A missing file is left missing. A foreign root is left byte for byte.
_hc_legacy_root() {
    jq -r '[.. | strings | capture("(?<name>[A-Z_]+)=(?<root>[^ \"]+)"; "g") | select(.name | endswith("PLUGIN_ROOT")) | .root] | map(select(length > 0)) | .[0] // empty' "$1" 2>/dev/null
}

_hc_gate_current() {
    local marker_commit marker_version
    marker_commit=$(jq -r '.craftsman.commit // empty' "$1" 2>/dev/null)
    marker_version=$(jq -r '.craftsman.version // empty' "$1" 2>/dev/null)
    [[ -n "$marker_commit" && -n "$marker_version" ]] || return 1
    _hc_gate_matches "$marker_commit" "$marker_version"
}

hc_refresh_owned_gate() {
    local host rel gate marker here
    host="${CRAFTSMAN_SESSION_HOST:-}"
    [[ -z "$host" ]] && type host_detect >/dev/null 2>&1 && host=$(host_detect "")
    [[ -n "$host" && "$host" != "unknown" ]] || return 0
    plugin_dirs_resolve
    rel=$(_hc_gate_relpath "${PLUGIN_HOOKS_DIR}/host-capabilities.json" "$host")
    [[ -n "$rel" ]] || return 0
    gate="${HOME}/${rel}"
    [[ -f "$gate" ]] || return 0
    marker=$(jq -r '.craftsman.root // empty' "$gate" 2>/dev/null)
    [[ -n "$marker" ]] || marker=$(_hc_legacy_root "$gate")
    [[ -n "$marker" ]] || return 0
    here=$(_hc_install_root) || return 0
    [[ "$(_hc_physical_dir "$marker")" == "$here" ]] || return 0
    _hc_gate_current "$gate" && return 0
    python3 "${PLUGIN_CI_DIR}/host_hooks.py" "$host" "$here" "$gate" >/dev/null 2>&1 || return 0
}
# --- Aggregate ---

# Level 1.5 semantic validation (ADR-0019, amended): report which language
# servers are installed. The plugin never installs one and never ships an
# .lsp.json - Claude Code spawns a declared server unconditionally and surfaces
# a plugin error when the binary is missing, so LSP wiring belongs to the
# official per-language plugins the user opts into.
# Which server serves which language is the packs' knowledge, not a literal list.
# A hook process gets a narrower PATH than the user's shell: measured
# 2026-09-20, the SessionStart banner said "lsp: none installed" while the
# same check run from the Bash tool of the same session found four servers
# (/opt/homebrew/bin and ~/.local/bin are on one PATH and not the other), so
# the banner told the user to install what was already installed. The
# language servers are user installs, so the usual user locations are
# searched too, and the wording says where it looked.
_hc_lookup_path() {
    printf '%s' "${PATH}:${HOME}/.local/bin:/opt/homebrew/bin:/usr/local/bin:${HOME}/.cargo/bin:${HOME}/go/bin:${HOME}/.composer/vendor/bin"
}

# Each folder of the lookup path is read in turn: a PATH set for one command
# is a command the Claude directory cannot check (CR-422).
_hc_on_lookup_path() { # <program> <lookup path>: an executable of that name in one of its folders
    local folder folders
    IFS=: read -r -a folders <<< "$2"
    for folder in ${folders[@]+"${folders[@]}"}; do
        [[ -n "$folder" && -f "$folder/$1" && -x "$folder/$1" ]] && return 0
    done
    return 1
}

_hc_installed_servers() {
    local language server lookup
    lookup=$(_hc_lookup_path)
    while IFS= read -r language; do
        server=$(lang_capability "$language" lsp 2>/dev/null)
        [[ -z "$server" ]] && continue
        _hc_on_lookup_path "$server" "$lookup" && printf ' %s(%s)' "$server" "$language"
    done <<< "$(lang_known_registered 2>/dev/null)"
}

hc_check_lsp() {
    local found servers
    found=$(_hc_installed_servers)
    if [[ -n "$found" ]]; then
        _hc_record "lsp" "ok" "level-1.5 active:${found}"
    else
        # The servers come from the packs' `lsp` capability, so a pack added
        # later names its own; the plugin side is Claude Code's official LSP
        # plugin for that server.
        servers=$(lang_all_known_capability lsp 2>/dev/null | paste -sd ' ' -)
        servers="Install a server the packs declare (${servers}) and its official Claude Code LSP plugin"
        _hc_record "lsp" "warn" "none on PATH nor in the usual install folders, Level 1.5 inactive. ${servers}"
    fi
}

# How many skills a model can actually start (#48). A skill locked with
# `disable-model-invocation: true` starts only when the user types it, and a
# healthcheck that counted every skill hid how few the model could reach. Read
# from the frontmatter, the same authority the routing table reads, so the two
# numbers cannot disagree.
hc_check_skills() {
    local skill locked=0 skills=()
    plugin_dirs_resolve
    for skill in "$PLUGIN_SKILLS_DIR"/*/SKILL.md; do
        [[ -f "$skill" ]] && skills+=("$skill")
    done
    if [[ ${#skills[@]} -eq 0 ]]; then
        _hc_record "skills" "warn" "none found"
        return
    fi
    while IFS= read -r skill; do
        locked=$((locked + 1))
    done < <(skill_locked_files "${skills[@]}")
    _hc_record "skills" "ok" "$(( ${#skills[@]} - locked )) of ${#skills[@]} model-invocable, ${locked} user-typed"
}

hc_run_all() {
    _HC_NAMES=()
    _HC_STATUSES=()
    _HC_MESSAGES=()
    _HC_PASS=0
    _HC_TOTAL=0

    hc_check_system_deps
    hc_check_node
    hc_check_host
    hc_check_hooks_declared
    hc_check_write_gate
    hc_check_shell_writes
    hc_check_config
    hc_check_packs
    hc_check_skills
    hc_check_metrics_db
    hc_check_mechanisms
    hc_check_lsp
    hc_check_superpowers
    hc_check_agent_teams
    hc_check_agent_roles
    hc_check_session_bridge
}

hc_summary() {
    hc_run_all

    local failures=""
    for i in "${!_HC_NAMES[@]}"; do
        if [[ "${_HC_STATUSES[$i]}" != "ok" ]]; then
            failures="${failures}, ${_HC_NAMES[$i]}: ${_HC_MESSAGES[$i]}"
        fi
    done

    if [[ -z "$failures" ]]; then
        echo "Healthcheck: ${_HC_PASS}/${_HC_TOTAL} ok"
    else
        failures="${failures#, }"
        echo "Healthcheck: ${_HC_PASS}/${_HC_TOTAL} (${failures})"
    fi
}

hc_json() {
    hc_run_all

    local json_array="[]"
    for i in "${!_HC_NAMES[@]}"; do
        json_array=$(echo "$json_array" | jq -c --arg n "${_HC_NAMES[$i]}" --arg s "${_HC_STATUSES[$i]}" --arg m "${_HC_MESSAGES[$i]}" '. + [{name: $n, status: $s, message: $m}]')
    done

    echo "$json_array"
}
