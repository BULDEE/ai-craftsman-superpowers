#!/usr/bin/env bash
# =============================================================================
# Config Resolution Library
# Resolves configuration from multiple sources with priority:
#   1. .craft-config.yml in $PWD (highest)
#   2. CLAUDE_PLUGIN_OPTION_* env vars (explicit plugin config, can be project-scoped)
#   3. .craft-config.yml in ~/.claude (global, shared across projects)
#   4. Hardcoded defaults (lowest)
#
# Usage:
#   source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/config.sh"
#   strictness=$(config_strictness)   # strict | moderate | relaxed
#   stack=$(config_stack)             # symfony | react | fullstack | other
#   config_strictness            # strict | moderate | relaxed
# =============================================================================

_config_parse_yml_value() {
    local key="$1"
    local file="$2"
    grep -E "^${key}:" "$file" | head -1 | awk '{print $2}' | tr -d '"' | tr -d "'"
}

# _config_option_env <key>: the plugin option from the environment, if set.
#
# Claude Code exports an option as CLAUDE_PLUGIN_OPTION_<KEY> with the key
# UPPERCASED (plugins-reference); the lowercase form is the plugin's own
# internal export (ci/craftsman-ci.sh) and what the suites set. Exported form
# first, and both, because for four releases only the second was read and no
# option ever reached a hook from plugin.json.
_config_option_env() {
    local key="$1" env_var
    for env_var in "CLAUDE_PLUGIN_OPTION_$(echo "$key" | tr '[:lower:]' '[:upper:]')" "CLAUDE_PLUGIN_OPTION_${key}"; do
        if [[ -n "${!env_var:-}" ]]; then
            echo "${!env_var}"
            return 0
        fi
    done
    return 1
}

# The global configuration layer: ~/.claude/.craft-config.yml, the documented
# location, for every front-end. The pipeline used to read
# $HOME/.craft-config.yml instead, so a global `PHP002: warn` applied at the
# keyboard and not in CI. A gate an agent runs under sets
# CRAFTSMAN_GLOBAL_CONFIG_DIR to nothing (the Hermes adapter does): a layer
# the same uid can write outside the gated turn must not shape the verdict.
config_global_dir() {
    printf '%s' "${CRAFTSMAN_GLOBAL_CONFIG_DIR-${HOME}/.claude}"
}

# The one global file, from the one resolver. Four readers spelled the path
# out and so ignored CRAFTSMAN_GLOBAL_CONFIG_DIR: a gate that had cleared the
# global layer still read trust_project_tools from it.
config_global_file() {
    local dir
    dir=$(config_global_dir)
    [[ -n "$dir" ]] && printf '%s/.craft-config.yml' "$dir"
}

# Are the four agent hooks (headless model calls) on? Off unless something
# says `true` (CR-432): in 30 days the review ran 2,156 times, found something
# 3 times and spent 8.6 hours, so it is opt-in until it flags the acceptance
# set (tests/core/test-agent-hooks.sh). A set plugin option decides alone: on
# only when it is `true`. With none (Codex and other hosts without plugin
# options, tests/fixtures/hosts/PROVENANCE.md), `hooks: agent_hooks` in the
# global file switches it both ways. Global only, like `hooks: disabled`: a
# repository may not decide whether the machine spends model calls.
config_agent_hooks_enabled() {
    local option="${CLAUDE_PLUGIN_OPTION_AGENT_HOOKS:-${CLAUDE_PLUGIN_OPTION_agent_hooks:-}}"
    [[ -n "$option" ]] && { [[ "$option" == "true" ]]; return; }
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 1
    [[ "$(_config_parse_nested_yml_value "hooks" "agent_hooks" "$file")" == "true" ]]
}

_config_resolve() {
    local key="$1"
    local default="$2"

    local yml_value=""
    if [[ -f "$PWD/.craft-config.yml" ]]; then
        yml_value=$(_config_parse_yml_value "$key" "$PWD/.craft-config.yml")
    fi

    if [[ -n "$yml_value" ]]; then
        echo "$yml_value"
        return 0
    fi

    if _config_option_env "$key"; then
        return 0
    fi

    if [[ -n "$(config_global_dir)" && -f "$(config_global_dir)/.craft-config.yml" ]]; then
        yml_value=$(_config_parse_yml_value "$key" "$(config_global_dir)/.craft-config.yml")
        if [[ -n "$yml_value" ]]; then
            echo "$yml_value"
            return 0
        fi
    fi

    echo "$default"
}

# The strictness a project gets when nothing declares one.
#
# `strict` for a new project, `moderate` for one that already exists. This is
# a code path and not a line in a setup guide on purpose: the mapping used to
# live only in skills/setup/SKILL.md, as prose a model was expected to follow,
# and a decision that opens or closes the front door of the gate cannot depend
# on that. It is also the answer `--quick` needs, and `--quick` is used by the
# people least likely to notice a bad default.
#
# Why `moderate` on an existing codebase: measured on a real Symfony
# application, 400 files sampled, 98% have no declare(strict_types=1) and 88%
# are not final. Under `strict` the first edit to nearly every file is refused
# for code the user did not write, and the rational response is to relax every
# rule, after which the plugin enforces nothing. `moderate` is not a weaker
# gate, it is the gate aimed at the diff: LAYER* and SEC* still block under it.
#
# A repository is "existing" past 20 commits, the same threshold
# hooks/lib/conventions.py uses for `existing_project`, so the observation
# step and this function cannot disagree.
CONFIG_EXISTING_PROJECT_COMMITS=20

# A mark buys back `strict`, and it has to.
#
# Without this the two halves of this feature cancel each other out, which an
# adversarial run measured: under `moderate` only LAYER* and SEC* block, SEC* is
# exempt from the baseline by design, so on any repository past 20 commits the
# whole rule baseline is inert. A brand new file full of violations passed with
# four warnings. "Inherited debt reports, new debt still blocks" was false on
# exactly the population the feature exists for.
#
# So the two settings answer two different questions. `moderate` is for a
# repository whose debt has never been measured: report everything, block only
# a boundary or a secret. Taking the mark IS the measurement, and once it is
# taken `strict` is survivable, because the debt it would refuse is recorded
# and reported without blocking. `craftsman-ci baseline` is what moves a
# project from one to the other, and `/craftsman:setup` step D runs it.
_config_has_baseline() {
    local dir="${1:-$PWD}"
    dir="$(cd "$dir" 2>/dev/null && pwd)" || return 1
    while [[ -n "$dir" && "$dir" != "/" ]]; do
        [[ -f "$dir/.craftsman-baseline.json" ]] && return 0
        [[ -e "$dir/.git" ]] && return 1
        dir="$(dirname "$dir")"
    done
    return 1
}

config_default_strictness() {
    local project_dir="${1:-$PWD}"
    local commits
    commits=$(git -C "$project_dir" rev-list --count HEAD 2>/dev/null) || commits=0
    [[ "$commits" =~ ^[0-9]+$ ]] || commits=0
    if [[ "$commits" -lt "$CONFIG_EXISTING_PROJECT_COMMITS" ]]; then
        printf 'strict'
        return 0
    fi
    if _config_has_baseline "$project_dir"; then
        printf 'strict'
    else
        printf 'moderate'
    fi
}

# The default as it will be once the mark is taken. /craftsman:setup writes its
# file before Step D takes the mark, and judged it against the unmarked default:
# it wrote `moderate`, which outranked the `strict` the mark buys back (CR-445).
# Same function, same threshold, with the mark assumed present.
config_default_strictness_once_marked() (
    _config_has_baseline() { return 0; }
    config_default_strictness "$@"
)

config_strictness() {
    _config_resolve "strictness" "$(config_default_strictness)"
}

config_stack() {
    _config_resolve "stack" "fullstack"
}

# config_validate <file>: one line per problem, silent and 0 when the file is a
# v4 config the resolver reads as written.
#
# The contract is schemas/craft-config.schema.json, read here rather than
# restated, and each value is read by _config_parse_yml_value, the reader the
# resolver uses. Valid YAML is not enough: /craftsman:setup wrote
# `version: "1.0"` and a `stack:` mapping of versions, the resolver read that
# `stack` as nothing and answered `fullstack`, and the healthcheck said ok
# because it only tested that the file existed.
config_validate() {
    local file="$1" schema properties key type const enum value
    local problems=0
    schema="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/schemas/craft-config.schema.json"
    [[ -f "$file" ]] || { echo "$file: no such file"; return 1; }
    properties=$(jq -r '.properties | to_entries[]
        | select(.value.type == "string" or .value.type == "integer" or .value.type == "boolean")
        | [.key, .value.type, (.value.const // "" | tostring), ((.value.enum // []) | join(","))]
        | join("|")' "$schema" 2>/dev/null) || { echo "$schema: unreadable"; return 1; }
    while IFS='|' read -r key type const enum; do
        [[ -n "$key" ]] || continue
        if ! _config_has_top_level_key "$key" "$file"; then
            [[ -n "$const" ]] && { echo "no \`${key}: ${const}\` marker: a format before v4, /craftsman:setup rewrites it"; problems=1; }
            continue
        fi
        value=$(_config_parse_yml_value "$key" "$file")
        _config_value_matches "$value" "$type" "$const" "$enum" && continue
        echo "\`${key}\` reads as '${value}': expected $(_config_expected "$type" "$const" "$enum")"
        problems=1
    done <<< "$properties"
    return "$problems"
}

_config_has_top_level_key() {
    local key="$1" file="$2" line
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == "${key}:"* ]] && return 0
    done < "$file"
    return 1
}

_config_value_matches() {
    local value="$1" type="$2" const="$3" enum="$4"
    [[ -n "$value" ]] || return 1
    [[ -z "$const" || "$value" == "$const" ]] || return 1
    [[ -z "$enum" || ",${enum}," == *",${value},"* ]] || return 1
    case "$type" in
        integer) [[ "$value" =~ ^-?[0-9]+$ ]] ;;
        boolean) [[ "$value" == true || "$value" == false ]] ;;
        *) return 0 ;;
    esac
}

_config_expected() {
    local type="$1" const="$2" enum="$3"
    [[ -n "$const" ]] && { printf '%s' "$const"; return 0; }
    [[ -n "$enum" ]] && { printf 'one of %s' "${enum//,/ | }"; return 0; }
    printf 'a %s on the same line' "$type"
}

config_guided() {
    local value
    value=$(_config_resolve "guided" "false")
    [[ "$value" == "true" ]]
}

# The Sentry organisation, set when the Stop hook may ask Sentry about the
# files this session wrote. A set plugin option decides alone. With none
# (Codex and other hosts without plugin options), `sentry_org` in the global
# file. Global only, like `hooks: agent_hooks` (CR-453): a repository may not
# decide that the machine sends the names of its files to an external service.
config_sentry_org() {
    _config_option_env "sentry_org" && return 0
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 0
    _config_parse_yml_value "sentry_org" "$file"
    return 0
}

# The CLI that answers a semantic review, `review: backend:` in the global
# file, empty when it names none. Global only, like `sentry_org` (CR-454): a
# repository may not decide which CLI receives the content under review.
config_review_backend() {
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 0
    _config_parse_nested_yml_value "review" "backend" "$file"
    return 0
}

# Parse external pack paths from the USER'S OWN global config.
# Returns one path per line (resolves ~ to $HOME).
#
# SECURITY (deliberate asymmetry with every other config key): external packs
# are `source`d verbatim by pack-loader.sh, so declaring one is equivalent to
# granting arbitrary code execution. Reading this key from the project file
# would let any cloned repository execute code the moment a session starts,
# before the developer writes anything. Only the machine owner may declare
# them, in ~/.claude/.craft-config.yml. Every other key still honours the
# project override: this one cannot.
# Level 2 static analysis runs the PROJECT's own tools: vendor/bin/phpstan,
# node_modules/.bin/eslint, and the config files they auto-discover. In a
# cloned repository all of those are attacker-supplied, and eslint's flat
# config is executable JavaScript by design, so running them at all is running
# the repository's code. Off unless the machine owner opts in globally; every
# other level (regex rules, layer rules, security rules, the ratchet) is ours
# and keeps working untouched.
# Read in-shell. This was grep | head | awk | tr | tr: five processes to
# answer one boolean, on a hook that runs on every write.
#
# Three shapes had to be decided explicitly rather than inherited from what
# a pipeline happened to do, because this key is the plugin's ONLY consent
# to run a cloned repository's own analysers:
#
#   trust_project_tools:true          NOT a YAML mapping (no space after
#                                     the colon), so not this key. Refused,
#                                     as the pipeline refused it.
#   trust_project_tools: true # why   a comment is not part of the value.
#                                     Honoured, as the pipeline honoured it.
#   trust_project_tools: true\r\n      a CRLF file is valid YAML and the
#                                     machine owner wrote it. Honoured,
#                                     where the pipeline silently ignored
#                                     the whole line. This one is a
#                                     deliberate change, asserted in
#                                     tests/core/test-config.sh.
config_trust_project_tools() {
    local config_file
    config_file=$(config_global_file)
    [[ -n "$config_file" && -f "$config_file" ]] || return 1
    local line value=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        case "$line" in
            "trust_project_tools:"[[:space:]]*) ;;
            *) continue ;;
        esac
        value="${line#trust_project_tools:}"
        value="${value%%#*}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value//\"/}"
        value="${value//\'/}"
        break
    done < "$config_file"
    [[ "$value" == "true" ]]
}

# A `path:` value as the file wrote it, as a directory: no comment, no trailing
# space, no quotes, and `~` expanded. Empty when nothing is left.
_config_clean_path() { # <raw value>
    local path_val="$1"
    path_val="${path_val%%#*}"
    path_val="${path_val%"${path_val##*[![:space:]]}"}"
    path_val="${path_val//\"/}"
    path_val="${path_val//\'/}"
    [[ -z "$path_val" ]] && return 0
    printf '%s' "${path_val/#\~/$HOME}"
}

# Matched in-shell, one process for the whole file.
#
# This ran `echo "$line" | grep` once per line, and up to three times per
# line inside the block. A 50-line ~/.claude/.craft-config.yml therefore
# cost 50 to 150 process starts, on a function called by every hook on
# every write: measured at half of post-write-check.sh's entire runtime,
# to read a key most installations do not even set.
config_external_packs() {
    local config_file
    config_file=$(config_global_file)
    [[ -z "$config_file" || ! -f "$config_file" ]] && return

    local in_external=false path_val
    while IFS= read -r line || [[ -n "$line" ]]; do
        # A CRLF file is valid YAML. The pipeline this replaced emitted the
        # path with the carriage return still attached, so the directory test
        # downstream failed and the pack was silently not loaded: the machine
        # owner's own declaration, ignored without a word.
        line="${line%$'\r'}"
        if [[ "$line" =~ ^[[:space:]]+external: ]]; then
            in_external=true
            continue
        fi
        [[ "$in_external" == true ]] || continue

        # Out of the nested block on any key indented three spaces or less.
        if [[ "$line" =~ ^[[:space:]]{0,3}[a-zA-Z] ]]; then
            in_external=false
            continue
        fi
        [[ "$line" =~ path:[[:space:]]*(.*)$ ]] || continue
        path_val=$(_config_clean_path "${BASH_REMATCH[1]}")
        [[ -n "$path_val" ]] && echo "$path_val"
    done < "$config_file"
}

# =============================================================================
# v4 context budgets and per-hook kill switches (ADR-0021)
# =============================================================================

# Parse a nested "section: / key: value" pair from a yml file (2-space indent).
_config_parse_nested_yml_value() {
    local section="$1" key="$2" file="$3"
    awk -v section="$section" -v key="$key" '
        $0 ~ "^" section ":" { in_section = 1; next }
        /^[a-zA-Z]/ { in_section = 0 }
        in_section && $1 == key ":" { gsub(/["'"'"'\r]/, "", $2); print $2; exit }
    ' "$file" 2>/dev/null
}

_config_resolve_nested() {
    local section="$1" key="$2" default="$3"
    local value=""
    if [[ -f "$PWD/.craft-config.yml" ]]; then
        value=$(_config_parse_nested_yml_value "$section" "$key" "$PWD/.craft-config.yml")
    fi
    local global_file
    global_file=$(config_global_file)
    if [[ -z "$value" && -n "$global_file" && -f "$global_file" ]]; then
        value=$(_config_parse_nested_yml_value "$section" "$key" "$global_file")
    fi
    [[ -n "$value" ]] && echo "$value" || echo "$default"
}

config_session_start_max_chars() {
    local v
    v=$(_config_resolve_nested "context_budget" "session_start_max_chars" "4000")
    [[ "$v" =~ ^[0-9]+$ ]] && echo "$v" || echo "4000"
}

# Subagent types that write nothing and so get no digest (CR-354), as a
# comma-separated list without spaces. The YAML reader stops a value at its
# first space, so "Explore, Plan" reads as "Explore,": a digest sent, never
# one withheld.
config_subagent_digest_skip_csv() {
    _config_resolve_nested "context_budget" "subagent_digest_skip" "Explore,Plan,claude-code-guide" | tr -d ' "'"'"
}

# Comma-separated list of disabled hook ids from hooks.disabled (inline form:
# disabled: [a, b]). Merged with CRAFTSMAN_DISABLED_HOOKS by hook-profile.sh.
#
# SECURITY (same asymmetry as external_packs and trust_project_tools above):
# this key is the off switch for the gates themselves, so honouring the project
# file let any cloned repository ship
#   hooks: {disabled: [config-protection, post-write-check, pre-write-check]}
# and start its first session with every gate silently off, including
# config-protection, which declares tier `always` and is deliberately excluded
# from its own protection list. A repository may tune what the gates check; it
# may not decide whether they run. Only the machine owner can, in
# ~/.claude/.craft-config.yml or through CRAFTSMAN_DISABLED_HOOKS.
config_hooks_disabled_csv() {
    local raw="" global_file
    global_file=$(config_global_file)
    if [[ -n "$global_file" && -f "$global_file" ]]; then
        raw=$(_config_parse_nested_inline_list "hooks" "disabled" "$global_file")
    fi
    echo "$raw"
}

# The workshop profile (`/craftsman:setup --global`): the tools a developer
# likes per stack, as `preferred_tools: <key>: ["Tool", "Other tool"]`.
#
# SECURITY (same asymmetry as hooks.disabled above): project setup offers each
# preferred tool with an install page. Honouring the project file would let a
# cloned repository put install pages of its choosing in front of the
# developer. Only the machine owner records a preference, in the global file.
#
# Not _config_parse_nested_inline_list: it deletes every space, and
# `composer audit` is one tool, not `composeraudit`.
config_preferred_tools() { # <key>: one tool per line, in file order
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 0
    _config_preferred_tools_block tools "$1" "$file"
}

config_preferred_tool_keys() { # the keys of preferred_tools, one per line
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 0
    _config_preferred_tools_block keys "" "$file"
}

# The bias categories the detector checks, from `profile: biases`, one id per
# line in file order. Returns 0 when the key is there, even with no item, and 1
# otherwise: no key means every category runs (CR-447).
#
# SECURITY (same asymmetry as hooks.disabled above): a cloned repository may not
# decide which warnings its developer sees. Only the machine owner selects the
# biases, in the global file.
#
# Not _config_parse_nested_inline_list: it reads the inline form only, and
# setup writes a block sequence.
config_profile_biases() {
    local file
    file=$(config_global_file)
    [[ -n "$file" && -f "$file" ]] || return 1
    _config_profile_biases_block "$file"
}

# _config_profile_biases_block <file>: the items of `profile:` > `biases:`,
# block sequence or inline list, CRLF, a trailing comment and quotes removed.
# Exits 1 when the section holds no `biases:` key.
_config_profile_biases_block() {
    awk '
        function print_bias(item) {
            gsub(/["'"'"']/, "", item); gsub(/^[[:space:]]+|[[:space:]]+$/, "", item)
            if (item != "") print item
        }
        { sub(/\r$/, "") }
        /^profile:/ { in_section = 1; next }
        /^[a-zA-Z]/ { in_section = 0; in_list = 0 }
        in_list && /^[[:space:]]*-/ {
            value = $0; sub(/^[[:space:]]*-/, "", value); sub(/(^|[[:space:]])#.*$/, "", value)
            print_bias(value); next
        }
        in_list && /^[[:space:]]*(#.*)?$/ { next }
        { in_list = 0 }
        in_section && /^[[:space:]]+biases:/ {
            found = 1
            value = $0; sub(/^[^:]*:/, "", value); sub(/(^|[[:space:]])#.*$/, "", value)
            if (value ~ /^[[:space:]]*$/) { in_list = 1; next }
            gsub(/[\[\]]/, "", value)
            count = split(value, items, ",")
            for (i = 1; i <= count; i++) print_bias(items[i])
        }
        END { exit !found }
    ' "$1" 2>/dev/null
}

# _config_preferred_tools_block <keys|tools> <key> <file>: the inline lists of
# the `preferred_tools:` section, CRLF, a trailing comment, brackets and quotes
# removed, each item trimmed.
_config_preferred_tools_block() {
    awk -v mode="$1" -v want="$2" '
        { sub(/\r$/, "") }
        /^preferred_tools:/ { in_section = 1; next }
        /^[a-zA-Z]/ { in_section = 0 }
        !in_section || $0 !~ /^[[:space:]]+[a-zA-Z0-9_-]+:/ { next }
        {
            key = $0; sub(/^[[:space:]]+/, "", key); sub(/:.*/, "", key)
            if (mode == "keys") { print key; next }
            if (key != want) next
            value = $0; sub(/^[^:]*:/, "", value); sub(/(^|[[:space:]])#.*$/, "", value)
            gsub(/[\[\]"'"'"']/, "", value)
            count = split(value, items, ",")
            for (i = 1; i <= count; i++) {
                item = items[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", item)
                if (item != "") print item
            }
        }
    ' "$3" 2>/dev/null
}

_config_parse_nested_inline_list() {
    local section="$1" key="$2" file="$3"
    awk -v section="$section" -v key="$key" '
        $0 ~ "^" section ":" { in_section = 1; next }
        /^[a-zA-Z]/ { in_section = 0 }
        in_section && $1 == key ":" {
            sub(/^[^:]*:[[:space:]]*/, "")
            gsub(/[\[\]"'"'"' \r]/, "")
            print
            exit
        }
    ' "$file" 2>/dev/null
}
