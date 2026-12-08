# ADR-0018: Native Prompt and Agent Hooks (Supersedes ADR-0009)

## Status

Accepted - Supersedes [ADR-0009](0009-command-hooks-over-agent-hooks.md) (amended 2026-12-08: the auto-fix bullet, see Amendment)

## Date

2026-07-26

## Context

ADR-0009 (2026-03) replaced `"type": "agent"` hooks with bash command wrappers because `hooks.json` had no conditional execution: agent hooks launched before any gate could run, and users with `agent_hooks: false` saw hook errors on every Write/Edit.

The wrapper approach fixed the errors but carried documented negatives: verification runs in the main conversation (context and token cost on the main model), checks are sequential, and model tiering is lost.

Claude Code has since removed the original blocker and added the missing pieces:

- The `if` field provides conditional execution directly in `hooks.json`.
- `prompt` hooks send the payload to a pinned model (e.g. Haiku) for a yes/no decision, with a 30s default timeout.
- `agent` hooks spawn a subagent with Read/Grep/Glob to verify conditions outside the main context.
- `async` and `asyncRewake` allow non-blocking verification that can still wake the main thread on failure (exit code 2).
- Hook failures no longer surface as raw "hook error" noise when gated correctly.

## Decision

Move semantic verification out of the main conversation in v4.0.0. Implementation note (2026-07-26): the native `"type": "agent"` / `"type": "prompt"` hook types have no per-plugin-option gating mechanism, so using them directly would reintroduce the exact regression ADR-0009 fixed (users with `agent_hooks: false` unable to turn verification off). The agent-hook concept is therefore implemented as thin, gated command wrappers that spawn **headless Haiku subprocesses** (`claude -p --model claude-haiku-4-5 --allowedTools Read,Grep,Glob`, see `hooks/lib/haiku-verify.sh`):

- **DDD semantic verification** moves from Stop (where `tool_input` is empty and the v3 hook was effectively dead) to PostToolUse on Write|Edit, `async` + `asyncRewake`: the subprocess reads the file itself and the main conversation is woken (exit 2) only on a real violation.
- **Final architecture review** (Stop, strict mode): same headless mechanism over the session's changed files, with a rewake budget of 2 per session to prevent review/fix/review loops.
- **Recursion guard**: the subprocess loads plugins too; `CRAFTSMAN_HEADLESS_VERIFY=1` short-circuits every verification wrapper inside it.
- **Auto-fix** (amended, see below): a Write missing only `strict_types` is corrected via PreToolUse `updatedInput` (`permissionDecision: allow`) instead of blocking, with the violation surfaced as context so correction learning keeps its signal.
- `post-write-check.sh` (regex Level 1) and the rules engine remain plain `command` hooks: deterministic checks stay deterministic (no model in the loop for what a regex can decide).

This restores the model tiering of ADR-0010: Haiku for verification, the main model for construction. If Claude Code later adds option-gating for native `agent`/`prompt` hooks, `haiku-verify.sh` is the single seam to swap.

## Consequences

### Positive

- Verification leaves the main context entirely; token cost moves to Haiku-priced subagent calls.
- Checks run in parallel subagents instead of sequentially in the main thread.
- The `agent_hooks` cost disclaimer in `plugin.json` becomes accurate and small.
- Roughly four bash wrapper scripts and their gating logic are deleted.

### Negative

- `agent` hooks are marked experimental; behavior may shift between Claude Code releases. Mitigation: the deterministic `command` hooks remain the enforcement backbone; agent hooks are advisory semantics on top.
- Requires the Haiku model to be available on the user's plan for `prompt` hooks; degrade by skipping, never by erroring.

### Neutral

- ADR-0009's analysis was correct for its time; this reversal is driven by platform capability, not by a flaw in that decision.

## Alternatives Considered

### Alternative 1: Keep bash wrappers, add native hooks only for new checks

Rejected: perpetuates the main-context token cost that ADR-0009 itself listed as a negative, and splits verification across two mechanisms.

### Alternative 2: Move all validation, including regex, to agent hooks

Rejected: model-based checks are non-deterministic and cost tokens; a regex that decides `strict_types` presence must stay a regex. Determinism first, semantics on top.

## Amendment (2026-12-08): a fixer offers the fix, the hook never applies it (CR-419)

The auto-fix approved the write (`permissionDecision: allow`) and replaced its content (`updatedInput`). Both are what the Claude plugin directory refuses in a hook (finding HOOK_GRANTS_PERMISSION: a hook may deny a call or leave the decision to Claude Code's normal permission flow), and the `allow` also skipped the user's own permission prompt for that write. The correction learning never saw the finding either, since the branch exited before the refusal was recorded (CR-304).

Now a write whose one blocking finding has a pack's fixer (CR-114) is refused like any other and recorded like one. The fixer still runs and its content is still judged as the would-be file: when that judgement is clean, the refusal carries the fixer's sentence, and the model writes the fix itself. No hook under `hooks/` emits an `allow` decision or an `updatedInput`, and `tests/core/test-write-fixers.sh` fails when one does. The Copilot adapter, which translated `updatedInput` into `modifiedArgs`, lost that path with it.

## References

- ADR-0009 (superseded), ADR-0010 (model tiering), ADR-0016 (clean break)
- Hooks documentation (types, `if`, async): https://code.claude.com/docs/en/hooks
