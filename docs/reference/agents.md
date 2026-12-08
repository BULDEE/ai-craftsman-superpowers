# Agents Reference

The plugin provides **17 agents** (6 core, 11 shipped as ordinary copies of the packs' agents, which `scripts/native-manifests.py` checks byte for byte). Twelve are organized in two categories; the five `factory-*` agents are pipeline steps dispatched by `/craftsman:factory` and are described [at the end](#factory-pack):
- **4 Reviewers** - read-only analysis and code review
- **7 Craftsmen** - implementation specialists with domain expertise

## How to Use Agents

**Reviewers** are invoked for code review:

```
> Review this PR with the architect agent

> Run ai-engineer on the ML pipeline code
```

**Craftsmen** are invoked for implementation tasks:

```
> Use backend-craftsman to implement this use case

> Ask the architect to validate this design
```

**Agent Teams** (experimental, v1.5.0): Enable `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` to create multi-agent teams. The `team-lead` agent orchestrates other agents as teammates.

---

## Craftsman Agents (v1.5.0)

### team-lead

**Model**: Opus | **Effort**: high | **Memory**: user | **Max Turns**: 50

**Mission**: Orchestrator that delegates, challenges decisions, and validates deliverables. **Never codes directly.**

**Skills**: challenge

**Behavior**:
- Decomposes complex tasks into subtasks for specialists
- Challenges architectural decisions before implementation
- Validates deliverables against specifications
- Ensures conventional commits and test coverage

---

### backend-craftsman

**Model**: Sonnet | **Effort**: medium | **Memory**: project | **Max Turns**: 30

**Mission**: PHP/Symfony implementation expert.

**Skills**: test

**Expertise**:
- Symfony 7.4/8, API Platform 4, Doctrine ORM
- DDD tactical patterns (Aggregates, Value Objects, Domain Events)
- Messenger/Scheduler patterns
- References: symfony.com/doc, api-platform.com/docs/symfony/

**Mandatory Rules**: `strict_types`, `final` classes, private constructors, no setters, Clock abstraction.

---

### frontend-craftsman

**Model**: Sonnet | **Effort**: medium | **Memory**: project | **Max Turns**: 30

**Mission**: React/TypeScript implementation expert.

**Skills**: test

**Expertise**:
- React 19, TypeScript 5, Tailwind, shadcn/ui, TanStack Query
- 65 Vercel React best practices (waterfalls, bundle, server, client, re-renders)
- React 19 composition patterns (Server Components, Actions, use())

**Mandatory Rules**: No `any`, `readonly` by default, branded types, named exports only.

---

### architect

**Model**: Opus | **Effort**: high | **Memory**: project | **Max Turns**: 60

**Mission**: DDD/Clean Architecture validation. **Read-only - cannot edit or write files.**

**Disallowed Tools**: Edit, Write

**Validates**:
- Strategic DDD (bounded contexts, context maps, ubiquitous language)
- Tactical DDD (aggregates, entities, value objects, domain events)
- Clean Architecture layer dependencies
- CQRS and Event-Driven patterns

---

### ai-engineer

**Model**: Sonnet | **Effort**: medium | **Memory**: project | **Max Turns**: 30

**Mission**: AI/ML implementation specialist.

**Skills**: rag, agent-design, mlops

**Expertise**:
- RAG pipelines (chunking, embeddings, retrieval, generation)
- LLM integration (Claude, OpenAI)
- MCP server design and implementation
- Agent patterns (3P: Perceive/Plan/Perform)

---

### api-craftsman

**Model**: Sonnet | **Effort**: medium | **Memory**: project | **Max Turns**: 30

**Mission**: Senior API architect.

**Expertise**:
- API Platform 4, REST/HATEOAS standards
- OpenAPI specification, JSON-LD/Hydra
- API security (OAuth2, JWT)
- API design reviews and RESTful architecture decisions

---

### ui-ux-director

**Model**: Sonnet | **Effort**: medium | **Memory**: project | **Max Turns**: 20

**Mission**: UX quality and accessibility guardian.

**Validates**:
- WCAG 2.1 AA compliance (color contrast, keyboard nav, screen readers)
- Design token systems (spacing, typography, colors)
- Data visualization best practices
- SaaS dashboard UX patterns

---

### doc-writer

**Model**: Haiku (cost-optimized) | **Effort**: low | **Memory**: project | **Max Turns**: 20

**Mission**: Technical documentation specialist.

**Produces**:
- ADRs (Architecture Decision Records)
- README and CHANGELOG entries
- API documentation (OpenAPI)
- Runbooks and operational guides

**Verification**: Cross-references documentation against actual code to detect drift.

---

### legacy-surgeon

Legacy code surgeon - brings untested, tangled, inherited code under control without breaking it. Characterizes behavior first, breaks dependencies with seams, refactors under a net, and migrates with strangler-fig. Never rewrites from scratch. Use for legacy rescue, taming a god class, or getting code under test.

**Model**: Opus | **Effort**: high | **Memory**: project | **Max Turns**: 25

Use for: legacy rescue, taming a god class, characterization tests before a change, strangler-fig migration.

## Reviewer Agents

### Core Pack

### Architecture review

There is no `architecture-reviewer` agent. Architecture review is what
[`architect`](#architect) does, read-only, and that is the name to spawn.

**Checks**:
- Dependencies point inward (domain has no external imports)
- Domain layer purity
- Use case single responsibility
- Controller thinness
- Infrastructure isolation

**Severity Levels**:

| Level | Examples |
|-------|----------|
| BLOCKING | Domain imports infrastructure, business logic in controller |
| MUST FIX | Anemic domain, primitive obsession |
| IMPROVE | Missing value objects, unclear naming |

**Report Format**:

```markdown
## Architecture Review

### BLOCKING
1. **src/Domain/User.php:15** - Imports Doctrine EntityManager
   - Impact: Domain coupled to infrastructure
   - Fix: Inject repository interface instead

### VERDICT
[ ] APPROVE
[x] REQUEST_CHANGES
[ ] BLOCK
```

---

## Symfony Pack

### symfony-reviewer

**Mission**: Review PHP/Symfony code against DDD best practices.

**Checks**:
- Final classes (except Doctrine entities)
- Private constructors with static factories
- No public setters
- Strict types declaration
- Value objects for domain primitives
- Domain events for state changes

**Stack-Specific**:
- Doctrine mapping correctness
- Symfony service configuration
- Messenger handler patterns

---

### security-pentester

**Mission**: Security audit focused on web vulnerabilities.

**Checks**:
- OWASP Top 10
- SQL injection
- XSS vulnerabilities
- CSRF protection
- Authentication/authorization
- Input validation
- Sensitive data exposure

---

## React Pack

### react-reviewer

**Mission**: Review React/TypeScript code against best practices.

**Checks**:
- No `any` types
- Proper hook dependencies
- Component size and responsibility
- State management patterns
- Performance (memo, useCallback usage)
- Accessibility

---

## AI Pack

### ai-engineer

**Mission**: Review AI/ML code for production best practices.

**Domains**:

#### RAG Pipelines
- Chunking strategy and overlap
- Embedding model consistency
- Retrieval configuration
- Prompt grounding

#### MLOps
- Data versioning
- Experiment tracking
- Model testing
- Monitoring setup
- Reproducibility (seeds)

#### Agent Architecture
- 3P separation (Perceive/Plan/Perform)
- Tool definitions
- Memory management
- Safety boundaries

**Critical Checks**:
- [ ] No hardcoded API keys
- [ ] Error handling on LLM calls
- [ ] Bounded token usage
- [ ] Input validation
- [ ] Reproducibility

**Report Format**:
```markdown
## AI/ML Code Review

### BLOCKING
1. **src/rag/config.py:23** - Hardcoded API key
   - Risk: Security
   - Fix: Use environment variable

### METRICS AUDIT
| Metric | Status |
|--------|--------|
| Reproducibility | ⚠ No seeds |
| Observability | ✓ Logging OK |
| Testability | ✗ No tests |
| Security | ✗ Key exposed |

### VERDICT
[ ] APPROVE
[ ] REQUEST_CHANGES
[x] BLOCK
```

---

## Agent Output Format

All agents produce reports with:

1. **Scope**: What was reviewed
2. **Findings by severity**: BLOCKING > MUST FIX > IMPROVE
3. **Positive patterns**: What was done well
4. **Verdict**: APPROVE / REQUEST_CHANGES / BLOCK

## Agent Configuration (Frontmatter)

All agents are defined as `.md` files with YAML frontmatter. Supported fields:

| Field | Description | Example |
|-------|-------------|---------|
| `name` | Agent identifier | `backend-craftsman` |
| `description` | Purpose (used for selection) | `PHP/Symfony expert...` |
| `model` | LLM model | `opus`, `sonnet`, `haiku` |
| `effort` | Reasoning effort | `max`, `high`, `medium`, `low` |
| `tools` | Allowed tools | `Read, Glob, Grep, Bash` |
| `disallowedTools` | Blocked tools | `Edit, Write` |
| `maxTurns` | Maximum conversation turns | `30` |
| `skills` | Pre-loaded skills | `craftsman:scaffold, craftsman:spec` |
| `memory` | Memory scope | `project`, `user` |

## Creating Custom Agents

## Factory Pack

Five agents that are steps of a pipeline, not specialists to call on. Each
reads files, writes exactly one file, and replies with one line. They are
dispatched by `/craftsman:factory`, with a prompt its script generates; none
declares `isolation: worktree`, because the job's worktree is created by the
script and handed to them as a path (ADR-0032).

| Agent | Step | Writes | Tools |
|-------|------|--------|-------|
| `factory-intake` | Decide: ACCEPT, NEEDS-INFO, REJECT or ESCALATE; rate risk and surfaces | `intake.md` | Read, Glob, Grep, Write |
| `factory-spec-writer` | Model a domain change, then specify with testable acceptance criteria | `design.md`, `spec.md` | Read, Glob, Grep, Write |
| `factory-builder` | Implement test-first and commit; never pushes | `build.md` | Read, Glob, Grep, Bash, Edit, Write |
| `factory-reviewer` | Review the committed diff through one lens (a pack's reviewer, security, architecture, UI, API) | `round-N/review-<name>.md` | Read, Glob, Grep, Bash, Write |
| `factory-fetch` | Courier between a tracker's MCP server and the factory's files, driven by its connector's profile | `inbox/*.json` | everything but Bash, Edit, Agent, web |

See [Master Guide](../guides/master.md) for creating your own agents, or use `/craftsman:scaffold` to generate one.

Template:
```markdown
---
name: my-agent
description: What this agent does
model: sonnet
effort: high
tools: Read, Glob, Grep, Bash
maxTurns: 20
---

# Agent: [Name]

## Turn Budget

You run under `maxTurns`. Emit your deliverable as soon as the evidence
justifies it, keep the last third of the budget for writing it, and never let
your final action be a tool call.

## Mission
[One sentence purpose]

## Checklist
[What to verify]

## Report Format
[Output template]
```
