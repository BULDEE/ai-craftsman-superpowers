#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo "=== Symfony Pack Tests ==="

# Source validators
source "$ROOT_DIR/packs/symfony/hooks/php-validator.sh"
source "$ROOT_DIR/packs/symfony/hooks/layer-validator.sh"
source "$ROOT_DIR/packs/symfony/static-analysis/phpstan.sh"

# Provide mock helpers
VIOLATIONS=""
add_violation() { VIOLATIONS="${VIOLATIONS}$1:$2\n"; }
add_warning() { VIOLATIONS="${VIOLATIONS}WARN:$1:$2\n"; }
line_has_ignore() { return 1; }
metrics_record_violation() { true; }
FILE_PATTERN="test"

# Test: pack.yml exists and is valid
if [[ -f "$ROOT_DIR/packs/symfony/pack.yml" ]]; then
    log_pass "pack.yml exists"
else
    log_fail "pack.yml exists" "file not found"
fi

# Test: pack_validate_php detects missing strict_types
tmpfile=$(mktemp /tmp/test_php_XXXXXX)
cat > "$tmpfile" << 'PHP'
<?php
class Foo {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile"
if echo -e "$VIOLATIONS" | grep -q "PHP001"; then
    log_pass "PHP001: detects missing strict_types"
else
    log_fail "PHP001: detects missing strict_types" "not detected"
fi

# Test: pack_validate_php detects non-final class
if echo -e "$VIOLATIONS" | grep -q "PHP002"; then
    log_pass "PHP002: detects non-final class"
else
    log_fail "PHP002: detects non-final class" "not detected"
fi

# Test: pack_validate_php passes clean file
tmpfile2=$(mktemp /tmp/test_php_XXXXXX)
cat > "$tmpfile2" << 'PHP'
<?php

declare(strict_types=1);

final class Foo
{
    private function __construct() {}
}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if [[ -z "$(echo -e "$VIOLATIONS" | grep -v '^$' | grep -v '^WARN:')" ]]; then
    log_pass "Clean PHP file passes validation"
else
    log_fail "Clean PHP file passes validation" "got: $(echo -e "$VIOLATIONS")"
fi

# #153: PHP005 reads the catch body, not the line after the catch.
php005_case() { # <label> <fires|silent> <catch body source>
    printf '<?php\ndeclare(strict_types=1);\nfinal class Guard\n{\n    public function run(): void\n    {\n%s\n    }\n}\n' "$3" > "$tmpfile2"
    VIOLATIONS=""; _PHP_LEXICAL_FILE=""
    pack_validate_php "$tmpfile2"
    if echo -e "$VIOLATIONS" | grep -q "PHP005"; then [[ "$2" == fires ]]; else [[ "$2" == silent ]]; fi \
        && log_pass "$1" || log_fail "$1" "expected PHP005 to be $2, got: $(echo -e "$VIOLATIONS" | tr '\n' ' ')"
}
php005_case "PHP005: a one-line catch that logs is not empty" silent '        try { $this->work(); } catch (\Throwable $e) { $this->logger->error($e); }'
php005_case "PHP005: a catch holding only a comment is empty" fires $'        try {\n            $this->work();\n        } catch (\\Throwable $e) {\n            // ignored on purpose\n        }'
php005_case "PHP005: an empty pair of braces is empty" fires '        try { $this->work(); } catch (\Throwable $e) {}'
php005_case "PHP005: catch text inside a string is no catch" silent '        $doc = "catch (E $e) {}";'

# PHP004 reads code, not comments or string literals.
cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
final class ClockExample
{
    // Example: new DateTime() is discouraged here.
    public function text(): string
    {
        return 'new DateTime() and new \\DateTime() are documentation';
    }
}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q "PHP004"; then
    log_fail "PHP004: comments and strings are not instantiations" "got: $(echo -e "$VIOLATIONS")"
else
    log_pass "PHP004: comments and strings are not instantiations"
fi

# PHP004 is file-level (one finding per file, the baseline's contract), so
# each spelling gets its own file: one file holding both would prove only one.
for spelling in 'new DateTime()' 'new \DateTime()'; do
    printf '<?php\ndeclare(strict_types=1);\nfinal class ClockUsage\n{\n    public function now(): \\DateTime { return %s; }\n}\n' "$spelling" > "$tmpfile2"
    VIOLATIONS=""
    pack_validate_php "$tmpfile2"
    if [[ "$(echo -e "$VIOLATIONS" | grep -c 'PHP004')" -eq 1 ]]; then
        log_pass "PHP004: $spelling is detected"
    else
        log_fail "PHP004: $spelling" "got: $(echo -e "$VIOLATIONS")"
    fi
done

cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
final class ClockUsage
{
    public function local(): \DateTime { return new DateTime(); }
    public function global(): \DateTime { return new \DateTime(); }
}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if [[ "$(echo -e "$VIOLATIONS" | grep -c 'PHP004')" -eq 1 ]]; then
    log_pass "PHP004: a file with two instantiations reports once (file-level)"
else
    log_fail "PHP004: file-level" "got: $(echo -e "$VIOLATIONS")"
fi

# A final sibling, a comment, or an entity must not exempt another class.
cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
final class First {}
class Second {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q 'PHP002:.*Second'; then
    log_pass "PHP002: a final first class does not exempt a non-final second class"
else
    log_fail "PHP002: per-class final modifier" "got: $(echo -e "$VIOLATIONS")"
fi

cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
// final class CommentedOut {}
class Actual {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q 'PHP002:.*Actual'; then
    log_pass "PHP002: a final class in a comment is not a modifier"
else
    log_fail "PHP002: commented final class" "got: $(echo -e "$VIOLATIONS")"
fi

cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
final class FirstFinal {}
final class SecondFinal {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q "PHP002"; then
    log_fail "PHP002: all final classes" "got: $(echo -e "$VIOLATIONS")"
else
    log_pass "PHP002: multiple final classes stay clean"
fi

cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
final class AnonymousHolder
{
    public function make(): object { return new class {}; }
    public function name(): string { return self::class; }
}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if echo -e "$VIOLATIONS" | grep -q "PHP002"; then
    log_fail "PHP002: ::class and anonymous class" "got: $(echo -e "$VIOLATIONS")"
else
    log_pass "PHP002: ::class and new class are not named declarations"
fi

cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
#[ORM\Entity]
class EntityWithoutFinal {}
class OrdinaryService {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if [[ "$(echo -e "$VIOLATIONS" | grep -c 'PHP002')" -eq 1 ]] \
    && echo -e "$VIOLATIONS" | grep -q 'PHP002:.*OrdinaryService' \
    && ! echo -e "$VIOLATIONS" | grep -q 'PHP002:.*EntityWithoutFinal'; then
    log_pass "PHP002: a Doctrine entity exempts only itself"
else
    log_fail "PHP002: Doctrine exemption scope" "got: $(echo -e "$VIOLATIONS")"
fi

# PHP forbids `final` on an anonymous class (`new final class` does not
# parse), so PHP002 must never judge one, whatever stands between `new` and
# `class`: attributes, `readonly`, arguments, line breaks.
anonymous_forms=(
    'return new class {};'
    'return new class(1, 2) {};'
    'return new class extends AbstractLogger {};'
    'return new class implements Countable, IteratorAggregate {};'
    'return new readonly class {};'
    'return new #[Attr] class {};'
    'return new #[A] #[B(1)] readonly class extends Base {};'
    'return new #[A([1, 2])] class implements Countable {};'
    $'return new\n            #[A]\n            readonly\n            class\n            extends Base\n        {};'
    $'return new\n            class\n            implements Countable {};'
)
for form in "${anonymous_forms[@]}"; do
    cat > "$tmpfile2" << PHP
<?php
declare(strict_types=1);
final class AnonymousHolder
{
    public function make(): object
    {
        $form
    }
}
PHP
    VIOLATIONS=""
    pack_validate_php "$tmpfile2"
    if echo -e "$VIOLATIONS" | grep -q "PHP002"; then
        log_fail "PHP002: anonymous class [${form//$'\n'/ }]" "got: $(echo -e "$VIOLATIONS")"
    else
        log_pass "PHP002: anonymous class is not judged [${form//$'\n'/ }]"
    fi
done

# An anonymous class ahead of a non-final named class neither hides it nor
# is reported in its place: PHP002 stops at its first finding.
cat > "$tmpfile2" << 'PHP'
<?php
declare(strict_types=1);
$logger = new class extends AbstractLogger {
    public function log($level, $message, array $context = []): void {}
};
class Bar {}
PHP
VIOLATIONS=""
pack_validate_php "$tmpfile2"
if [[ "$(echo -e "$VIOLATIONS" | grep -c 'PHP002')" -eq 1 ]] \
    && echo -e "$VIOLATIONS" | grep -q 'PHP002:line 6: Class Bar should be final'; then
    log_pass "PHP002: a named class after an anonymous one is judged on its own line"
else
    log_fail "PHP002: named class after anonymous class" "got: $(echo -e "$VIOLATIONS")"
fi

# Test: pack_validate_php_layers detects domain→infra import
tmpfile3=$(mktemp /tmp/test_php_XXXXXX)
cat > "$tmpfile3" << 'PHP'
<?php
namespace App\Domain\Entity;
use App\Infrastructure\Repository\FooRepo;
PHP
VIOLATIONS=""
pack_validate_php_layers "$tmpfile3"
if echo -e "$VIOLATIONS" | grep -q "LAYER001"; then
    log_pass "LAYER001: detects Domain→Infrastructure import"
else
    log_fail "LAYER001: detects Domain→Infrastructure import" "not detected"
fi

# A commented-out import imports nothing (CR-373).
cat > "$tmpfile3" << 'PHP'
<?php
namespace App\Domain\Entity;
// use App\Infrastructure\Repository\FooRepo;
/* use App\Infrastructure\Repository\BarRepo; */
 * use App\Infrastructure\Repository\BazRepo;
# use App\Infrastructure\Repository\QuxRepo;
PHP
VIOLATIONS=""
pack_validate_php_layers "$tmpfile3"
if echo -e "$VIOLATIONS" | grep -q "LAYER001"; then
    log_fail "LAYER001: a commented import is not an import" "$(echo -e "$VIOLATIONS")"
else
    log_pass "LAYER001: a commented import is not an import"
fi

# Test: _pack_sa_phpstan_map_error mapping
result=$(_pack_sa_phpstan_map_error "src/Foo.php:42:Undefined variable \$bar")
if [[ "$result" == "PHPSTAN002" ]]; then
    log_pass "PHPStan: undefined variable → PHPSTAN002"
else
    log_fail "PHPStan: undefined variable → PHPSTAN002" "got $result"
fi

# Test: All referenced files in pack.yml exist
echo ""
echo "--- File references ---"
for f in hooks/php-validator.sh hooks/layer-validator.sh static-analysis/phpstan.sh; do
    if [[ -f "$ROOT_DIR/packs/symfony/$f" ]]; then
        log_pass "Reference exists: $f"
    else
        log_fail "Reference exists: $f" "file not found"
    fi
done

# Test: scaffold-types directory
if [[ -f "$ROOT_DIR/packs/symfony/commands/scaffold-types/api-resource.md" ]]; then
    log_pass "api-resource scaffold type exists"
else
    log_fail "api-resource scaffold type exists" "file not found"
fi

# Cleanup
rm -f "$tmpfile" "$tmpfile2" "$tmpfile3"

echo ""
echo "=== Results: $TESTS_PASSED passed, $TESTS_FAILED failed ==="
[[ $TESTS_FAILED -eq 0 ]] && exit 0 || exit 1
