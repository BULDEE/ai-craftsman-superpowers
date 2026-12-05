#!/usr/bin/env bash
# =============================================================================
# One literal blanker for every scanner (#156).
#
# The ratchet, structural_metrics.py and the Go and Rust packs each blanked
# comments and strings their own way, and a fix in one never reached the
# others. hooks/lib/literal_blanker.py is the one engine now, each consumer
# passes a grammar. Asserted here: the defects the old blankers carried are
# gone (a PHP `#` comment and a heredoc read as code, a line break escaped in
# a string dropped), and every consumer reaches the shared engine.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== One literal blanker (#156) ==="

LIB="$ROOT_DIR/hooks/lib"
PSM="$LIB/structural_metrics.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/craftsman-blanker.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# --- A PHP `#` comment is a comment -------------------------------------------
cat > "$WORK/Hash.php" <<'PHP'
<?php

declare(strict_types=1);

final class Tidy
{
    # if ($a) { if ($b) { if ($c) {
    public function run(): void
    {
    }
}
PHP
HASH_OUT="$(python3 "$PSM" "$WORK/Hash.php" php-like)"
assert_not_contains "braces in a PHP # comment are not counted (no NEST001)" "$HASH_OUT" "NEST001"

cat > "$WORK/Legacy.php" <<'PHP'
<?php

declare(strict_types=1);

# class Legacy kept for reference
final class Current
{
}
PHP
LEX_OUT="$(python3 "$ROOT_DIR/packs/symfony/hooks/php_lexical_checks.py" all "$WORK/Legacy.php")"
assert_not_contains "a class named in a PHP # comment is not a class (no PHP002)" "$LEX_OUT" "PHP002"

ATTRIBUTE="$(python3 -c "
import sys; sys.path.insert(0, '$LIB')
from structural_metrics import clean
print(clean(\"#[Route('/x')]\nfinal class A {}\n\", 'php-like').splitlines()[0])
")"
assert_contains "a PHP attribute #[...] stays code" "$ATTRIBUTE" "^#\[Route(    )\]$"

# --- A heredoc is a string -----------------------------------------------------
cat > "$WORK/Heredoc.php" <<'PHP'
<?php

declare(strict_types=1);

final class Mail
{
    public function body(): string
    {
        $text = <<<EOT
            if ($a) { if ($b) { if ($c) {
            EOT;
        $sql = <<<'SQL'
            } } }
            SQL;
        return $text . $sql;
    }
}
PHP
HEREDOC_OUT="$(python3 "$PSM" "$WORK/Heredoc.php" php-like)"
assert_not_contains "braces in a heredoc are not counted (no NEST001)" "$HEREDOC_OUT" "NEST001"
CLOSING="$(python3 -c "
import sys; sys.path.insert(0, '$LIB')
from structural_metrics import clean
print(repr(clean(open(sys.argv[1]).read(), 'php-like').splitlines()[10]))
" "$WORK/Heredoc.php")"
assert_contains "the ; after a closing heredoc tag stays code" "$CLOSING" "^'  *;'$"

# --- A line break escaped in a string stays a line break ----------------------
cat > "$WORK/escaped.ts" <<'TS'
const banner = "first \
second";
export function f(a: number, b: number, c: number, d: number): number {
    return a;
}
TS
ESCAPED_OUT="$(python3 "$PSM" "$WORK/escaped.ts" c-like)"
assert_contains "after an escaped line break, findings keep their line (PARAM001 line 3)" \
    "$ESCAPED_OUT" "PARAM001|line 3: f()"

# --- A misspelled grammar mode is refused --------------------------------------
MODE="$(python3 -c "
import sys; sys.path.insert(0, '$LIB')
from literal_blanker import Grammar
try:
    Grammar(hash_comments='words')
    print('accepted')
except ValueError as error:
    print(error)
")"
assert_contains "an unknown grammar mode is refused at construction" "$MODE" "unknown grammar mode 'words'"

# --- The guard: every consumer reaches the one blanker ---------------------------
#
# Behavioural, as for walk_braces: each consumer's `blank` is replaced by a spy
# that checks it is the shared function and records the grammar it receives.
printf '<?php\nfinal class P {}\n' > "$WORK/spy.php"
printf 'export const x = 1;\n' > "$WORK/spy.ts"
printf 'package main\n\nfunc F() {}\n' > "$WORK/spy.go"
printf 'fn f() {}\n' > "$WORK/spy.rs"
cat > "$WORK/spy.py" <<'PY'
import importlib.util, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import literal_blanker

def load(path):
    spec = importlib.util.spec_from_file_location("consumer", path)
    module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
    return module

def spied(module, call):
    seen = []
    real = module.blank
    def spy(source, grammar):
        seen.append(grammar)
        return real(source, grammar)
    module.blank = spy
    call()
    return real is literal_blanker.blank, seen

kind, target = sys.argv[2], sys.argv[3]
if kind in ("php-like", "c-like"):
    import structural_metrics as module
    shared, seen = spied(module, lambda: module.analyze(target, kind))
    expected = module.GRAMMARS[kind]
elif kind == "ratchet":
    import ratchet as module
    shared, seen = spied(module, lambda: module.measure(Path(target)))
    expected = literal_blanker.SYNTAXES["slash-template"]
else:
    module = load(sys.argv[4])
    shared, seen = spied(module, lambda: module.analyze(target))
    expected = module.GRAMMAR
print("shared=%s grammar=%s" % (shared, bool(seen) and all(grammar is expected for grammar in seen)))
PY
for case in "php-like:spy.php:" "c-like:spy.ts:" "ratchet:spy.ts:" \
            "go:spy.go:packs/go/hooks/go_structure.py" "rust:spy.rs:packs/rust/hooks/rust_structure.py"; do
    kind="${case%%:*}"; rest="${case#*:}"; sample="${rest%%:*}"; module="${rest#*:}"
    SPY="$(cd "$ROOT_DIR" && CLAUDE_PLUGIN_ROOT="$ROOT_DIR" python3 "$WORK/spy.py" "$LIB" "$kind" "$WORK/$sample" "$ROOT_DIR/$module" 2>&1)"
    assert_contains "$kind reaches literal_blanker.blank with its own grammar (spy)" "$SPY" "shared=True grammar=True"
done

OWN="$(grep -rnE "def (blank_literals|_blank_literals)\b|class _Cleaner\b" "$ROOT_DIR/hooks" "$ROOT_DIR/packs" --include='*.py')"
if [[ -z "$OWN" ]]; then
    log_pass "no scanner keeps a blanker of its own"
else
    log_fail "no scanner keeps a blanker of its own" "$OWN"
fi

test_summary
