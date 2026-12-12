#!/usr/bin/env bash
# =============================================================================
# Nothing may point at a skill it cannot start.
#
# /craftsman:workflow told the model "Invoking /craftsman:design..." for four
# steps, and five agents declared skills in frontmatter, while sixteen of the
# twenty-two skills carry disable-model-invocation: true. The model has no legal
# path to those: the Skill tool answers "cannot be used with Skill tool due to
# disable-model-invocation" and the workflow dies mid-pipeline. Nothing caught
# it because no test crossed a reference with its target's invocation policy.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

# Frontmatter only: a fenced example of a locked skill in the body is prose,
# not a declaration, and must not read as one.
frontmatter() {
    awk 'NR==1 && $0=="---"{inside=1;next} inside && $0=="---"{exit} inside' "$1"
}

skill_file() {
    echo "$ROOT_DIR/skills/${1#craftsman:}/SKILL.md"
}

skill_is_locked() {
    local target
    target="$(skill_file "$1")"
    [[ -f "$target" ]] || return 1
    frontmatter "$target" | grep -q '^disable-model-invocation:[[:space:]]*true'
}

# The agent a skill forks into, if any. An agent declaring such a skill would
# fork into itself.
skill_bound_agent() {
    local target
    target="$(skill_file "$1")"
    [[ -f "$target" ]] || return 0
    frontmatter "$target" | sed -n 's/^agent:[[:space:]]*//p' | head -1
}

agent_declared_skills() {
    awk '/^skills:/{inside=1;next}
         inside && /^[[:space:]]*-[[:space:]]/{sub(/^[[:space:]]*-[[:space:]]*/,"");print;next}
         inside{exit}' "$1"
}

echo ""
echo "=== Agent frontmatter only declares skills the agent can start ==="

AGENT_FILES=$(find "$ROOT_DIR/agents" "$ROOT_DIR/packs" -name '*.md' -path '*agents*' 2>/dev/null | sort)
DECLARED_TOTAL=0

for agent_file in $AGENT_FILES; do
    agent_name="$(frontmatter "$agent_file" | sed -n 's/^name:[[:space:]]*//p' | head -1)"
    [[ -n "$agent_name" ]] || agent_name="$(basename "$agent_file" .md)"
    rel="${agent_file#"$ROOT_DIR"/}"

    for declared in $(agent_declared_skills "$agent_file"); do
        DECLARED_TOTAL=$((DECLARED_TOTAL + 1))
        target="$(skill_file "$declared")"

        if [[ ! -f "$target" ]]; then
            log_fail "$rel declares $declared" "no such skill: ${target#"$ROOT_DIR"/}"
            continue
        fi
        if skill_is_locked "$declared"; then
            log_fail "$rel declares $declared" \
                "$declared has disable-model-invocation: true - the agent can never start it"
            continue
        fi
        bound="$(skill_bound_agent "$declared")"
        if [[ "${bound#craftsman:}" == "$agent_name" ]]; then
            log_fail "$rel declares $declared" \
                "$declared is bound to agent $bound - declaring it here forks the agent into itself"
            continue
        fi
        log_pass "$rel declares $declared (invocable, no self-fork)"
    done
done

if [[ $DECLARED_TOTAL -eq 0 ]]; then
    log_fail "no agent skill declaration found" "the check above verified nothing"
fi

echo ""
echo "=== No skill claims to invoke a skill the model cannot invoke ==="

INVOKES_TOTAL=0

for skill_md in "$ROOT_DIR"/skills/*/SKILL.md; do
    [[ -f "$skill_md" ]] || continue
    rel="${skill_md#"$ROOT_DIR"/}"

    claims=$(grep -oE '^\*\*Invokes:\*\*.*/craftsman:[a-z-]+' "$skill_md" \
        | grep -oE '/craftsman:[a-z-]+' | sort -u)

    for claim in $claims; do
        INVOKES_TOTAL=$((INVOKES_TOTAL + 1))
        name="craftsman:${claim#/craftsman:}"

        if [[ ! -f "$(skill_file "$name")" ]]; then
            log_fail "$rel claims to invoke $claim" "no such skill"
        elif skill_is_locked "$name"; then
            log_fail "$rel claims to invoke $claim" \
                "$name is user-invoked only - say 'Hands off to' and print the command instead"
        else
            log_pass "$rel claims to invoke $claim (invocable)"
        fi
    done
done

if [[ $INVOKES_TOTAL -eq 0 ]]; then
    log_fail "no '**Invokes:**' claim found" "the check above verified nothing"
fi

echo ""
echo "=== A forking skill and its bound agent declare the same model ==="

# The platform does not document which model wins when a skill says `model: X`
# and its `agent:`-bound definition says `model: Y`. Ambiguity here means the
# review may silently run a tier below what the docs promise. The only safe
# state is agreement.
agent_file_for() {
    local name="${1#craftsman:}" candidate
    for candidate in "$ROOT_DIR/agents/$name.md" "$ROOT_DIR"/packs/*/agents/"$name".md; do
        [[ -f "$candidate" ]] && { echo "$candidate"; return 0; }
    done
    return 1
}

declared_model() {
    frontmatter "$1" | sed -n 's/^model:[[:space:]]*//p' | head -1
}

fork_models_agree() {
    [[ -n "$1" && "$1" == "$2" ]]
}

FORKS_CHECKED=0
for skill_md in "$ROOT_DIR"/skills/*/SKILL.md; do
    [[ -f "$skill_md" ]] || continue
    skill_fm="$(frontmatter "$skill_md")"
    echo "$skill_fm" | grep -q '^context:[[:space:]]*fork' || continue
    bound="$(echo "$skill_fm" | sed -n 's/^agent:[[:space:]]*//p' | head -1)"
    [[ -n "$bound" ]] || continue

    FORKS_CHECKED=$((FORKS_CHECKED + 1))
    rel="${skill_md#"$ROOT_DIR"/}"
    skill_model="$(declared_model "$skill_md")"

    agent_md="$(agent_file_for "$bound")" || {
        log_fail "$rel forks into $bound" "no agent definition found"
        continue
    }
    agent_model="$(declared_model "$agent_md")"

    if fork_models_agree "$skill_model" "$agent_model"; then
        log_pass "$rel and $bound agree on model: $skill_model"
    else
        log_fail "$rel forks into $bound" \
            "skill declares model '$skill_model', agent declares '$agent_model' - precedence is undocumented, they must agree"
    fi
done

# No skill forks since ADR-0028, so the loop above is empty and its green means
# nothing on its own. Zero forks is the intended state, not a defect, so the
# liveness proof moves to a fixture: the same extraction and the same comparison
# run against a mismatched pair, and must report the mismatch. Re-adding a fork
# then lands on a guard that has been seen red.
if [[ $FORKS_CHECKED -eq 0 ]]; then
    FIXTURE_DIR="$CLAUDE_PLUGIN_DATA/fork-model-fixtures"
    mkdir -p "$FIXTURE_DIR"

    printf -- '---\nname: forker\nmodel: opus\ncontext: fork\nagent: craftsman:mismatched\n---\n\n# Forker\n' \
        > "$FIXTURE_DIR/skill.md"
    printf -- '---\nname: mismatched\nmodel: sonnet\n---\n\n# Mismatched\n' \
        > "$FIXTURE_DIR/agent.md"

    fx_skill_model="$(declared_model "$FIXTURE_DIR/skill.md")"
    fx_agent_model="$(declared_model "$FIXTURE_DIR/agent.md")"

    if [[ "$fx_skill_model" == "opus" && "$fx_agent_model" == "sonnet" ]]; then
        log_pass "no forking skill: model extraction still reads both sides"
    else
        log_fail "no forking skill: model extraction is broken" \
            "read '$fx_skill_model' and '$fx_agent_model' from the fixtures"
    fi

    if ! fork_models_agree "$fx_skill_model" "$fx_agent_model"; then
        log_pass "no forking skill: a mismatched pair would still be rejected"
    else
        log_fail "no forking skill: a mismatched pair passes" \
            "the comparison cannot fail, so re-adding a fork would ship unguarded"
    fi

    if fork_models_agree "opus" "opus"; then
        log_pass "no forking skill: a matching pair would still be accepted"
    else
        log_fail "no forking skill: a matching pair is rejected" "the comparison rejects everything"
    fi
fi

echo ""
echo "=== /craftsman:team stays model-invocable ==="

if skill_is_locked "craftsman:team"; then
    log_fail "craftsman:team is locked" \
        "the workflow orchestrator is documented as able to start it"
else
    log_pass "craftsman:team is model-invocable"
fi

# Interactive, and teammates are spawned into the live session. A fork would
# strand both.
if frontmatter "$(skill_file craftsman:team)" | grep -q '^context:[[:space:]]*fork'; then
    log_fail "craftsman:team runs in a fork" \
        "it asks the user questions and spawns teammates - both need the main session"
else
    log_pass "craftsman:team runs in the main session"
fi

echo ""
echo "=== design, refactor and spec start on their narrow triggers (ADR-0034) ==="

for craft in design refactor spec; do
    craft_fm="$(frontmatter "$(skill_file "craftsman:$craft")")"
    if skill_is_locked "craftsman:$craft"; then
        log_fail "craftsman:$craft is locked" "ADR-0034 lets the model start it on its trigger"
    else
        log_pass "craftsman:$craft is model-invocable"
    fi
    # A fork carries neither the conversation nor the user's attachments (ADR-0028).
    if printf '%s\n' "$craft_fm" | grep -qE '^(disable-model-invocation|context|agent):'; then
        log_fail "craftsman:$craft declares a lock, a context or an agent" \
            "$(printf '%s\n' "$craft_fm" | grep -E '^(disable-model-invocation|context|agent):' | tr '\n' ' ')"
    else
        log_pass "craftsman:$craft runs in the main session, no lock key"
    fi
done

DESIGN_MD="$(skill_file craftsman:design)"
if frontmatter "$DESIGN_MD" | grep -q '^paths:'; then
    log_fail "design is confined by paths:" "a pattern decision is not limited to domain files"
else
    log_pass "design carries no paths: key"
fi
if grep -q '^\*\*Type:\*\*.*Pattern: <name>' "$DESIGN_MD" && grep -q 'knowledge/patterns.md' "$DESIGN_MD" \
    && grep -qi 'no pattern' "$DESIGN_MD"; then
    log_pass "design decides a pattern: Pattern: in Phase 3, knowledge/patterns.md, no pattern as an alternative"
else
    log_fail "design decides a pattern" "Phase 3 Pattern:, knowledge/patterns.md or the no-pattern alternative is missing"
fi

LEGACY_LINE="$(grep '/craftsman:legacy cover' "$(skill_file craftsman:refactor)")"
if [[ -n "$LEGACY_LINE" && "$LEGACY_LINE" == *'**Hands off to:**'* && "$LEGACY_LINE" != *[Rr]oute\ to* ]]; then
    log_pass "refactor hands off to /craftsman:legacy cover, never routes the model to it"
else
    log_fail "refactor Step 0 routes the model to a locked skill" "${LEGACY_LINE:-no line names /craftsman:legacy cover}"
fi

echo ""
echo "=== native teams gate on the flag, never on a removed tool ==="

# TeamCreate and TeamDelete were removed from Claude Code in v2.1.178. Claude
# Code now lists them as expected-absent, so any instruction that calls one, or
# that reads its absence as a broken environment, degrades every session to
# parallel subagent dispatch. Prose that documents the removal is fine; a call
# or a conditional is not.
TEAM_TOOL_OFFENDERS=""
for f in "$(skill_file craftsman:team)" "$ROOT_DIR/agents/team-lead.md"; do
    [[ -f "$f" ]] || continue
    if grep -nE 'Team(Create|Delete)\(|Use the `Team(Create|Delete)` tool|if Team(Create|Delete) fails|Team(Create|Delete) (fails|is missing|not (available|found))' "$f" >/dev/null 2>&1; then
        TEAM_TOOL_OFFENDERS="$TEAM_TOOL_OFFENDERS $f"
    fi
    if grep -nE '^[[:space:]]*-[[:space:]]*Team(Create|Delete)[[:space:]]*$' "$f" >/dev/null 2>&1; then
        TEAM_TOOL_OFFENDERS="$TEAM_TOOL_OFFENDERS $f(frontmatter)"
    fi
done

if [[ -n "$TEAM_TOOL_OFFENDERS" ]]; then
    log_fail "removed team tools drive a decision:$TEAM_TOOL_OFFENDERS" \
        "TeamCreate/TeamDelete no longer exist - gate on CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS instead"
else
    log_pass "no call to or conditional on TeamCreate/TeamDelete"
fi

echo ""
echo "=== No hook tells the model to start a locked skill ==="

# A hook's text reaches the model (additionalContext, a refusal reason, the
# stderr of exit 2). "Consider running /craftsman:verify" told it to start a
# skill the Skill tool refuses (red team A1), and this test read skill bodies
# only. A line naming a locked skill after run/running/invoke must address
# the user ("ask the user", "the user").
HOOK_MISS=""
for hook in "$ROOT_DIR"/hooks/*.sh; do
    while IFS= read -r hit; do
        [[ -z "$hit" ]] && continue
        name="craftsman:$(printf '%s' "$hit" | grep -oE '/craftsman:[a-z-]+' | head -1 | cut -d: -f2)"
        skill_is_locked "$name" || continue
        printf '%s' "$hit" | grep -qiE 'the user|ask (them|the)' && continue
        HOOK_MISS+=" [${hook##*/}: ${hit:0:90}]"
    done <<< "$(grep -iE '(run|running|invoke|use) /craftsman:[a-z-]+' "$hook" | grep -vE '^[[:space:]]*#')"
done
if [[ -z "$HOOK_MISS" ]]; then
    log_pass "every hook line that names a locked skill addresses the user"
else
    log_fail "a hook tells the model to start a locked skill" "$HOOK_MISS"
fi

# Every skill names itself, and the name is its directory's. Claude Code does
# not need the field (it falls back to the directory), and the CI job only
# refuses a mismatch. Kimi's own plugin validator refuses a skill without it:
# `skills/factory/SKILL.md` read "frontmatter is missing name" there while the
# other twenty-two carried one (checked against the validator bundled with
# Kimi 1.0.17).
# A pack command is the SOURCE of its skill: the pack loader copies it over
# skills/<name>/SKILL.md at every session start, so a name added to the copy
# alone is gone at the next one (it was, for factory). Both are checked.
NAME_MISS=""
for skill_file in "$ROOT_DIR"/skills/*/SKILL.md "$ROOT_DIR"/packs/*/commands/*.md; do
    if [[ "$skill_file" == */commands/*.md ]]; then
        skill_dir=$(basename "$skill_file" .md)
    else
        skill_dir=$(basename "$(dirname "$skill_file")")
    fi
    declared=$(awk 'NR==1 && $0=="---" {f=1; next} f && $0=="---" {exit} f && /^name:/ {sub(/^name:[[:space:]]*/, ""); gsub(/["'"'"']/, ""); print; exit}' "$skill_file")
    [[ "$declared" == "$skill_dir" ]] || NAME_MISS+=" [${skill_dir}: '${declared}']"
done
if [[ -z "$NAME_MISS" ]]; then
    log_pass "every skill and every pack command declares a name equal to its directory (Kimi requires it)"
else
    log_fail "a skill has no name, or a different one" "$NAME_MISS"
fi

test_summary
