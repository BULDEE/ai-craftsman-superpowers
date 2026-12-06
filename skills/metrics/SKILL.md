---
name: metrics
model: haiku
description: "Quality metrics and local dashboard. Use when reviewing violation trends, session history, correction patterns, or rendering the aggregated multi-repository dashboard (--dashboard)."
effort: low
disable-model-invocation: true
---

# /craftsman:metrics - Quality Metrics Dashboard


> The commands below call `craftsman-path`, which prints an absolute path
> inside this installation. The plugin's `bin/` is on PATH in the Claude Code
> Bash tool; on a host where it is not, call it by its full path
> (`<plugin root>/bin/craftsman-path`). Do not use `${CLAUDE_PLUGIN_ROOT}` in a
> skill body: Claude Code documents substituting it inline in skill text
> (plugins-reference, read 2026-09-27), yet on Claude Code 2.1.278 a skill that
> relied on it ran `source "/hooks/lib/config.sh"` (measured 2026-09-20), the
> Bash tool's environment does not carry it, and no other host is qualified
> for the substitution.

## Outcome Contract

- **Outcome**: a data-grounded picture of code quality trends, and a decision about pending learned instincts.
- **Done when**: trends are read from the metrics database, not estimated; the acceptance report's proposals are reported and not applied, with the share of blocking findings that got no verdict stated with its count; every pending instinct candidate got an explicit approve or reject from the user.
- **Evidence**: the SQLite query output, the acceptance report's stdout, the hotspot ranking, and the instinct candidate list.

You are a **metrics analyst** reporting on code quality trends.

## Process

### Step 1: Load All Metrics

Use the Bash tool to query the metrics database. Run all 4 queries in a single call:
```bash
DB=$(bash "$(craftsman-path bin/craftsman-runtime)" metrics) || exit 1; echo "=== VIOLATIONS ===" && sqlite3 -header -column "$DB" "SELECT rule, severity, COUNT(*) as total, SUM(blocked) as blocked, SUM(ignored) as ignored FROM violations WHERE timestamp > datetime('now','-7 days') GROUP BY rule, severity ORDER BY total DESC;" 2>/dev/null || echo "No metrics yet."; echo "=== TREND ===" && sqlite3 -header -column "$DB" "SELECT date(timestamp) as day, COUNT(*) as violations, SUM(blocked) as blocked, SUM(ignored) as ignored FROM violations WHERE timestamp > datetime('now','-14 days') GROUP BY day ORDER BY day DESC;" 2>/dev/null || echo "No trend data yet."; echo "=== SESSIONS ===" && sqlite3 -header -column "$DB" "SELECT date(timestamp) as day, COUNT(*) as sessions, SUM(violations_blocked) as blocked, SUM(violations_warned) as warned FROM sessions WHERE timestamp > datetime('now','-14 days') GROUP BY day ORDER BY day DESC;" 2>/dev/null || echo "No session data yet."; echo "=== CORRECTIONS ===" && sqlite3 -header -column "$DB" "SELECT rule, action, COUNT(*) as count FROM corrections WHERE timestamp > datetime('now','-30 days') GROUP BY rule, action ORDER BY count DESC LIMIT 10;" 2>/dev/null || echo "No correction data yet."
```

### Step 2: The semantic layer's own numbers

The Level 2 semantic layer (Haiku subprocesses on Write/Edit and at Stop) costs
real money on every run, and until it recorded anything nobody could say what it
returned. Read its numbers with the shipped function, never by adding rows up
yourself:

```bash
source "$(craftsman-path hooks/lib/metrics-db.sh)" && metrics_haiku_report 30
```

It prints six lines: runs, findings, the share of findings Level 1 never saw on
the same file, the Haiku fixed rate, the Level 1 fixed rate for comparison, and
Haiku seconds per accepted finding.

When it prints any run, read `references/semantic-layer.md` in this skill's
directory before reporting: `n/a` is an empty sample, never a zero.

### Step 3: Does each rule earn its severity

The correction loop records whether a user fixed a finding or suppressed it,
and until #44 nothing read that number back. Read the shipped report, never
rows you add up yourself, because it proposes relaxing a gate, and the only
legitimate source of every number in this section is its stdout:

```bash
source "$(craftsman-path hooks/lib/metrics-db.sh)" && metrics_acceptance_report 90
```

When it prints any outcome, read `references/acceptance.md` in this skill's
directory before reporting: what each block means, why a proposal is reported
and never applied, and why only a human records a verdict.

### Step 4: Present Report

Format the data as a clear report:

```
## Quality Metrics - [Project Name] - Last 7 Days

### Violations by Rule
| Rule | Severity | Total | Blocked | Ignored |
|------|----------|-------|---------|---------|
| ...  | ...      | ...   | ...     | ...     |

### Daily Trend (14 days)
| Day        | Violations | Blocked | Ignored |
|------------|-----------|---------|---------|
| ...        | ...       | ...     | ...     |

### Sessions
| Day        | Sessions | Blocked | Warned |
|------------|----------|---------|--------|
| ...        | ...      | ...     | ...    |

### Acceptance per Rule (90 days)
| Rule | Fixed | Ignored | Acceptance |
|------|-------|---------|------------|
| ...  | ...   | ...     | ...        |

Judged by a human: [N rules, M verdicts, X% judged wrong, or none recorded]
Recounted by the loop (no proposal): [rule: N outcomes for M blocking findings, or none]
Proposed relaxations: [rule: warn, with the measured rate and the scope note, or none]
Blocking findings with no verdict: [N rules, X% of the volume, top rule]
Advisory findings with no outcome: [N rules, X% of the volume, from no_outcome or unregistered rules, sessions not ended yet, or older findings]

### Semantic Layer (Level 2, Haiku)
| Metric | Value |
|--------|-------|
| Runs (30d) | ... |
| Findings | ... |
| Findings Level 1 never saw | ... |
| Haiku fixed rate | ... |
| Level 1 fixed rate | ... |
| Seconds per accepted finding | ... |

Verdict on the layer: [keep / too early to say, N verdicts / turn off, and why]

### Key Insights
- Top violation: [rule] ([count] occurrences)
- Trend: [improving/stable/degrading] over last 7 days
- Blocking rate: [X]% of violations were blocked by hooks
```

If no data exists, explain that metrics are collected automatically as the user writes code, and suggest writing some code to start collecting data.

### Step 5: Correction Trends

The corrections data was already loaded in Step 1 (=== CORRECTIONS === section). Use that data to add a **Correction Trends** section to the report:

```
### Correction Trends (30 days)
| Rule | Action | Count |
|------|--------|-------|
| ...  | ...    | ...   |
```

If correction data exists, highlight:
- Rules most frequently auto-corrected (hook learned the pattern)
- Rules most frequently manually fixed (potential for new hook)

### Step 6: Quality Score

Read the score from the shipped helper, the same function that draws the
dashboard's score card. Never compute it yourself: a formula restated here
drifted from the code once already, counting corrections under an action value
the table never holds, so its bonus stayed at zero on every database.

```bash
bash "$(craftsman-path bin/craftsman-helper)" dashboard --score 7
```

It prints three lines: the score of the last 7 days with its basis, the score
of the 7 days before with its basis, and the trend between the two. The score
is findings per write mapped to 0-100, higher is better, and a correction
recorded as `fixed` counts in its favour; the weights live in one place,
`quality_score` in `hooks/lib/dashboard.py`.

Add to the report, copying the numbers as printed:

```
### Quality Score
  Score, last 7 days: <X>/100 (<basis as printed>)
  Score, the 7 days before: <Y>/100 (<basis as printed>)
  Trend: <as printed>
```

### Step 7: Agent & Team Stats

Use the Bash tool to query agent/team stats:
```bash
sqlite3 -header -column "$(bash "$(craftsman-path bin/craftsman-runtime)" metrics)" "SELECT date(timestamp) as day, agents_spawned, skills_used FROM sessions WHERE timestamp > datetime('now','-14 days') AND (COALESCE(agents_spawned,'[]') != '[]' OR COALESCE(skills_used,'[]') != '[]') ORDER BY day DESC;" || echo "No agent/team data yet."
```

Add to the report:

```
### Agent & Team Usage (14 days)
| Day | Agents Spawned | Skills Used |
|-----|----------------|-------------|
| ... | ...            | ...         |
```

If no agent/team data, display: "No agent or team sessions recorded in the last 14 days."

Do not silence this query's stderr. It used to select `agent_invocations` and
`team_type`, columns the sessions table never had, so it always failed and the
`||` arm reported an absence of activity instead of a broken query. An empty
result must mean empty data, never a schema error swallowed on the way out.

### Step 8: Hotspots (churn x complexity)

Surface where refactoring effort pays back most. This is command-time only (never in a hook):

```bash
python3 "$(craftsman-path hooks/lib/hotspot_analysis.py)" --since 12.month --top 15
```

Add to the report:

```
### Hotspots (refactor top-right first)
| File | Complexity | Churn | Quadrant | Risk |
|------|-----------|-------|----------|------|
| ...  | ...       | ...   | top-right | HIGH |
```

Prefer the team's existing tool report when one exists (`/craftsman:legacy audit --from <report>`); this built-in ranking is the zero-dependency fallback. See `knowledge/tooling-integration.md` and `knowledge/refactoring/refactoring-campaigns.md`.

### Step 9: Instinct Review (ADR-0020)

Read `references/instincts.md` in this skill's directory and follow it: each
pending instinct candidate (Step 9) and each cross-project promotion (Step 10)
waits for an explicit user decision.

### Step 11: Dashboard (`--dashboard`)

When `$ARGUMENTS` contains `--dashboard`, skip the textual report and read
`references/dashboard.md` in this skill's directory. Nothing is published
unless the user asks for it in so many words.
