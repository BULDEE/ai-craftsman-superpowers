#!/usr/bin/env bash
# =============================================================================
# Export the curated coding skills to the Hermes (agentskills.io) shape.
#
# Six skills, not twenty-two (issue #19): team/parallel/loop/metrics/workflow
# are Claude Code orchestration and would be noise for a Hermes agent. Each
# export strips the Claude-only frontmatter, bundles every referenced
# knowledge/ file under references/ and rewrites the links, so nothing in the
# output points outside its own directory.
#
# Deterministic and idempotent: run it after editing a source skill, commit
# the result. tests/adapters/test-hermes-plugin.sh fails on any dead link.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$ROOT_DIR/adapters/hermes/skills"
CURATED="refactor legacy debug test spec design"

export_all() {
    local name
    for name in $CURATED; do
        python3 "$SCRIPT_DIR/export_hermes_skill.py" "$name" "$ROOT_DIR" "$OUT_DIR"
    done
}

main() {
    export_all
    if grep -rn "knowledge/" "$OUT_DIR" --include="SKILL.md" >/dev/null 2>&1; then
        echo "export-hermes-skills: dead knowledge/ link left in output" >&2
        exit 1
    fi
    echo "export complete: $OUT_DIR"
}

main
