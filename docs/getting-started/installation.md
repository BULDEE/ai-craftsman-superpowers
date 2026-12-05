# Installation

## Prerequisites

- [Claude Code CLI](https://claude.ai/code) v2.1.218 or later. v4 is a clean
  break ([ADR-0016](../adr/0016-v4-clean-break-native-first.md)) and does not
  run on older releases; install the frozen 3.9.x line for those.
- Run `claude --version` to verify
- `python3` 3.9 or later. That is the floor because it is what `/usr/bin/python3` is on a Mac without homebrew; CI imports every hook library under 3.9 so the floor cannot silently rise.
- `bash`, `grep`, `jq`, `sqlite3`. GNU coreutils is not required: the plugin runs on a stock macOS.

### Install from a local clone (Claude Code)

```bash
git clone https://github.com/BULDEE/ai-craftsman-superpowers.git /path/to/ai-craftsman-superpowers
/plugin marketplace add /path/to/ai-craftsman-superpowers
/plugin install craftsman@ai-craftsman-superpowers
```

`/plugin` then shows craftsman in the "Installed" tab; the "Errors" tab says
why a skill does not appear.

## Quick Install (Recommended)

```bash
# 1. Add the marketplace
/plugin marketplace add BULDEE/ai-craftsman-superpowers

# 2. Install the plugin
/plugin install craftsman@ai-craftsman-superpowers

# 3. Restart Claude Code
exit
claude
```

## Verify Installation

```bash
# Open plugin manager
/plugin

# Go to "Installed" tab to see craftsman plugin
# You should see:
#   craftsman Plugin · ai-craftsman-superpowers · ✔ enabled
```

## Try Your First Skill

```bash
# Start designing with DDD methodology
/craftsman:design
I need to create a User entity for authentication

# Or debug an issue systematically
/craftsman:debug
My API returns 500 on login
```

## Troubleshooting

### Skills not loading

```bash
# Clear plugin cache and reinstall
rm -rf ~/.claude/plugins/cache/ai-craftsman-superpowers

# Restart Claude Code
exit
claude

# Reinstall
/plugin uninstall craftsman@ai-craftsman-superpowers
/plugin install craftsman@ai-craftsman-superpowers
```

## Next Steps

- [First Steps](./first-steps.md) - Your first skill usage
- [Core Concepts](./concepts.md) - Understanding the architecture
