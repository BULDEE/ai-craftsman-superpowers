# Kimi Quickstart

Craftsman for [Kimi](https://www.kimi.com) (Kimi Work / Kimi Code) in five
minutes. For the other hosts, see the [main README](../../README.md#install).
What Kimi loads and observes is recorded in
[`hooks/host-capabilities.json`](../../hooks/host-capabilities.json), row
`kimi`, with its provenance in
[`tests/fixtures/hosts/PROVENANCE.md`](../../tests/fixtures/hosts/PROVENANCE.md).

## What you get

| Capability | On Kimi |
|------------|---------|
| Write gate before disk | yes, on `Write` and `Edit` (`PreToolUse` blocks: exit 2, or `hookSpecificOutput.permissionDecision: deny`) |
| `ask` decision | not offered by the host: the gate denies instead |
| Test evidence (grant and revoke) | yes: `PostToolUse` is fire-and-forget but its side effects run, and the verdict surfaces at the next blocking gate (`Stop`) |
| Skills | 22, loaded from the native manifest's `skills` field |
| Agents | the 12 missions load from the manifest's `agents` field |
| Config protection | a change that relaxes the gate is refused before disk |
| Evidence gate before a task completes | no: Kimi has no `TaskCompleted` event |
| Session-start doctrine injection | no: the kernel does not read `additionalContext`; the doctrine reaches the model through the skills, and enforcement does not depend on it |

## Install

Prerequisites: Kimi desktop with the daimon bundle the capability matrix
records (1.0.15), plus `python3` 3.9+, `bash`, `jq`, `sqlite3` and `git`.

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers ~/src/ai-craftsman-superpowers
kimi-daimon kimi-plugin register-personal ~/src/ai-craftsman-superpowers \
  --share-dir "$HOME/Library/Application Support/kimi-desktop/daimon-share"
```

Then open the Plugins page, **Personal** tab, and click ＋ to install. The
daemon hot-reloads the active sessions: no restart.

The native entry point is the root-level `kimi.plugin.json`, generated from
the shared publisher metadata by `scripts/native-manifests.py` (the drift
guard `tests/meta/test-native-manifests.sh` fails when they disagree). Its
`hooks` array is the flattened form of `hooks/hooks.json`: Kimi spawns each
handler with the plugin root as working directory and `KIMI_PLUGIN_ROOT` in
its environment.

## Verify it works

Ask Kimi to run the craftsman `healthcheck` skill. Its host row reads the
`kimi` entry of the capability matrix and says which step is still missing.

Then provoke a refusal on purpose: ask Kimi to create
`src/Domain/Order.ts` containing `export const load = (x: any) => x;`. The
write must be refused (TS001) and the file must not appear on disk.

## Limits of the host

- **`PostToolUse` never blocks.** Kimi runs it fire-and-forget and discards
  the verdict. The enforcing gate on this host is `PreToolUse`
  (`pre-write-check.sh`, `config-protection.sh`); the post-write handlers keep
  their side effects (metrics, ratchet, test-run reading) and their findings
  surface at the blocking gates (`Stop`).
- **No `TaskCompleted`, no `UserPromptExpansion`.** The evidence gate before
  a task completes and the typed-skill counter do not run.
- **No `additionalContext`.** `session-start.sh`'s stdout does not reach the
  model; its side effects (session files, metrics init, pack loading) run
  unchanged.
- **Hook timeout** defaults to 30 s (manifest cap 600). The generated
  manifest sets 60–300 on the static-analysis gate and the headless
  reviewers.
- **Semantic review backend.** The headless reviewers
  (`agent-ddd-verifier.sh`, `agent-final-review.sh`) call `claude -p`,
  `codex` or `grok`: whichever CLI the machine has (`review: backend:` in
  the global `~/.claude/.craft-config.yml` overrides, a project file never
  does). With none installed, they step aside and
  the deterministic gate is unaffected.
