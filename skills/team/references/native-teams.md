## What Changed in Claude Code v2.1.178

The `TeamCreate` and `TeamDelete` tools **no longer exist**. Do not look for
them, do not call them, and never treat their absence as a broken environment:
Claude Code lists them among the tools whose absence is expected.

With the flag set, the team is created **automatically at session start**. The
session is its own team, named `session-` plus the first eight characters of
the session ID. Its config lives at `~/.claude/teams/<team-name>/config.json`
and its shared task list at `~/.claude/tasks/<team-name>/`. The main session is
already registered there as the lead. The `team_name` input on the `Agent` tool
is still accepted but ignored: a session has exactly one implicit team.

To confirm the team is live before announcing anything, read the config:

```bash
cat ~/.claude/teams/session-*/config.json
```

A `members` array containing a `team-lead` entry means native teams are working.
