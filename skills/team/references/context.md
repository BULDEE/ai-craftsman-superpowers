## /craftsman:team context {#team-context}

Analyze the codebase to recommend the optimal team composition.

### Step 1: Structure Analysis

Use the **Glob** tool to list source files (exclude vendor/node_modules/.git):
- `Glob("src/**/*.php")` - list PHP source files
- `Glob("src/**/*.ts")` and `Glob("src/**/*.tsx")` - list TypeScript source files

Report up to 200 files found. If no files match, say "No source files found."

### Step 2: Detect Stack

Use the **Glob** tool to check for stack indicator files:
- `Glob("composer.json")` → if exists, set PHP_DETECTED=true
- `Glob("package.json")` → if exists, set NODE_DETECTED=true

If PHP detected, use **Grep** to check `composer.json` for:
- `"symfony/framework-bundle"` → SYMFONY=true/false
- `"langchain"`, `"openai"`, or `"pgvector"` → AI_PHP=true/false

If Node detected, use **Grep** to check `package.json` for:
- `"react"` → REACT=true/false
- `"langchain"`, `"openai"`, or `"@anthropic"` → AI_NODE=true/false

### Step 3: Bounded Context Detection

Use the **Glob** tool to detect DDD layers:
- `Glob("src/Domain/**")`, `Glob("src/Application/**")`, `Glob("src/Infrastructure/**")`, `Glob("src/Presentation/**")`

If no DDD directories found, say "No DDD structure detected."

Use the **Glob** tool to detect bounded contexts:
- `Glob("src/*/")` - list top-level directories under src/, excluding Domain/Application/Infrastructure/Presentation/vendor/node_modules

### Step 4: Count Files by Layer

Use the **Glob** tool to count files per DDD layer:
- `Glob("src/Domain/**/*")` → count results → "Domain: N files"
- `Glob("src/Application/**/*")` → count results → "Application: N files"
- `Glob("src/Infrastructure/**/*")` → count results → "Infrastructure: N files"
- `Glob("src/Presentation/**/*")` → count results → "Presentation: N files"

If no layered structure found, say so.

Use the **Glob** tool to count frontend files:
- `Glob("src/components/**/*")`, `Glob("src/hooks/**/*")`, `Glob("src/pages/**/*")`, `Glob("src/services/**/*")`
- Only display directories with count > 0

### Step 5: Output Recommendation

Present findings as:

```markdown
## Codebase Analysis

### Bounded Contexts Found
<list each context with file count>

### Stack
- Backend: <detected stack and versions>
- Frontend: <detected stack and versions>
- AI/ML: <detected if present>

### Recommended Team

For this codebase, I recommend:
<agent list with rationale>

### Suggested Workflow
<workflow type with reasoning>

### Next Step
Run `/craftsman:team create` and select the recommended template,
or let me generate a custom config based on this analysis.
```
