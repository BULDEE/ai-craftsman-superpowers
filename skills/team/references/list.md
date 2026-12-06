## /craftsman:team list {#team-list}

### Step 1: List Built-in Templates

The templates ship with the plugin: run `craftsman-path teams/templates` with the **Bash** tool, then use the **Glob** tool on `<that directory>/*.yml`. Extract template names from the file paths. If no files found, say "No templates directory found."

For each template found, read and display:
- Name and description
- Agent count and roles
- Workflow type
- Trigger guidance

### Step 2: List Custom Teams

Use the **Glob** tool: `Glob("teams/*.yml")`. Exclude files under `teams/templates/`. Extract team names from the file paths. If no files found, say "No custom teams configured yet."

For each custom team found, display:
- Name and purpose
- Agent count
- Creation date (from file mtime if available)

### Step 3: List Active Teams

Run this with the **Bash** tool:

```bash
ls ~/.claude/teams/*.json 2>/dev/null | xargs -I{} basename {} .json | grep . || echo "No active teams running."
```

For each active team:
- Read the config to show member count and status
- Show task completion progress via `TaskList`, or, without the Task tools,
  from the `DONE: <scope>` messages its members sent

### Step 4: Display Summary

```
Available Teams
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

BUILT-IN TEMPLATES
  code-review    (3 agents) - PR reviews, quality audits
  feature        (3 agents) - Full-stack feature implementation
  security-audit (3 agents) - Pre-release security checks

CUSTOM TEAMS
  <name>         (<n> agents) - <purpose>
  (none yet)

ACTIVE TEAMS
  <name>         (<n> members) - <status>
  (none running)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Run /craftsman:team create to build a new team.
Run /craftsman:team context to get a recommendation.
```
