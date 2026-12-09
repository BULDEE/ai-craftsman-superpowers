#!/usr/bin/env bash
# =============================================================================
# The tree the Claude plugin directory reads (CR-419).
#
# scripts/directory-tree.sh builds it from a ref and checks it against the
# directory's limits. This builds it from HEAD, holds it to what an install
# needs and what the directory refuses, runs the pipeline script the tree
# keeps (the factory's gate and the setup skill's baseline call it), then
# seeds one copy per check of `check`, each of which must fail with its own
# message.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

TREE_SCRIPT="$ROOT_DIR/scripts/directory-tree.sh"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-directory-tree.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
TREE="$WORK/tree"
mkdir -p "$TREE"

echo ""
echo "=== The tree built from HEAD ==="

BUILD_CODE=0
BUILD_OUT=$(bash "$TREE_SCRIPT" build HEAD "$TREE" 2>&1) || BUILD_CODE=$?
assert_exit_code "the tree builds from HEAD and checks clean" 0 "$BUILD_CODE"

COUNT=$(find "$TREE" -type f | wc -l | tr -d ' ')
[[ "$COUNT" -gt 0 && "$COUNT" -le 512 ]] && log_pass "the tree holds $COUNT files, within the 512 the directory reads" \
    || log_fail "file count" "$COUNT files: $BUILD_OUT"

for kept in .claude-plugin/plugin.json .claude-plugin/icon.svg README.md hooks/hooks.json \
    ci/craftsman-ci.sh bin/craftsman-ci ci/doctrine-export.sh; do
    [[ -f "$TREE/$kept" ]] && log_pass "the tree holds $kept" || log_fail "missing from the tree" "$kept"
done

for left_out in bin/craftsman-grok-install ci/adapters ci/templates ci/host_hooks.py \
    packs/factory/connectors/linear.yml packs/factory/scripts/factorylib/linear_api.py mods; do
    [[ ! -e "$TREE/$left_out" ]] && log_pass "the tree leaves out $left_out" || log_fail "still in the tree" "$left_out"
done

# The cockpit mod stays out (CR-424): the directory accepts a mod only from
# Verified organizations. Its plugin.json names no file under mods/, and the
# repository's own still does, so an install from the repository keeps it.
TREE_KEYS=$(jq -r 'keys | join(" ")' "$TREE/.claude-plugin/plugin.json")
[[ " $TREE_KEYS " != *" hooks "* && " $TREE_KEYS " != *" types "* ]] \
    && log_pass "the tree's plugin.json names neither the mod's hooks nor its types" \
    || log_fail "plugin.json still names the mod" "$TREE_KEYS"
assert_contains "the repository's plugin.json still names the mod" \
    "$(jq -r '.hooks // ""' "$ROOT_DIR/.claude-plugin/plugin.json")" "./mods/"
[[ "$(jq -r '.version' "$TREE/.claude-plugin/plugin.json")" == "$(jq -r '.version' "$ROOT_DIR/.claude-plugin/plugin.json")" ]] \
    && log_pass "and keeps every other key, the version included" \
    || log_fail "plugin.json lost its version" "$TREE_KEYS"

# No hook RUNS a package launcher. Only a command position is judged: the
# start of a line, a command after one of the characters `;&|{`, a backtick,
# `$(` or a keyword, then the launcher and an argument, or a Python argv
# naming one. Names alone are not
# judged, and two are in the tree on purpose: post-bash-test-verify.sh holds
# `npx|bunx|...|uv run` in a regex that recognises the user's own test
# commands, and lib/test_scope.py names them in its docstring. Comment lines
# are skipped.
SHELL_RUN='(^|[;&|`{]|\$\(|(exec|then|do|else|xargs|command|env|time)[[:space:]])[[:space:]]*(npx|bunx|uvx|pipx|uv[[:space:]]+run)[[:space:]]+[^[:space:]|)]'
ARGV_RUN="[\"'](npx|bunx|uvx|pipx)[\"'][[:space:]]*,|[\"']uv[\"'][[:space:]]*,[[:space:]]*[\"']run[\"']|[\"'](npx|bunx|uvx|pipx|uv[[:space:]]+run)[[:space:]]+[A-Za-z@]"
_launcher_runs() { # <hooks dir>: the lines that run a launcher
    grep -rnE "$SHELL_RUN|$ARGV_RUN" "$1" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true
}
RUNS=$(_launcher_runs "$TREE/hooks")
[[ -z "$RUNS" ]] && log_pass "no hook script runs a package launcher (npx, bunx, uvx, pipx, uv run)" \
    || log_fail "a hook runs a launcher" "$(head -3 <<< "$RUNS" | sed "s|$TREE/||")"
mkdir -p "$WORK/launchers"
printf '#!/usr/bin/env bash\nout=$(npx eslint .)\n' > "$WORK/launchers/seeded.sh"
printf 'import subprocess\nsubprocess.run(["uvx", "ruff"])\n' > "$WORK/launchers/seeded.py"
[[ "$(_launcher_runs "$WORK/launchers" | grep -c .)" -eq 2 ]] && log_pass "control: the scan catches a launcher run from bash and from Python argv" \
    || log_fail "launcher scan control" "$(_launcher_runs "$WORK/launchers")"

# No shipped script names the plugin root alone (CR-422). The root holds the
# mod's files (mods/), and the directory refuses a word that names it alone
# or follows it with a value set at run time: such a word could reach them
# after the directory checked them. Judged as the directory judged them: an
# expansion of a variable whose name ends in PLUGIN_ROOT with a default value,
# with ":+" (refused on plugin-dirs.sh at 7906f14), with nothing after it, or
# with a slash and a value set at run time. A literal folder after the slash
# passes, after the bare name or after an empty default (":-}", accepted at
# 290c3df). Shell scripts only (*.sh and bin/), comment lines skipped.
ROOT_WORD='\$\{?[A-Za-z_]*PLUGIN_ROOT(:-\}($|[^/]|/($|[^A-Za-z0-9._]))|:-[^}]|:[=?+]|-|\}?$|\}?[^A-Za-z0-9_/:}]|\}?/($|[^A-Za-z0-9._]))'
_root_words() { # <tree>: the shell lines with a word naming the root alone
    grep -rnE --include='*.sh' "$ROOT_WORD" "$1" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true
    grep -nE "$ROOT_WORD" "$1"/bin/* 2>/dev/null | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true
}
ROOT_WORDS=$(_root_words "$TREE")
[[ -z "$ROOT_WORDS" ]] && log_pass "no shipped script names the plugin root alone or follows it with a value set at run time" \
    || log_fail "a script names the plugin root alone" "$(head -3 <<< "$ROOT_WORDS" | sed "s|$TREE/||")"
mkdir -p "$WORK/root-words/bin"
cat > "$WORK/root-words/seeded.sh" <<'SEEDED'
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$PLUGIN_ROOT}"
LIB_DIR="${CLAUDE_PLUGIN_ROOT:-${KIMI_PLUGIN_ROOT:-$(pwd)}}/hooks/lib"
_plugin_root="${CLAUDE_PLUGIN_ROOT:-${KIMI_PLUGIN_ROOT:-}}"
git_hooks_install "$PLUGIN_ROOT" "$1"
source "${CLAUDE_PLUGIN_ROOT}/$lib"
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/config.sh"
[[ -n "${KIMI_PLUGIN_ROOT:+set}" ]] && dir="${KIMI_PLUGIN_ROOT}/packs"
[[ "${KIMI_PLUGIN_ROOT:-}/hooks" != "/hooks" ]] && dir="${KIMI_PLUGIN_ROOT}/packs"
SEEDED
printf '#!/usr/bin/env bash\ncd "$CLAUDE_PLUGIN_ROOT" || exit 2\n' > "$WORK/root-words/bin/tool"
[[ "$(_root_words "$WORK/root-words" | grep -c .)" -eq 7 ]] && log_pass "control: the scan catches the seven root-alone words, :+ among them, and passes a literal folder after the name or an empty default" \
    || log_fail "root word scan control" "$(_root_words "$WORK/root-words")"

echo ""
echo "=== The pipeline script the tree keeps still runs ==="

PROJECT="$WORK/project"
mkdir -p "$PROJECT/src" "$WORK/home" "$WORK/data"
( cd "$PROJECT" && git init -q . )
printf '<?php\nclass Bad {}\n' > "$PROJECT/src/Bad.php"
SCAN_CODE=0
SCAN=$(cd "$PROJECT" && HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$TREE/ci/craftsman-ci.sh" --format json src 2>/dev/null) || SCAN_CODE=$?
if [[ "$SCAN_CODE" -eq 2 ]] && jq -e '[.violations[].rule] | index("PHP002")' <<< "$SCAN" >/dev/null 2>&1; then
    log_pass "the tree's craftsman-ci.sh judges a project without ci/adapters/ (PHP002 found, exit 2)"
else
    log_fail "tree scan" "exit=$SCAN_CODE $(head -c 200 <<< "$SCAN")"
fi
PIPE_CODE=0
PIPE=$(cd "$PROJECT" && HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$TREE/ci/craftsman-ci.sh" ci 2>&1) || PIPE_CODE=$?
assert_exit_code "the pipeline mode refuses to run without its adapters" 2 "$PIPE_CODE"
assert_contains "and says where the pipeline mode runs from" "$PIPE" "checkout of the BULDEE/ai-craftsman-superpowers repository"
INIT_CODE=0
INIT=$(cd "$PROJECT" && HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$TREE/ci/craftsman-ci.sh" init --provider github 2>&1) || INIT_CODE=$?
assert_exit_code "init refuses without the templates the tree leaves out" 2 "$INIT_CODE"
assert_contains "and names where the templates are" "$INIT" "ci/templates/ in the BULDEE/ai-craftsman-superpowers repository"
[[ ! -e "$PROJECT/.github/workflows/craftsman-quality-gate.yml" ]] && log_pass "and writes no workflow" \
    || log_fail "init wrote a workflow" "without a template"
EXPORT_CODE=0
EXPORT=$(cd "$PROJECT" && HOME="$WORK/home" CLAUDE_PLUGIN_DATA="$WORK/data" \
    bash "$TREE/ci/craftsman-ci.sh" export --target grok-hooks 2>&1) || EXPORT_CODE=$?
assert_exit_code "the export to other hosts refuses without host_hooks.py" 2 "$EXPORT_CODE"
assert_contains "and says where it runs from" "$EXPORT" "does not carry the export to other hosts"

echo ""
echo "=== Each check of the directory fails where the directory would ==="

_seeded() { # <name>: a fresh copy of the tree to break
    cp -R "$TREE" "$WORK/$1"
    printf '%s' "$WORK/$1"
}
_expect_refused() { # <label> <dir> <message>
    local code=0 out
    out=$(bash "$TREE_SCRIPT" check "$2" 2>&1) || code=$?
    if [[ "$code" -eq 1 && "$out" == *"$3"* ]]; then
        log_pass "$1"
    else
        log_fail "$1" "exit=$code $(head -c 200 <<< "$out")"
    fi
}

CASE=$(_seeded instruction)
printf '# instructions\n' > "$CASE/skills/CLAUDE.md"
_expect_refused "an extra CLAUDE.md is refused" "$CASE" "instruction file the directory refuses: skills/CLAUDE.md"

CASE=$(_seeded link)
ln -s ../README.md "$CASE/hooks/readme-link"
_expect_refused "a symbolic link is refused" "$CASE" "symbolic link: hooks/readme-link"

CASE=$(_seeded oversized)
head -c 307200 /dev/zero | tr '\0' 'a' > "$CASE/knowledge/oversized.md"
_expect_refused "a 300 KiB text file is refused" "$CASE" "over 256 KiB: knowledge/oversized.md"

CASE=$(_seeded image)
cp "$ROOT_DIR/.claude-plugin/icon.png" "$CASE/.claude-plugin/icon.png"
_expect_refused "an image in the tree is refused" "$CASE" "image or font the directory holds: .claude-plugin/icon.png"

CASE=$(_seeded no-icon)
rm -f "$CASE/.claude-plugin/icon.svg"
_expect_refused "a tree without its icon is refused" "$CASE" "no icon: .claude-plugin/icon.svg"

CASE=$(_seeded mod)
printf '{ "modules": ["./cockpit/register.tsx"] }\n' > "$CASE/hooks/cockpit.json"
_expect_refused "a mod is refused" "$CASE" "mod the directory accepts only from Verified organizations: hooks/cockpit.json"

CASE=$(_seeded dangling)
jq '. + {types: "./mods/cockpit/types/index.d.ts"}' "$TREE/.claude-plugin/plugin.json" > "$CASE/.claude-plugin/plugin.json"
_expect_refused "a plugin.json naming a path the tree lacks is refused" "$CASE" \
    "plugin.json names a path the tree does not hold: ./mods/cockpit/types/index.d.ts"

CASE=$(_seeded crowded)
mkdir -p "$CASE/filler"
missing=$((513 - $(find "$CASE" -type f | wc -l | tr -d ' ')))
for ((number = 1; number <= missing; number++)); do : > "$CASE/filler/file-$number"; done
_expect_refused "513 files are refused" "$CASE" "too many files: 513"

test_summary
