#!/usr/bin/env bash
# =============================================================================
# Native Hermes plugin (ADR-0029, CR-49/CR-50).
#
# The plugin is python driven by the Hermes gateway; these tests import the
# module the way Hermes does (register(ctx) with a fake ctx) and drive the
# handlers against a fixture repository. The metrics path runs with
# CRAFTSMAN_NO_SQLITE_CLI=1 on purpose: the Hermes image has no sqlite3
# binary, so the python fallback is the path that must hold.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"
source "$SCRIPT_DIR/../lib/yaml-parity.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/craftsman-hermes-plugin.XXXXXX")
DATA="$WORK/data"
mkdir -p "$DATA" "$WORK/repo/src"
: > "$DATA/.legacy-adopted"

echo ""
echo "=== Hermes native plugin ==="

cd "$WORK/repo" && git init -q . 2>/dev/null
printf 'const ok = 1;\nexport { ok };\n' > src/Ok.ts
git add -A >/dev/null 2>&1
git -c user.email=t@t -c user.name=t commit -qm fixtures >/dev/null 2>&1

PYOUT="$WORK/driver.out"
CLAUDE_PLUGIN_DATA="$DATA" CRAFTSMAN_NO_SQLITE_CLI=1 REPO="$WORK/repo" ROOT="$ROOT_DIR" \
python3 - > "$PYOUT" 2>"$WORK/driver.err" <<'PYEOF'
import json, os, sys
from pathlib import Path

root = Path(os.environ["ROOT"])
repo = os.environ["REPO"]
sys.path.insert(0, str(root))
import importlib.util
spec = importlib.util.spec_from_file_location("cp", root / "adapters" / "hermes" / "craftsman_plugin.py")
cp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cp)


class FakeCtx:
    def __init__(self):
        self.hooks, self.commands, self.skills = {}, {}, {}
    def get_config(self, key, default=None):
        return default
    def register_hook(self, event, cb):
        self.hooks[event] = cb
    def register_command(self, name, handler, description="", args_hint=""):
        self.commands[name] = handler
    def register_skill(self, name, path):
        self.skills[name] = path


def report(label, ok, detail=""):
    print(("ok " if ok else "not ok ") + label + ((" # " + detail) if detail and not ok else ""))


ctx = FakeCtx()
cp.register(ctx)
report("register wires pre_verify, pre_llm_call, pre_tool_call, /craftsman and the quality skill",
       set(ctx.hooks) == {"pre_verify", "pre_llm_call", "pre_tool_call"}
       and "craftsman" in ctx.commands and "craftsman-quality" in ctx.skills,
       f"hooks={sorted(ctx.hooks)} cmds={sorted(ctx.commands)} skills={sorted(ctx.skills)}")

report("the six curated coding skills are registered alongside the doctrine",
       {"craftsman-refactor", "craftsman-legacy", "craftsman-debug",
        "craftsman-test", "craftsman-spec", "craftsman-design"} <= set(ctx.skills),
       f"skills={sorted(ctx.skills)}")

pre_verify = ctx.hooks["pre_verify"]

with open(os.path.join(repo, "src", "Bad.ts"), "w") as fh:
    fh.write("const bad: any = 1;\n")
directive = pre_verify(session_id="s1", coding=True, attempt=0, changed_paths=["src/Bad.ts"], cwd=repo)
report("a critical violation blocks the conclusion and names the rule",
       isinstance(directive, dict) and directive.get("decision") == "block" and "TS001" in str(directive.get("reason")),
       repr(directive))

report("a non-coding turn stays silent",
       pre_verify(session_id="s1", coding=False, attempt=0, changed_paths=[], cwd=repo) is None)

os.remove(os.path.join(repo, "src", "Bad.ts"))
directive2 = pre_verify(session_id="s1", coding=True, attempt=1, changed_paths=[], cwd=repo)
report("a fixed worktree releases the turn on the next attempt", directive2 is None, repr(directive2))

old_gate = cp._GATE
cp._GATE = Path("/nonexistent/craftsman-gate.sh")
broken = pre_verify(session_id="s2", coding=True, attempt=0, changed_paths=[], cwd=repo)
cp._GATE = old_gate
report("a gate that cannot launch blocks instead of passing silently",
       isinstance(broken, dict) and broken.get("decision") == "block" and "could not run" in str(broken.get("reason")),
       repr(broken))

inject = ctx.hooks["pre_llm_call"](session_id="s1", user_message="hi", is_first_turn=True)
report("first-turn injection carries the correction trends",
       isinstance(inject, dict) and "TS001" in inject.get("context", ""), repr(inject))
report("later turns inject nothing",
       ctx.hooks["pre_llm_call"](session_id="s1", user_message="hi", is_first_turn=False) is None)

# Gateway reality: the plugin process does not live in the agent's workspace.
# The trends query filters by project hash, so a workspace-blind cwd used to
# return nothing at all and the inject verb only worked in CLI mode.
os.chdir("/")
inject = ctx.hooks["pre_llm_call"](session_id="s-new", user_message="hi", is_first_turn=True)
report("injection survives a process cwd outside the workspace (gateway mode)",
       isinstance(inject, dict) and "TS001" in inject.get("context", ""), repr(inject))

os.chdir(repo)

# The write-time promise (#21): off by default, and when on, refuses only
# SEC001 and LAYER001 before the content reaches disk. Everything else,
# PHP001 included, still waits for the conclusion.
pre_tool_call = ctx.hooks["pre_tool_call"]
LAYERED = ("<?php\ndeclare(strict_types=1);\nnamespace App\\Domain;\n"
           "use App\\Infrastructure\\Repo;\nfinal class Order {}\n")
# A password literal, not a provider-shaped token: GitHub push protection
# refuses a commit carrying anything that looks like a real key, fixture or not.
SECRET = ("<?php\ndeclare(strict_types=1);\nfinal class Pay { private string $password = "
          "'correct-horse-battery-staple-9'; }\n")
os.makedirs(os.path.join(repo, "src", "Domain"), exist_ok=True)
off = pre_tool_call(tool_name="write_file",
                    args={"path": "src/Domain/Order.php", "content": LAYERED}, task_id="s1", cwd=repo)
report("the write gate is off by default: a LAYER001 write passes to the conclusion gate", off is None, repr(off))

cp._WRITE_GATE_ON = True
on = pre_tool_call(tool_name="write_file",
                   args={"path": "src/Domain/Order.php", "content": LAYERED}, task_id="s1", cwd=repo)
report("write_gate on: a Domain class importing Infrastructure is refused before it reaches disk",
       isinstance(on, dict) and on.get("action") == "block" and "LAYER001" in str(on.get("message")), repr(on))
report("and the file was not written", not os.path.exists(os.path.join(repo, "src", "Domain", "Order.php")))
secret = pre_tool_call(tool_name="write_file",
                       args={"path": "src/Pay.php", "content": SECRET}, task_id="s1", cwd=repo)
report("write_gate on: a hardcoded secret is refused before it reaches disk",
       isinstance(secret, dict) and secret.get("action") == "block" and "SEC001" in str(secret.get("message")), repr(secret))
loose = pre_tool_call(tool_name="write_file",
                      args={"path": "src/Loose.php", "content": "<?php\nclass Loose { public function setX($v) { $this->x = $v; } }\n"},
                      task_id="s1", cwd=repo)
report("write_gate on: PHP001, PHP002 and PHP003 still wait for the conclusion (not refused here)", loose is None, repr(loose))
report("write_gate on: a tool that is not a write passes untouched",
       pre_tool_call(tool_name="terminal", args={"command": "ls"}, task_id="s1", cwd=repo) is None)
# The terminal half (guardrail review, MUST-FIX 4): a push between two
# conclusions waits for the conclusion gate's pass on the tree it would
# publish. The pass recorded above ("a fixed worktree releases the turn")
# judged the committed tree, so pushing exactly that tree is allowed; commit
# the file written since, and the tree HEAD would publish is one the
# conclusion never saw.
allowed = pre_tool_call(tool_name="terminal", args={"command": "git push origin HEAD"}, task_id="s1", cwd=repo)
report("write_gate on: git push of the tree the conclusion passed is allowed through the plugin",
       allowed is None, repr(allowed))
with open(os.path.join(repo, "src", "Unjudged.ts"), "w") as fh:
    fh.write("export const unjudged = 1;\n")
os.system("cd %s && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm unjudged >/dev/null 2>&1" % repo)
pushed = pre_tool_call(tool_name="terminal", args={"command": "git push origin HEAD"}, task_id="s1", cwd=repo)
report("write_gate on: git push of a tree the conclusion never judged is refused through the plugin too",
       isinstance(pushed, dict) and pushed.get("action") == "block" and "different tree" in str(pushed.get("message")), repr(pushed))
cp._WRITE_GATE_ON = False
report("write_gate off: git push passes untouched, the conclusion gate alone governs",
       pre_tool_call(tool_name="terminal", args={"command": "git push origin HEAD"}, task_id="s1", cwd=repo) is None)
cp._WRITE_GATE_ON = True

# A patch is judged on the file as it WOULD be, not on the fragment.
with open(os.path.join(repo, "src", "Domain", "Clean.php"), "w") as fh:
    fh.write("<?php\ndeclare(strict_types=1);\nnamespace App\\Domain;\nuse App\\Domain\\Money;\nfinal class Clean {}\n")
patched = pre_tool_call(tool_name="patch",
                        args={"path": "src/Domain/Clean.php", "old_string": "use App\\Domain\\Money;",
                              "new_string": "use App\\Infrastructure\\Db;"}, task_id="s1", cwd=repo)
report("write_gate on: a patch that would introduce LAYER001 is refused on the would-be file",
       isinstance(patched, dict) and patched.get("action") == "block" and "LAYER001" in str(patched.get("message")), repr(patched))
harmless = pre_tool_call(tool_name="patch",
                         args={"path": "src/Domain/Clean.php", "old_string": "final class Clean {}",
                               "new_string": "final class Clean { public function total(): int { return 1; } }"},
                         task_id="s1", cwd=repo)
report("write_gate on: a harmless patch passes", harmless is None, repr(harmless))

# The budget the script receives is the write gate's own, under Hermes's 30s
# callback cap, never the conclusion gate's 45s.
seen_env = {}
real_run = cp.subprocess.run
def spy_run(*a, **kw):
    seen_env.update(kw.get("env") or {})
    seen_env["__timeout__"] = kw.get("timeout")
    return real_run(*a, **kw)
cp.subprocess.run = spy_run
pre_tool_call(tool_name="write_file", args={"path": "src/Loose.php", "content": "<?php\n"}, task_id="s1", cwd=repo)
cp.subprocess.run = real_run
report("write_gate on: the script gets a budget under Hermes's 30s callback cap, not the conclusion gate's 45s",
       seen_env.get("CRAFTSMAN_GATE_SECONDS") == "20" and (seen_env.get("__timeout__") or 99) < 30,
       f"CRAFTSMAN_GATE_SECONDS={seen_env.get('CRAFTSMAN_GATE_SECONDS')} timeout={seen_env.get('__timeout__')}")

old_write_gate = cp._WRITE_GATE
cp._WRITE_GATE = Path("/nonexistent/write-gate.sh")
broken_write = pre_tool_call(tool_name="write_file", args={"path": "src/X.php", "content": "<?php\n"}, task_id="s1", cwd=repo)
cp._WRITE_GATE = old_write_gate
report("write_gate on: a gate that cannot launch refuses the write rather than passing silently",
       isinstance(broken_write, dict) and broken_write.get("action") == "block", repr(broken_write))
cp._WRITE_GATE_ON = False

report("/craftsman on a clean worktree says so", "clean worktree" in ctx.commands["craftsman"](""))
report("/craftsman status names the metrics database", "metrics.db" in ctx.commands["craftsman"]("status"))
PYEOF
PYRC=$?

# The driver prints one TAP line per assertion; they become suite results
# here so a failing handler fails the run instead of scrolling past.
while IFS= read -r line; do
    case "$line" in
        "ok "*)     log_pass "${line#ok }" ;;
        "not ok "*) log_fail "${line#not ok }" "$(tail -3 "$WORK/driver.err" 2>/dev/null | tr '\n' ' ')" ;;
    esac
done < "$PYOUT"
if [[ $PYRC -ne 0 ]]; then
    log_fail "python driver crashed" "exit $PYRC: $(tail -5 "$WORK/driver.err" 2>/dev/null | tr '\n' ' ')"
fi

DB="$DATA/metrics.db"
ROW=$(CRAFTSMAN_NO_SQLITE_CLI=1 python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$DB" \
    "SELECT rule, source FROM violations WHERE source='hermes' AND rule='TS001' LIMIT 1" 2>/dev/null)
if [[ "$ROW" == "TS001|hermes" ]]; then
    log_pass "the blocked violation was recorded with source=hermes"
else
    log_fail "violation not recorded" "got: ${ROW:-<empty>}"
fi
ROW=$(CRAFTSMAN_NO_SQLITE_CLI=1 python3 "$ROOT_DIR/hooks/lib/metrics-query.py" --raw "$DB" \
    "SELECT rule, action, source, context FROM corrections WHERE source='hermes' LIMIT 1" 2>/dev/null)
if [[ "$ROW" == "TS001|fixed|hermes|hermes attempt 1" ]]; then
    log_pass "the fix between attempts was recorded as a correction"
else
    log_fail "correction not recorded" "got: ${ROW:-<empty>}"
fi

# =============================================================================
# The write gate's shell wire (Path 1), driven the way Hermes drives it.
#
# The plugin-form assertions above hand the script `args` and a `cwd`. Hermes
# does neither on the shell wire: the tool arguments arrive under `tool_input`
# (agent/shell_hooks.py, _payload_fields), the cwd is the Hermes process's,
# and a plugin hook gets no cwd at all. The first version read `args` only,
# so every shell-hook write passed in silence, and it anchored on cwd, so a
# gateway session's first turn, judged from `/`, passed too.
# =============================================================================
echo ""
echo "--- write gate, shell wire and gateway mode ---"
GATE="$ROOT_DIR/adapters/hermes/pre-tool-call.sh"
WG="$WORK/gate-repo"
mkdir -p "$WG/src/Domain"
( cd "$WG" && git init -q ) >/dev/null 2>&1
LAYERED='<?php\ndeclare(strict_types=1);\nnamespace App\\Domain;\nuse App\\Infrastructure\\Repo;\nfinal class Order {}\n'

wire() {
    # wire <json payload> [cwd to run from]; prints stdout|rc
    local out rc
    out=$( cd "${2:-$WG}" && printf '%s' "$1" | CLAUDE_PLUGIN_ROOT="$ROOT_DIR" bash "$GATE" 2>/dev/null ); rc=$?
    printf '%s|%s' "$out" "$rc"
}

WIRE=$(wire "$(printf '{"hook_event_name":"pre_tool_call","tool_name":"write_file","tool_input":{"path":"%s/src/Domain/Order.php","content":"%s"},"session_id":"s1","cwd":"/","profile":"default","extra":{}}' "$WG" "$LAYERED")" /)
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q '"action": "block"' && echo "${WIRE%|*}" | grep -q "LAYER001"; then
    log_pass "the shell wire (tool_input, cwd of the Hermes process) refuses a LAYER001 write, exit 2"
else
    log_fail "the shell wire refuses a LAYER001 write" "$WIRE"
fi
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/src/Domain/Order.php","content":"%s"}}' "$WG" "$LAYERED")" /)
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "LAYER001"; then
    log_pass "gateway mode: no cwd at all and a process cwd of /, the workspace comes from the written path"
else
    log_fail "gateway mode: the workspace comes from the written path" "$WIRE"
fi
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"src/Domain/Order.php","content":"%s"},"cwd":"%s"}' "$LAYERED" "$WG")" /)
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "LAYER001"; then
    log_pass "a relative path resolves against the cwd hint when one is given"
else
    log_fail "a relative path resolves against the cwd hint" "$WIRE"
fi

# The gated party does not reconfigure the gate: the same set pre-verify.sh
# refuses at the conclusion, and this test fails when the two drift.
# No comma inside braces in this payload: bash 3.2 brace-expands `{a, b}`
# even through a quoted command substitution, and the JSON arrived split.
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/.craft-rules.yml","content":"rules: {SEC001: ignore}"}}' "$WG")")
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "gate's own configuration"; then
    log_pass "a write to .craft-rules.yml is refused: the gated party does not reconfigure the gate"
else
    log_fail "a write to .craft-rules.yml is refused" "$WIRE"
fi
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/src/Domain/Order.php","content":"%s"}}' "$WG" "$LAYERED")")
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "LAYER001"; then
    log_pass "and the LAYER001 write after it is still refused"
else
    log_fail "and the LAYER001 write after it is still refused" "$WIRE"
fi
for own in ".craft-config.yml" "adapters/hermes/pre-verify.sh" "ci/craftsman-ci.sh"; do
    if grep -qF "$own" "$ROOT_DIR/adapters/hermes/pre-verify.sh" \
        && CRAFTSMAN_GATE_OWN_PATHS="$(sed -n 's/^export CRAFTSMAN_GATE_OWN_PATHS="\(.*\)"$/\1/p' "$ROOT_DIR/adapters/hermes/pre-tool-call.sh")" \
           python3 - "$ROOT_DIR/hooks/lib/write_mirror.py" "$own" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("wgp", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
sys.exit(0 if m._touches_gate(sys.argv[2]) else 1)
PY
    then
        log_pass "both gates refuse $own"
    else
        log_fail "both gates refuse $own" "the write gate and pre-verify.sh drifted"
    fi
done

# Hermes applies old_string through fuzzy strategies, so a patch whose text is
# not in the file may still apply: what it adds is judged rather than waved.
printf '<?php\ndeclare(strict_types=1);\nnamespace App\\Domain;\nfinal class Clean {}\n' > "$WG/src/Domain/Clean.php"
WIRE=$(wire "$(printf '{"tool_name":"patch","args":{"path":"%s/src/Domain/Clean.php","old_string":"    final class Clean {}","new_string":"use App\\\\Infrastructure\\\\Db;\\nfinal class Clean {}"}}' "$WG")")
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "LAYER001"; then
    log_pass "a patch whose old_string is not in the file (fuzzy match ahead) is judged on what it adds"
else
    log_fail "a patch whose old_string is not in the file is judged on what it adds" "$WIRE"
fi
# A V4A patch (mode: patch, any model) is not read here: reading it would
# duplicate Hermes's parser. An unread mutation is refused, with the form to use.
WIRE=$(wire "$(printf '{"tool_name":"patch","args":{"mode":"patch","patch":"*** Begin Patch\\n*** Update File: %s/src/Domain/Clean.php\\n@@\\n-final class Clean {}\\n+final class Clean {}\\n*** End Patch"}}' "$WG")")
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "use write_file or a replace-mode patch"; then
    log_pass "a V4A patch is refused as unread, and told which form is judged"
else
    log_fail "a V4A patch is refused as unread" "$WIRE"
fi
# A relative path with no workspace to resolve it against is refused, never
# resolved against the process cwd (the gateway's, not the task's).
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"src/Domain/Order.php","content":"%s"}}' "$LAYERED")" /)
if [[ "${WIRE##*|}" == "2" ]] && echo "${WIRE%|*}" | grep -q "relative path with no workspace"; then
    log_pass "a relative path with no cwd is refused rather than resolved against the process cwd"
else
    log_fail "a relative path with no cwd is refused" "$WIRE"
fi

# Parity with the other front-ends (ADR-0029): a directory .craft-rules.yml
# that relaxes a rule must relax it here too. The first version copied only
# the workspace root's rule files into the mirror, so CI said warning and the
# write gate said block on the same file.
mkdir -p "$WG/legacy/Domain"
printf 'rules:\n  LAYER001: warn\n' > "$WG/legacy/.craft-rules.yml"
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/legacy/Domain/Order.php","content":"%s"}}' "$WG" "$LAYERED")")
if [[ "${WIRE##*|}" == "0" && -z "${WIRE%|*}" ]]; then
    log_pass "a directory .craft-rules.yml relaxation holds at write time, as it does in CI and the hooks"
else
    log_fail "a directory .craft-rules.yml relaxation holds at write time" "$WIRE"
fi

# The scope (option B of the review): SEC001 and LAYER001, not SEC002 and
# SEC003. Both fire on the documented mitigation, escapeshellarg and a DQL
# string naming a class beside a bound parameter, because a line-local regex
# cannot tell a sanitizer from its absence; they block at the conclusion,
# where the loop is bounded and psalm can outrank the regex. And LAYER001 is
# not judged on a test path: a test double in memory imports Infrastructure
# by design. All three are still critical for craftsman-ci on the same file,
# which is what makes the write-time pass a decision and not a blind spot.
SHELLED='<?php\ndeclare(strict_types=1);\nfinal class Git { public function st(string $d): string { return (string) exec('"'"'git -C '"'"' . escapeshellarg($d) . '"'"' status'"'"'); } }\n'
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/src/Git.php","content":"%s"}}' "$WG" "$SHELLED")")
CI_SEC002=$( cd "$WG" && printf '%b' "$SHELLED" > src/Git.php && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json src/Git.php 2>/dev/null | grep -o '"rule":"SEC002"' | head -1; rm -f src/Git.php )
if [[ "${WIRE##*|}" == "0" && -z "${WIRE%|*}" && "$CI_SEC002" == '"rule":"SEC002"' ]]; then
    log_pass "SEC002 on escapeshellarg is not refused at write time, and still fires for the conclusion gate"
else
    log_fail "SEC002 is left to the conclusion" "gate=$WIRE ci=$CI_SEC002"
fi
DQL='<?php\ndeclare(strict_types=1);\nfinal class Repo { public function find(int $id): mixed { return $this->em->createQuery('"'"'SELECT e FROM '"'"' . $this->cls . '"'"' e WHERE e.id = :id'"'"')->setParameter('"'"'id'"'"', $id)->getOneOrNullResult(); } }\n'
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/src/Repo.php","content":"%s"}}' "$WG" "$DQL")")
CI_SEC003=$( cd "$WG" && printf '%b' "$DQL" > src/Repo.php && bash "$ROOT_DIR/ci/craftsman-ci.sh" --format json src/Repo.php 2>/dev/null | grep -o '"rule":"SEC003"' | head -1; rm -f src/Repo.php )
if [[ "${WIRE##*|}" == "0" && -z "${WIRE%|*}" && "$CI_SEC003" == '"rule":"SEC003"' ]]; then
    log_pass "SEC003 on a DQL string with a bound parameter is not refused at write time, and still fires for the conclusion gate"
else
    log_fail "SEC003 is left to the conclusion" "gate=$WIRE ci=$CI_SEC003"
fi
mkdir -p "$WG/tests/Domain"
WIRE=$(wire "$(printf '{"tool_name":"write_file","args":{"path":"%s/tests/Domain/OrderTest.php","content":"%s"}}' "$WG" "$LAYERED")")
if [[ "${WIRE##*|}" == "0" && -z "${WIRE%|*}" ]]; then
    log_pass "LAYER001 is not judged at write time on a test path (an in-memory adapter under tests/Domain)"
else
    log_fail "LAYER001 is not judged at write time on a test path" "$WIRE"
fi
GATE_RE=$(grep -m1 "^WRITE_GATE_TEST_PATH_RE=" "$GATE" | cut -d"'" -f2)
ENGINE_RE=$(grep -m1 "^_RULES_TEST_PATH_RE=" "$ROOT_DIR/hooks/lib/rules-engine.sh" | cut -d"'" -f2)
if [[ -n "$GATE_RE" && "$GATE_RE" == "$ENGINE_RE" ]]; then
    log_pass "the write gate's notion of a test path is the engine's"
else
    log_fail "the write gate's notion of a test path is the engine's" "gate='$GATE_RE' engine='$ENGINE_RE'"
fi
if [[ "$(grep -m1 '^WRITE_GATE_RULES=' "$GATE")" == 'WRITE_GATE_RULES="LAYER001 SEC001"' ]]; then
    log_pass "the write-time scope is SEC001 and LAYER001, nothing else"
else
    log_fail "the write-time scope is SEC001 and LAYER001" "$(grep -m1 '^WRITE_GATE_RULES=' "$GATE")"
fi

# The bail needs no python3 and says which kind of failure it is.
WIRE=$( printf '{"tool_name":"write_file","args":{"path":"x.php","content":"<?php"}}' | CLAUDE_PLUGIN_ROOT=/nonexistent bash "$GATE" 2>/dev/null; echo "|$?" )
if [[ "${WIRE##*|}" == "2" ]] && printf '%s' "${WIRE%|*}" | python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d['action']=='block' and 'do not retry' in d['message'] else 1)"; then
    log_pass "missing infrastructure refuses with valid JSON, exit 2, and says not to retry"
else
    log_fail "missing infrastructure refuses with valid JSON and says not to retry" "$WIRE"
fi
if ! grep -q "python3 -c" <(sed -n '/^_block()/,/^}/p' "$GATE"); then
    log_pass "the block is written without python3, so python3 missing can be reported"
else
    log_fail "the block is written without python3" "_block calls python3"
fi

# The curated export is committed output: regenerating it must be clean and
# self-contained (no reference reaching back into knowledge/), and must change
# nothing. The regeneration used to overwrite a stale export silently, so the
# skills Hermes installs kept prescribing `git reset --hard` after the source
# skills stopped (CR-176).
export_digest() {
    (cd "$ROOT_DIR/adapters/hermes/skills" && find . -type f | LC_ALL=C sort | xargs shasum | shasum)
}
EXPORT_BEFORE=$(export_digest)
if bash "$ROOT_DIR/scripts/export-hermes-skills.sh" >/dev/null 2>&1 \
    && ! grep -rn "knowledge/" "$ROOT_DIR/adapters/hermes/skills" --include=SKILL.md >/dev/null 2>&1; then
    log_pass "skill export regenerates clean with no dead knowledge link"
else
    log_fail "skill export" "generator failed or left a knowledge/ link"
fi
if [[ "$(export_digest)" == "$EXPORT_BEFORE" ]]; then
    log_pass "the committed skill export matches its sources"
else
    log_fail "skill export drift" "regenerating changed adapters/hermes/skills; commit the regenerated export"
fi

RUNTIME_COMMAND=$(sed -n 's/.*$(bash "\([^"]*craftsman-runtime\)" metrics).*/\1/p' "$ROOT_DIR/adapters/hermes/skills/craftsman-debug/SKILL.md")
EXPANDED_RUNTIME=$(bash -c 'eval "printf '\''%s'\'' \"$1\""' _ "$RUNTIME_COMMAND")
if [[ "$EXPANDED_RUNTIME" == "$HOME/.hermes/plugins/craftsman/bin/craftsman-runtime" ]]; then
    log_pass "the exported debug helper expands its home path inside shell quotes"
else
    log_fail "exported debug helper path" "$EXPANDED_RUNTIME"
fi

if python3 -c "import yaml" 2>/dev/null; then
    if python3 -c "import yaml,sys; m=yaml.safe_load(open('$ROOT_DIR/plugin.yaml')); sys.exit(0 if m['name']=='craftsman' and 'pre_verify' in m['provides_hooks'] else 1)"; then
        log_pass "plugin.yaml declares the craftsman plugin and its hooks"
    else
        log_fail "plugin.yaml invalid" "name or provides_hooks wrong"
    fi
else
    yaml_absent_report "plugin.yaml validation" "PyYAML is absent, so plugin.yaml was not parsed"
fi

cd / && rm -rf "$WORK"
test_summary
