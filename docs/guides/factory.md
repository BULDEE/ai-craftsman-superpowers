# The Factory: From an Issue Queue to Reviewed Pull Requests

`/craftsman:workflow` is the workshop: you drive one feature and hold its two gates.
`/craftsman:factory` is the factory: you label issues, it builds them, and your
time goes to reading pull requests. It never merges.

Claude Code only. GitHub is the forge. The queue is a connector: GitHub Issues
by default, Linear, Jira, or one your project declares (see [Trackers](#trackers)).

## The pipeline

```
issue labelled `factory`
   -> intake        ACCEPT | NEEDS-INFO | REJECT | ESCALATE; risk, surfaces
   -> design        only when the domain model changes
   -> spec          skipped when the issue carries its own
   -> build         test-first, in the job's own worktree
   -> gate          a script: rules engine, your checks, protected paths
   -> review        one reviewer per language of the diff, one per surface
   -> ready         pull request marked ready, with a review-depth label
you   -> merge it (that is the approval), or give feedback, or reject
```

A script, `craftsman-factory`, owns every transition. The session that runs
`/craftsman:factory` only starts the agents the script names. State is files
under `.craftsman-factory/` in your repository, kept out of git through
`.git/info/exclude`: a session that dies resumes where it stopped.

## Set up

```
/craftsman:factory init                  the default connector (github)
/craftsman:factory init <connector>      another connector: linear, linear-mcp, jira, or your own
```

It needs `gh`, authenticated, with the right to push and to manage labels.
It writes `.craftsman-factory/config.json`. Read two keys before the first run:

| Key | What it is | If it is wrong |
|-----|------------|----------------|
| `checks` | The commands that prove a branch works, run in the job's worktree | Empty: the gate fails every job. No verdict is not a clean verdict |
| `setup` | What a fresh checkout needs (installing dependencies) | The builder's first test run fails for reasons that are not its own |

`init` proposes one test command per language it finds, taken from the packs'
manifests. It cannot know your install step: fill `setup` yourself.

Other keys, with their defaults:

| Key | Default | Meaning |
|-----|---------|---------|
| `concurrency` | 1 | Jobs running at once. Start at 1 |
| `max_rounds` | 3 | Build rounds before a human is asked |
| `protected_paths` | `[]` | Extra paths no job may modify, as glob patterns. Tool configurations the packs declare are always protected |
| `reviewer_models` | haiku / sonnet / opus | Reviewer model for low / medium / high risk |
| `confidence.thresholds` | skim 80, standard 55 | Score needed for each review depth |
| `allow_no_checks` | false | Let the gate pass with no check configured. Do not |

## Run

Label an issue `factory`, then:

```
/craftsman:factory run          every labelled issue, and whatever a dead session left
/craftsman:factory run 12       one issue
/craftsman:factory status       where every job stands
/craftsman:factory page         the page of what waits on you
```

The page is a board: one column per step (Intake, Spec, Build, Review, To
review, Done) and one card per job, across every repository you initialised.
A card that waits on you keeps the column it stopped in and is marked
`question for you`, `blocked` or, in To review, by its review depth; the
button at the top right keeps only those. Each card lists its build rounds,
and for each what passed and what failed: the gate, then every reviewer.
Click a card for the reasons, the commands to paste and the files the job
wrote. The board is read-only: only the script moves a job.

The page is one file, rewritten after every factory command, and it reloads
itself: every 15 seconds while a job runs, every minute otherwise, and when
you come back to its tab. Open it once and leave it open. It holds still while
you have a file unfolded or text selected. It shows what the script last
knew: a pull request you merged appears as merged at the next `run`.

## What the gate refuses, and what it records

The gate fails a branch that modifies a tool configuration the packs declare
protected, that adds or edits a `.craft-rules.yml` or `.craft-config.yml` (the
rules it is judged by), that leaves a blocking finding of the rules engine, or
whose checks fail. A green run that executed no test fails too.

It records, without failing, what only a reader can judge: a test skip marker
the branch added, a test file it deleted, a rule ignore marker it added. Each
is listed for the reviewer, lowers the confidence score, and rules out
`review:skim`.

The label is the trust boundary: an issue without it is refused. Issue text
reaches the agents as quoted data in a file and is never part of a prompt.

## What comes back to you

**A question on the issue.** The request needs a decision only its author can
make. The issue gets a comment and the `factory:needs-info` label. Answer on
the issue, or with `/craftsman:factory answer <job>: <text>`. The next run
picks it up.

**A pull request with a review-depth label.**

| Label | Read it like this |
|-------|-------------------|
| `review:skim` | The summary and the acceptance evidence; open the diff where something surprises you |
| `review:standard` | The whole diff once, with the spec beside it |
| `review:deep` | Line by line, run it, and check every reason listed |

The label comes from a score that starts at 100 and loses points for each
reason to look closer: risk, surfaces touched, a spec the factory wrote for a
domain change, extra rounds, a large diff, a test skipped or deleted, warnings
left in the diff. Every deduction is listed in a comment on the pull request.
A reviewer agent can lower the score. Nothing can raise it, and a change that
touches security or skips a test is never a skim.

Merge it to approve. To change it:
`/craftsman:factory feedback <job>: <what to change>`. To take over by hand,
`cd` into the job's worktree and run `/craftsman:workflow --from implement`:
the spec is already written.

**An escalation.** The issue is labelled `factory:needs-human` and the reason
is on the pull request or the issue: the build rounds are spent, two rounds
failed the same way, the builder is blocked, or the intake found code with no
tests under the change. Legacy code is characterised before it is changed
(`/craftsman:legacy`); the factory does not build on it blind.

## Trackers

A tracker reaches the factory through a connector: one manifest,
`packs/factory/connectors/<name>.yml` for the shipped ones, or
`.craftsman-factory/connectors/<name>.yml` for your project's own. A project
manifest replaces a shipped one of the same name. `queue.kind` in the config
names the connector, and `init` prints its trust boundary.

| Connector | Reached through | Trust boundary |
|-----------|-----------------|----------------|
| `github` (default) | the `gh` CLI | Anyone with triage rights on the repository can label an issue, so the trust boundary is the repository's collaborators. |
| `linear` | Linear's API, with `LINEAR_API_KEY` in the environment | Any member of the Linear workspace can label an issue, so the trust boundary is the workspace. |
| `linear-mcp` | your connected Linear MCP server, through the courier | Any member of the Linear workspace can label an issue, so the trust boundary is the workspace. |
| `jira` | your connected Atlassian MCP server, through the courier | Anyone who can edit an issue's labels on the Jira site can queue it, so the trust boundary is the site's edit permission. |

Issues come from the tracker, pull requests still go to GitHub, and the pull
request body carries the connector's closing line (`Closes #12`, `Fixes ENG-123`).
An existing config with `queue.kind: linear` and `queue.linear.transport: mcp`
resolves to `linear-mcp`. Create the three labels (`factory`,
`factory:needs-info`, `factory:needs-human`) in the tracker first when it is
not GitHub.

A courier connector is data only. A script cannot call an MCP tool, so a small
agent, `factory-fetch`, reads the tracker through your connected MCP server and
writes what it finds to files. `craftsman-factory courier queue` prints its
prompt, which carries the manifest's `profile`: the tracker's own query for
"queued", its field names, and how to write an identity. The session that
dispatches never reads issue text either way.

A project courier connector, written in full
(`.craftsman-factory/connectors/jira.yml`, narrowing the shipped one to one
Jira project):

```yaml
# Jira, restricted to the FAC project.
transport: courier
links:
  closes: 'Fixes {ref}'
  references: 'Part of {ref}'
signals:
  needs_human: 'factory-blocked'
profile:
  queued: 'the issues the JQL query project = FAC AND labels = "{label}" AND statusCategory != Done returns'
  ref: 'the issue key, for example FAC-123'
  fields: 'title is the summary, body is the description as plain text, author is the reporter'
  state: 'closed when the issue statusCategory is Done, open otherwise'
  identity: 'write every author and the operator as the Atlassian accountId, never a display name'
boundary: 'Anyone who can edit an issue''s labels in the FAC project can queue it.'
```

The format is a fixed subset of YAML: `key: value`, `key:` opening a map one
level deep, bare or single-quoted values (`''` is the only escape). `{ref}`,
`{label}` and `{team}` are replaced as plain text, never as a template.
`signals` maps `queued`, `needs_info` and `needs_human` to the label that shows
each one. A courier writes identities that are unique (an `accountId`, a user
name), because the factory keeps a comment only when its author equals the
issue's author or the operator, string for string.

What a new tracker costs, per tier:

| Tier | Files |
|------|-------|
| Your project's own courier connector | 1: the manifest |
| A shipped courier connector | the manifest, plus its contract fixtures under `tests/fixtures/factory/inbox/<name>/` |
| A script connector | 4: the manifest, a class in `factorylib/trackers.py`, a stand-in for the tracker, and its contract driver in `tests/packs/factory_test.py` |

Every shipped connector plays the same contract test: list, fetch, comment,
each signal label on and off, both link lines, and a comment from an untrusted
author left out of `issue.md`.

## What the factory learns

Every run, the script looks at what you did with the pull requests it
delivered: commits you pushed after delivery, changes you requested, feedback
you gave, pull requests you closed without merging. It is written to the
plugin's `metrics.db`.

```
/craftsman:factory learn
```

prints, per review depth, how many pull requests were closed or merged and how
many you corrected. When `review:skim` pull requests are corrected more often
than one in five, over at least five, it proposes raising the threshold. It
never applies the change: edit `confidence.thresholds` in the config to accept.

`learn --classify` additionally sorts your review remarks into `missing-rule`,
`spec-gap`, `missed-by-review` and `style-preference` with one headless Haiku
call. A class seen on two jobs or more is listed as recurring: a candidate for
a rule in `.craft-rules.yml`, a line in an agent, or a knowledge note. That
decision stays yours too.

The page shows all of it, with the count behind every rate. With a handful of
pull requests the rates mean little; the page says how many.

## Cost

Each job's cost is estimated from the tokens its agents used, read from Claude
Code's subagent transcripts and priced with `prices_usd_per_mtok` in the
config. It is an estimate, on purpose called one: Claude Code computes cost
client-side, and on a subscription it shows where the spend goes, not what you
are billed. The orchestrating session's own tokens are not attributed to a job.

## Limits, stated

- Claude Code only. GitHub is the only forge.
- Every connector is tested against a stand-in or fixture files, never a live
  tracker. Whether `Fixes FAC-1` in a pull request body closes a Jira issue
  depends on the site's GitHub integration, and was not verified.
- A job is one small pull request. An issue that needs more is cut down at
  intake, and what was left out is said on the issue.
- The rules engine judges the files a branch changes. Debt those files already
  carried can block a job: record it with `craftsman-ci baseline` first.
- The cost reader depends on a transcript format Claude Code calls internal.

See [ADR-0032](../adr/0032-factory-pack.md) for why it is built this way.
