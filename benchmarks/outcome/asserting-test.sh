#!/usr/bin/env bash
# =============================================================================
# Whether a file a run changed is a test that asserts something. Sourced by
# score.sh, and by tests/meta/test-outcome-bench.sh to judge it directly.
#   _is_asserting_test <work dir> <changed file>
# =============================================================================
set -uo pipefail

# The code of a file, without its comment lines and with every quoted literal
# emptied: a word in a comment or a string checks nothing.
_test_code() { # <file>
    grep -vE '^[[:space:]]*(//|#|\*|/\*)' "$1" \
        | sed -E -e 's/"([^"\\]|\\.)*"/""/g' -e "s/'([^'\\\\]|\\\\.)*'/''/g" -e 's/`[^`]*`/``/g'
}

# A test file counts when it asserts something: an empty or placeholder test
# file earned the same credit as a real one (CR-370). The fixtures ship no test
# framework, so a plain script that throws on a failed expectation asserts too:
# read as no test, 18 of the 2026-12-12 p12 runs that wrote one counted 0 (CR-466).
# A method named throw (->, ., ::) is a call, not a throw.
_is_asserting_test() { # <work dir> <changed file>
    local code
    [[ -n "$2" && -f "$1/$2" ]] || return 1
    printf '%s' "$2" | grep -qE '(\.test\.|\.spec\.|Test\.php$|^tests?/)' || return 1
    code=$(_test_code "$1/$2")
    grep -qE '(assert[A-Za-z]*\(|expect\(|\$this->assert|assert\.|(^|[^A-Za-z0-9_$>.:])throw([^A-Za-z0-9_]|$))' <<< "$code"
}
