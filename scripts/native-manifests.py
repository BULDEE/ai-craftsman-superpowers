#!/usr/bin/env python3
"""Build native host entry points from the shared publisher metadata."""
import argparse
import json
from pathlib import Path

# Claude Code only: plugin options, and the cockpit module's state types
# (ADR-0031). No other host loads a hooks module.
CLAUDE_ONLY = ('userConfig', 'types')

# Kimi manifest.ts (HookDefSchema enum, daimon-bundle 1.0.15, kernel
# 058e4dc16): the events a kimi.plugin.json hooks entry may declare.
# TaskCompleted and UserPromptExpansion have no Kimi counterpart and are
# dropped here; Kimi's PostToolUse is fire-and-forget, so the hooks stay
# declared (metrics, ratchet) but their block verdicts are ignored there —
# the enforcing verdict on Kimi is PreToolUse's.
KIMI_HOOK_EVENTS = ('PreToolUse', 'PostToolUse', 'PostToolUseFailure', 'PermissionRequest',
                    'PermissionResult', 'UserPromptSubmit', 'Stop', 'StopFailure', 'Interrupt',
                    'SessionStart', 'SessionEnd', 'SubagentStart', 'SubagentStop',
                    'PreCompact', 'PostCompact', 'Notification')

# Kimi's default hook timeout is 30 s (DEFAULT_HOOK_TIMEOUT_SECONDS in the
# kernel). The headless reviewers and the static-analysis gate have their own
# budgets above that; HookDefSchema caps timeout at 600.
KIMI_HOOK_TIMEOUTS = {
    'agent-ddd-verifier.sh': 300,
    'agent-final-review.sh': 300,
    'agent-sentry-context.sh': 120,
    'post-write-check.sh': 60,
    'session-start.sh': 60,
}


# Prompts and one-line pitch shown on Kimi's plugin card.
KIMI_TRY_PROMPTS = ('Review the architecture of this repository',
                    'Refactor this class without changing its behaviour',
                    'Why was my last write refused?')
KIMI_SHORT_DESCRIPTION = ('Refuses any edit that breaks your architecture '
                          'rules, before it reaches disk.')


def _hook_entry(event: str, command: str, group: dict) -> dict:
    """One Kimi HookDef row from a Claude hook, its event and matcher group."""
    entry = {'event': event,
             'command': command.replace('${CLAUDE_PLUGIN_ROOT}', '${KIMI_PLUGIN_ROOT}')}
    if group.get('matcher'):
        entry['matcher'] = group['matcher']
    script = entry['command'].rsplit('/', 1)[-1].rstrip('"')
    if script in KIMI_HOOK_TIMEOUTS:
        entry['timeout'] = KIMI_HOOK_TIMEOUTS[script]
    return entry


def kimi_hooks(root: Path) -> list:
    """Flatten hooks/hooks.json (Claude-shaped) into Kimi's [{event, command, matcher?, timeout?}].

    Kimi spawns plugin hooks with cwd = plugin root and KIMI_PLUGIN_ROOT in
    the environment (kernel externalHooksRunnerService), so the commands keep
    their shape and only the root variable changes. The `if:` command-content
    filters have no manifest counterpart: the scripts self-filter on
    tool_input.command already (git-bypass-guard exits 0 on a non-git call).
    """
    path = root / 'hooks' / 'hooks.json'
    if not path.is_file():
        return []
    source = json.loads(path.read_text())['hooks']
    return [_hook_entry(event, hook['command'], group)
            for event, groups in source.items() if event in KIMI_HOOK_EVENTS
            for group in groups
            for hook in group.get('hooks', [])
            if hook.get('type', 'command') == 'command']


def kimi_manifest(source: dict, root: Path) -> dict:
    """Root-level kimi.plugin.json: Kimi installs and registers from it (the
    CLI requires it at the source root), where the other hosts read a hidden
    manifest directory."""
    author = source.get('author') or {}
    developer = author.get('name', '') if isinstance(author, dict) else str(author)
    description = source.get('description', '')
    interface = {'displayName': 'AI Craftsman Superpowers',
                 'shortDescription': KIMI_SHORT_DESCRIPTION,
                 'longDescription': description,
                 'developerName': developer,
                 'category': 'DEVELOPER',
                 'websiteURL': source.get('homepage', ''),
                 'defaultLocale': 'en-US',
                 'tryPrompts': list(KIMI_TRY_PROMPTS)}
    return {'$schema': 'https://catalog.msh.team/misc/kimi.plugin.schema.json',
            'name': source['name'], 'version': source['version'],
            'description': description, 'keywords': source.get('keywords', []),
            'author': developer, 'license': source.get('license', 'UNKNOWN'),
            'homepage': source.get('homepage', ''), 'interface': interface,
            'skills': './skills/', 'agents': ['./agents/'],
            'hooks': kimi_hooks(root)}


def manifests(root: Path) -> dict:
    source = json.loads((root / '.claude-plugin/plugin.json').read_text())
    codex = {key: value for key, value in source.items() if key not in CLAUDE_ONLY}
    codex.update(skills='./skills', hooks='./hooks/hooks.json')
    grok = {key: value for key, value in source.items() if key not in CLAUDE_ONLY}
    grok['hooks'] = './hooks/hooks.json'
    marketplace = json.loads((root / '.claude-plugin/marketplace.json').read_text())
    marketplace['plugins'] = [dict(entry, source={'type': 'local', 'path': './'}) for entry in marketplace['plugins']
                              if not str(entry.get('source', '')).startswith('./mods/')]  # ADR-0031: no other host loads a mod
    codex_catalog = {
        'name': marketplace['name'],
        'interface': {'displayName': 'AI Craftsman Superpowers'},
        'plugins': [{
            'name': source['name'],
            'source': {'source': 'local', 'path': './'},
            'policy': {'installation': 'AVAILABLE', 'authentication': 'ON_INSTALL'},
            'category': 'Developer tools',
        }],
    }
    return {'.codex-plugin/plugin.json': codex, '.grok-plugin/plugin.json': grok,
            '.grok-plugin/marketplace.json': marketplace,
            '.agents/plugins/marketplace.json': codex_catalog,
            'kimi.plugin.json': kimi_manifest(source, root)}


def artifacts(root: Path) -> dict[Path, bytes]:
    result = {root / name: (json.dumps(value, indent=2, ensure_ascii=False) + '\n').encode()
              for name, value in manifests(root).items()}
    result.update({root / 'agents' / source.name: source.read_bytes()
                   for source in sorted(root.glob('packs/*/agents/*.md'))})
    return result


def matches(target: Path, content: bytes) -> bool:
    return not target.is_symlink() and target.is_file() and target.read_bytes() == content


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    if (args.root / 'plugin.json').exists():
        print('Root plugin.json masks native Codex hooks on 0.155.1; remove this portable entry point explicitly')
        return 1
    drift = []
    for target, content in artifacts(args.root).items():
        if args.check and not matches(target, content):
            drift.append(str(target.relative_to(args.root)))
        if args.check:
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_symlink():
            target.unlink()
        target.write_bytes(content)
    if drift:
        print('Native manifest drift: ' + ', '.join(drift))
        return 1
    print('Native manifests match' if args.check else 'Native manifests written')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
