#!/usr/bin/env bash
# =============================================================================
# AI-ML Pack Setup - Installs MCP server dependencies
# Run: bash packs/ai-ml/scripts/setup.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACK_DIR="$(dirname "$SCRIPT_DIR")"
MCP_DIR="$PACK_DIR/mcp/knowledge-rag"

require_node() {
    if ! command -v node &>/dev/null; then
        echo "ERROR: Node.js >= 20 is required for the knowledge-rag MCP server."
        echo "Install: https://nodejs.org/"
        exit 1
    fi

    local node_version
    node_version=$(node -v | sed 's/v//' | cut -d. -f1)
    if [[ "$node_version" -lt 20 ]]; then
        echo "ERROR: Node.js >= 20 required (found v${node_version})."
        exit 1
    fi
}

install_mcp() {
    if [[ ! -d "$MCP_DIR" ]]; then
        echo "WARN: MCP directory not found at $MCP_DIR"
        return 0
    fi
    echo "Installing knowledge-rag MCP dependencies..."
    cd "$MCP_DIR"
    npm ci --production 2>/dev/null || npm install --production
    echo "Building TypeScript..."
    npx tsc 2>/dev/null || echo "WARN: TypeScript build failed. Using pre-built dist/ if available."
    echo "Done! knowledge-rag MCP server is ready."
}

main() {
    echo "AI-ML Pack Setup"
    echo "================"
    require_node
    install_mcp
}

main "$@"
