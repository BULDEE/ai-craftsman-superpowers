#!/usr/bin/env bash
# shellcheck disable=SC2034 # the PLUGIN_*_DIR folders are what the callers read
# =============================================================================
# Plugin Dirs - the plugin's folders, each named in full after its root.
#
# Usage:
#   source "<hooks/lib>/plugin-dirs.sh"
#   plugin_dirs_resolve     # sets the PLUGIN_*_DIR folders
#   plugin_dirs_from_host   # the same, from a root a host names, else returns 1
#   plugin_dirs_own         # the same, beside this file only
# craftsman-ignore: SH001 (wrong: a sourced library runs under its caller's set -u)
# =============================================================================

# The Claude directory refuses a script word that names the plugin root alone,
# or the root followed by a value set at run time: the root holds the files of
# the plugin's mod, and such a word could reach them after the directory
# checked them (CR-422). So no caller holds the root. Each folder a caller
# reads is written out after every root a host may name, in the order the
# hosts name one: Claude Code's (also Codex, the exported gates, the tests),
# then Kimi's (Kimi starts every hook from the hooks folder under it, so there
# it names the folders beside this file), then the folders beside this file.
# A root is taken when it is set and not empty, which is when the hooks
# folder under it is not the bare "/hooks". Resolved on each call, never once
# at source time: a test or a caller sets the root for one call.

plugin_dirs_resolve() {
    plugin_dirs_from_host || plugin_dirs_own
}

plugin_dirs_from_host() {
    if [[ "${CLAUDE_PLUGIN_ROOT:-}/hooks" != "/hooks" ]]; then
        _plugin_dirs_claude
        return 0
    fi
    if [[ "${KIMI_PLUGIN_ROOT:-}/hooks" != "/hooks" ]]; then
        _plugin_dirs_kimi
        return 0
    fi
    return 1
}

_plugin_dirs_claude() { # craftsman-ignore: WARN-SH001 (wrong: the folders are what the caller reads after the call, a local would drop them)
    PLUGIN_PACKS_DIR="${CLAUDE_PLUGIN_ROOT}/packs"
    PLUGIN_SKILLS_DIR="${CLAUDE_PLUGIN_ROOT}/skills"
    PLUGIN_AGENTS_DIR="${CLAUDE_PLUGIN_ROOT}/agents"
    PLUGIN_KNOWLEDGE_DIR="${CLAUDE_PLUGIN_ROOT}/knowledge"
    PLUGIN_HOOKS_DIR="${CLAUDE_PLUGIN_ROOT}/hooks"
    PLUGIN_MANIFEST_DIR="${CLAUDE_PLUGIN_ROOT}/.claude-plugin"
    PLUGIN_CI_DIR="${CLAUDE_PLUGIN_ROOT}/ci"
}

_plugin_dirs_kimi() { # craftsman-ignore: WARN-SH001 (wrong: the folders are what the caller reads after the call, a local would drop them)
    PLUGIN_PACKS_DIR="${KIMI_PLUGIN_ROOT}/packs"
    PLUGIN_SKILLS_DIR="${KIMI_PLUGIN_ROOT}/skills"
    PLUGIN_AGENTS_DIR="${KIMI_PLUGIN_ROOT}/agents"
    PLUGIN_KNOWLEDGE_DIR="${KIMI_PLUGIN_ROOT}/knowledge"
    PLUGIN_HOOKS_DIR="${KIMI_PLUGIN_ROOT}/hooks"
    PLUGIN_MANIFEST_DIR="${KIMI_PLUGIN_ROOT}/.claude-plugin"
    PLUGIN_CI_DIR="${KIMI_PLUGIN_ROOT}/ci"
}

# This file sits in hooks/lib: each folder is that path with hooks/lib
# replaced by the folder's own name, as a string. Nothing changes directory
# into the root to find it.
plugin_dirs_own() {
    local lib
    lib="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
    PLUGIN_PACKS_DIR="${lib%/hooks/lib}/packs"
    PLUGIN_SKILLS_DIR="${lib%/hooks/lib}/skills"
    PLUGIN_AGENTS_DIR="${lib%/hooks/lib}/agents"
    PLUGIN_KNOWLEDGE_DIR="${lib%/hooks/lib}/knowledge"
    PLUGIN_HOOKS_DIR="${lib%/hooks/lib}/hooks"
    PLUGIN_MANIFEST_DIR="${lib%/hooks/lib}/.claude-plugin"
    PLUGIN_CI_DIR="${lib%/hooks/lib}/ci"
}
