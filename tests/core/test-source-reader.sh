#!/usr/bin/env bash
# =============================================================================
# One source reader and one size cap for every structural scanner (#156).
#
# brace_scanner.read_source declined past 512 KB, counted characters rather
# than bytes, and followed a symlink. structural_metrics._read_source declined
# past 2 MB and refused a link. The four scanners now read through one function
# that keeps the guards of both, so Go and Rust measure what PHP and TypeScript
# measure, and none of them reads /dev/zero through a link.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== One source reader, one size cap (#156) ==="

LIB="$ROOT_DIR/hooks/lib"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-reader.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# --- One cap, read by every consumer ------------------------------------------
CAPS="$(python3 -c "
import sys; sys.path.insert(0, '$LIB')
import brace_scanner, structural_metrics, hotspot_analysis
print(brace_scanner.MAX_SOURCE_BYTES, structural_metrics.MAX_SOURCE_BYTES, hotspot_analysis.MAX_SOURCE_BYTES,
      structural_metrics.MAX_SOURCE_BYTES is brace_scanner.MAX_SOURCE_BYTES)
")"
if [[ "$CAPS" == "2097152 2097152 2097152 True" ]]; then
    log_pass "brace_scanner, structural_metrics and hotspot_analysis read one cap of 2 MB"
else
    log_fail "brace_scanner, structural_metrics and hotspot_analysis read one cap of 2 MB" "got '$CAPS'"
fi
DEFINITIONS="$(grep -n "MAX_SOURCE_BYTES *=" "$LIB/structural_metrics.py" "$LIB/brace_scanner.py")"
if [[ "$(grep -c . <<<"$DEFINITIONS")" == "1" ]] && grep -q "brace_scanner.py" <<<"$DEFINITIONS"; then
    log_pass "the cap is defined once, in brace_scanner.py"
else
    log_fail "the cap is defined once, in brace_scanner.py" "$DEFINITIONS"
fi

read_length() {
    python3 -c "
import sys; sys.path.insert(0, '$LIB')
from brace_scanner import read_source
text = read_source(sys.argv[1])
print('None' if text is None else len(text))
" "$1"
}

# --- The cap counts bytes, inclusive ------------------------------------------
python3 -c "
import sys; sys.path.insert(0, '$LIB')
from brace_scanner import MAX_SOURCE_BYTES
open(sys.argv[1], 'wb').write(b'a' * MAX_SOURCE_BYTES)
open(sys.argv[2], 'wb').write(b'a' * (MAX_SOURCE_BYTES + 1))
" "$WORK/at-cap.txt" "$WORK/past-cap.txt"
assert_contains "a file of exactly the cap is read whole" "$(read_length "$WORK/at-cap.txt")" "^2097152$"
assert_contains "a file one byte past the cap is refused" "$(read_length "$WORK/past-cap.txt")" "^None$"

# --- Only a regular file is read ----------------------------------------------
printf 'small\n' > "$WORK/small.txt"
ln -s "$WORK/small.txt" "$WORK/link-to-small"
mkdir "$WORK/a-directory"
ln -s /dev/zero "$WORK/link-to-zero"
assert_contains "a symlink to a small readable file is refused" "$(read_length "$WORK/link-to-small")" "^None$"
assert_contains "a directory is refused" "$(read_length "$WORK/a-directory")" "^None$"
ZERO="$(run_with_timeout 10 python3 -c "
import sys; sys.path.insert(0, '$LIB')
from brace_scanner import read_source
print(read_source(sys.argv[1]))
" "$WORK/link-to-zero")"; ZERO_EXIT=$?
if [[ "$ZERO_EXIT" == "0" && "$ZERO" == "None" ]]; then
    log_pass "a symlink to /dev/zero is refused within 10 seconds"
else
    log_fail "a symlink to /dev/zero is refused within 10 seconds" "exit=$ZERO_EXIT out='$ZERO'"
fi

# --- Newlines as text mode reads them, so line numbers do not move ------------
printf 'a\r\nb\rc' > "$WORK/newlines.txt"
NEWLINES="$(python3 -c "
import sys; sys.path.insert(0, '$LIB')
from brace_scanner import read_source
print(repr(read_source(sys.argv[1])))
" "$WORK/newlines.txt")"
assert_contains "CRLF and a lone CR read as LF" "$NEWLINES" "^'a\\\\nb\\\\nc'$"

# --- Go and Rust measure files between 512 KB and 2 MB -------------------------
pad_to_a_megabyte() {
    python3 -c "
import sys
with open(sys.argv[1], 'a') as handle:
    handle.write('// padding line kept to grow the file past half a megabyte\n' * 17000)
" "$1"
}
printf 'package main\n\nfunc Big(a, b, c, d int) {}\n' > "$WORK/big.go"
pad_to_a_megabyte "$WORK/big.go"
printf 'fn big(a: u8, b: u8, c: u8, d: u8) {}\n' > "$WORK/big.rs"
pad_to_a_megabyte "$WORK/big.rs"
GO_OUT="$(CLAUDE_PLUGIN_ROOT="$ROOT_DIR" python3 "$ROOT_DIR/packs/go/hooks/go_structure.py" "$WORK/big.go" 2>&1)"
assert_contains "a Go file of about 1 MB is measured (PARAM001)" "$GO_OUT" "PARAM001"
RUST_OUT="$(CLAUDE_PLUGIN_ROOT="$ROOT_DIR" python3 "$ROOT_DIR/packs/rust/hooks/rust_structure.py" "$WORK/big.rs" 2>&1)"
assert_contains "a Rust file of about 1 MB is measured (PARAM001)" "$RUST_OUT" "PARAM001"

test_summary
