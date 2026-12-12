#!/usr/bin/env bash
# =============================================================================
# The gate of the checks that need PyYAML: the manifest reader parity
# (hooks/lib/lang_registry.py), the rule registry reader parity
# (hooks/lib/rule_registry.py), the plugin.yaml validation and the SKILL.md
# frontmatter parse (tests/core/test-skill-frontmatter-yaml.sh). Sourced after
# test-helpers.sh, defines functions only.
#
# Each of them needs PyYAML. Where it is absent the check cannot run, and that
# is reported as not run, or as a failure under CRAFTSMAN_REQUIRE_PYYAML=1, which
# `scripts/ci-local.sh --ubuntu` sets in a container that pins PyYAML, so it
# does run there. The host leg and a machine without PyYAML run the fallback
# only.
# =============================================================================

YAML_PARITY_WHAT="manifest reader parity (PyYAML against the fallback)"

# yaml_parity_blocker <dir> - a sitecustomize.py that makes PyYAML unimportable
# for any python3 run with PYTHONPATH=<dir>.
yaml_parity_blocker() {
    cat > "$1/sitecustomize.py" <<'PY'
import sys


class _BlockYaml:
    def find_spec(self, name, path=None, target=None):
        if name == "yaml" or name.startswith("yaml."):
            raise ImportError("PyYAML made unavailable for this test")
        return None


sys.meta_path.insert(0, _BlockYaml())
PY
}

# yaml_absent_report "<what>" "<why>" - reports once that <what> did not run
# because PyYAML is absent: a failure under CRAFTSMAN_REQUIRE_PYYAML=1, else
# a not-run line.
yaml_absent_report() {
    if [[ "${CRAFTSMAN_REQUIRE_PYYAML:-}" == "1" ]]; then
        log_fail "$1" "PyYAML is absent and CRAFTSMAN_REQUIRE_PYYAML=1 requires it to run"
        return
    fi
    log_not_run "$1" "$2"
}

# yaml_parity_gate <noyaml_dir> [<what>] - 0 when both readers are reachable,
# else 1 after exactly one report naming <what> (default $YAML_PARITY_WHAT).
yaml_parity_gate() {
    local what="${2:-$YAML_PARITY_WHAT}"
    if PYTHONPATH="$1" python3 -c "import yaml" 2>/dev/null; then
        log_fail "control: PyYAML was not blocked" \
            "the fallback reader never ran, so the parity assertions are undetermined, not green"
        return 1
    fi
    if python3 -c "import yaml" 2>/dev/null; then
        log_pass "control: PyYAML is present and can be blocked (both readers are reachable)"
        return 0
    fi
    yaml_absent_report "$what" \
        "PyYAML is absent, so both readers are the fallback and the comparisons did not execute"
    return 1
}
