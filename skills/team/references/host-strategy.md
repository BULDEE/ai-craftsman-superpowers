## Strategy Is Chosen by the Tools the Host Exposes

The flag named in SKILL.md (the IMPORTANT note near the top) is Claude Code's. On another host it means nothing, and a
strategy chosen on it would announce a degradation that is not one. Choose
from what the session actually offers, in this order:

1. `TaskCreate`, `SendMessage` and named teammates are available: Claude Code
   native teams (SKILL.md, Step 4: Spawn the Team).
2. `SendMessage` and named teammates, without the Task tools: Claude Code
   offers TaskCreate/TaskUpdate/TaskList only on older models (Opus 4.8,
   Sonnet 5, Fable 5 and newer need `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`). The
   team is still native; agents without the Task tools coordinate through
   messages instead of the shared task list. Put each member's scope in the
   spawn prompt, ask for a `DONE: <scope>` message with its evidence, and keep
   the ledger yourself in your progress updates. Say so in the first line.
3. `spawn_agent` is available (Codex): the same composition, one
   `spawn_agent` per member with the matching `craftsman-<name>` role
   (`craftsman-ci export --target codex-agents --into "$HOME/.codex/agents"`
   writes the roles from the shared `agents/*.md`; on codex-cli 0.154.0 only
   `~/.codex/agents/` was offered to `spawn_agent`, a project's
   `.codex/agents/` was not), each task the member's focus, then `wait_agent` and
   consolidate. If the role is not offered, spawn the default role with the
   agent's mission pasted as the task; say which you did.
4. Only an `Agent` (or equivalent single-dispatch) tool: parallel dispatch, one
   per member, as described below.
5. None of the above: run the members sequentially yourself, in the order the
   composition lists, and say so in the first line.

Model names, effort levels and tool lists are never carried across hosts:
each host's role or agent definition names its own.

## Degraded Mode on Claude Code (flag not set)

Degrade **only** when `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is unset or empty.
A missing `TeamCreate` tool is not a degradation trigger. Do NOT abort and do
not ask the user to reconfigure mid-task. Announce once:

```
Native teams unavailable (CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS not set).
Degrading to parallel subagent dispatch - same specialists, no shared task list.
```

Then run the same composition through parallel `Agent` dispatches: one dispatch
per team member with its focus as the prompt, all in a single message when the
tasks touch disjoint files, and consolidate the reports yourself as the lead
would. The user can enable native teams later and re-run; mention
`/craftsman:healthcheck` shows whether the environment is ready.
