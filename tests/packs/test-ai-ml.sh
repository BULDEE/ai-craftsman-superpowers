#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== AI-ML Pack Tests ==="

# Test: pack.yml exists and is valid
if [[ -f "$ROOT_DIR/packs/ai-ml/pack.yml" ]]; then
    log_pass "pack.yml exists"
else
    log_fail "pack.yml exists" "file not found"
fi

# Test: wildcard stack compatibility
stack_line=$(grep "stack:" "$ROOT_DIR/packs/ai-ml/pack.yml")
if echo "$stack_line" | grep -q '"\*"'; then
    log_pass "Stack compatibility is wildcard (*)"
else
    log_fail "Stack compatibility is wildcard" "got: $stack_line"
fi

# Test: ai-engineer agent exists
if [[ -f "$ROOT_DIR/packs/ai-ml/agents/ai-engineer.md" ]]; then
    log_pass "ai-engineer agent exists"
else
    log_fail "ai-engineer agent exists" "file not found"
fi

# Test: knowledge files exist
for f in mlops-principles.md rag-architecture.md vector-databases.md; do
    if [[ -f "$ROOT_DIR/packs/ai-ml/knowledge/$f" ]]; then
        log_pass "Knowledge: $f exists"
    else
        log_fail "Knowledge: $f exists" "file not found"
    fi
done

# Test: commands exist
for f in rag.md mlops.md agent-design.md; do
    if [[ -f "$ROOT_DIR/packs/ai-ml/commands/$f" ]]; then
        log_pass "Command: $f exists"
    else
        log_fail "Command: $f exists" "file not found"
    fi
done

# Test: no setup script ships. It installed npm packages for the knowledge-rag
# server ADR-0024 removed, and the directory refuses a plugin file that
# downloads code.
if [[ ! -e "$ROOT_DIR/packs/ai-ml/scripts/setup.sh" ]]; then
    log_pass "no setup script installs packages for a removed server"
else
    log_fail "no setup script installs packages" "packs/ai-ml/scripts/setup.sh is back"
fi

# Test: no MCP server shipped (removed in v4.0.0, ADR-0024)
if ! grep -q "mcpServers:" "$ROOT_DIR/packs/ai-ml/pack.yml" && [[ ! -d "$ROOT_DIR/packs/ai-ml/mcp" ]]; then
    log_pass "no MCP server declared or shipped (ADR-0024)"
else
    log_fail "MCP removal" "pack still declares or ships an MCP server"
fi

echo ""
echo "=== Results: $TESTS_PASSED passed, $TESTS_FAILED failed ==="
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
