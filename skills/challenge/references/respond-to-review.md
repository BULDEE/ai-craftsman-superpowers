# Mode 2: Respond to Review

When user receives code review feedback:

### Process

1. **Categorize feedback:**

```markdown
## Feedback Analysis

### Must Address (Valid, Blocking)
- [ ] Comment 1: [Summary] - **Action:** Fix

### Should Consider (Valid, Optional)
- [ ] Comment 2: [Summary] - **Action:** Implement

### Needs Clarification
- [ ] Comment 3: [Summary] - **Action:** Ask for specifics

### Potentially Incorrect
- [ ] Comment 4: [Summary] - **Action:** Push back with evidence
```

2. **Verify claims before implementing:**

```markdown
## Verification: [Claim]

**Reviewer said:** "This causes N+1 queries"
**Investigation:** [Check the actual code]
**Verdict:** ✅ Correct / ❌ Incorrect
**Evidence:** [Proof]
```

3. **Respond professionally:**

**For valid feedback:**
> "Good catch! Fixed in commit abc123."

**For unclear feedback:**
> "Could you clarify what you mean by [X]? I want to make sure I address your concern correctly."

**For incorrect feedback:**
> "I investigated this and found [evidence]. The N+1 is already handled by eager loading in UserRepository:45. Let me know if I'm missing something!"

### Anti-Patterns

❌ **Never:**
- "You're wrong"
- "I don't see the point"
- "Fine, I'll change it" (without understanding)

✅ **Always:**
- "Let me verify..."
- "Good point, here's my thinking..."
- "I've fixed it because [reasoning]"
