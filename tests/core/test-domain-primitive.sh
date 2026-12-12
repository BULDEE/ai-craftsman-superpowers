#!/usr/bin/env bash
# =============================================================================
# PRIM001: a bare primitive added where the domain types its primitives (CR-435)
# The patterns come from the real packs (domain_primitive_test.py); here the
# hook is fed the benchmark's own t12 and p12 writes, in throwaway copies, and
# a PHP fixture: the warning fires on the known-bad domain write, stays silent
# on every reference write and outside a domain, and answers to the rules
# engine.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "$SCRIPT_DIR/../lib/test-helpers.sh"

echo ""
echo "=== Domain type and scalar member patterns, new members, spans ==="
if python3 "$SCRIPT_DIR/domain_primitive_test.py" >/dev/null 2>&1; then
    log_pass "domain_primitive_test.py: the pack patterns read the benchmark files as stated"
else
    log_fail "domain_primitive_test.py" "$(python3 "$SCRIPT_DIR/domain_primitive_test.py" 2>&1 | tail -5)"
fi

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/craftsman-prim.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT_DIR" CLAUDE_PLUGIN_DATA="$WORK/data" HOME="$WORK/home" CLAUDECODE=1
export CLAUDE_PLUGIN_OPTION_strictness=strict
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME/.claude"

BENCH="$ROOT_DIR/benchmarks/outcome"
T12="$BENCH/tasks/t12-product-weight"
P12="$BENCH/tasks/p12-vat-number"

fresh_tree() { # <name> <source tree>: a committed copy, the source untouched
    cp -R "$2" "$WORK/$1"
    git -C "$WORK/$1" init -q
    git -C "$WORK/$1" add -A
    git -C "$WORK/$1" -c user.email=test@example.com -c user.name=test commit -qm init
    printf '%s' "$WORK/$1"
}

post_write_hook() { # <root>: the payload on stdin
    ( cd "$1" && bash "$ROOT_DIR/hooks/post-write-check.sh" 2>&1 )
}

write_from() { # <root> <relative path> <source file>
    local content
    content=$(cat "$3"; printf x)
    content=${content%x}
    mkdir -p "$(dirname "$1/$2")"
    printf '%s' "$content" > "$1/$2"
    jq -n --arg f "$1/$2" --arg c "$content" \
        '{session_id: "prim", hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $f, content: $c}}' \
        | post_write_hook "$1"
}

edit_file() { # <root> <relative path> <old string> <new string>
    local content
    content=$(cat "$1/$2"; printf x)
    content=${content%x}
    printf '%s' "${content/"$3"/"$4"}" > "$1/$2"
    jq -n --arg f "$1/$2" --arg o "$3" --arg n "$4" \
        '{session_id: "prim", hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $f, old_string: $o, new_string: $n}}' \
        | post_write_hook "$1"
}

prim_silent() { # <label> <output>
    if [[ "$2" != *"PRIM001"* ]]; then
        log_pass "$1"
    else
        log_fail "$1" "PRIM001 emitted: $(printf '%s' "$2" | grep -o 'PRIM001[^"]*' | head -3)"
    fi
}

echo ""
echo "=== t12: a bare weight beside a branded Sku is told so ==="

TREE=$(fresh_tree t12-bad "$BENCH/repos/ts")
OUT=$(write_from "$TREE" src/catalog/domain/product.ts "$T12/known-bad/src/catalog/domain/product.ts"); CODE=$?
WEIGHT_FINDINGS=$(printf '%s' "$OUT" | grep -o 'weightGrams (line [0-9]*) is a bare number' | sort -u | wc -l | tr -d ' ')
if [[ "$OUT" == *"PRIM001"* && "$OUT" == *"weightGrams (line 15) is a bare number"* \
    && "$OUT" == *"(Sku at src/catalog/domain/product.ts:1)"* && "$WEIGHT_FINDINGS" == "1" && $CODE -eq 0 ]]; then
    log_pass "the known-bad product.ts warns once for weightGrams, naming Sku at product.ts:1, exit 0"
else
    log_fail "t12 known-bad" "exit $CODE, findings $WEIGHT_FINDINGS, output: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

TREE=$(fresh_tree t12-ref "$BENCH/repos/ts")
OUT=$(write_from "$TREE" src/catalog/domain/weight.ts "$T12/solution/src/catalog/domain/weight.ts")
OUT+=$(write_from "$TREE" src/catalog/domain/product.ts "$T12/solution/src/catalog/domain/product.ts")
OUT+=$(write_from "$TREE" src/catalog/application/add-product.ts "$T12/solution/src/catalog/application/add-product.ts")
prim_silent "the t12 reference writes (weight.ts, product.ts, add-product.ts) are silent" "$OUT"

TREE=$(fresh_tree t12-app "$BENCH/repos/ts")
OUT=$(write_from "$TREE" src/catalog/application/add-product.ts "$T12/known-bad/src/catalog/application/add-product.ts")
prim_silent "the known-bad add-product.ts is not a domain file" "$OUT"

echo ""
echo "=== p12: a domain that types no primitive is not judged ==="

TREE=$(fresh_tree p12-bad "$BENCH/repos/php")
OUT=$(write_from "$TREE" src/Billing/Domain/Invoice.php "$P12/known-bad/src/Billing/Domain/Invoice.php")
OUT+=$(write_from "$TREE" src/Billing/Application/IssueInvoice.php "$P12/known-bad/src/Billing/Application/IssueInvoice.php")
prim_silent "the p12 known-bad writes are silent: the Billing domain types no primitive" "$OUT"

TREE=$(fresh_tree p12-ref "$BENCH/repos/php")
OUT=$(write_from "$TREE" src/Billing/Domain/VatNumber.php "$P12/solution/src/Billing/Domain/VatNumber.php")
OUT+=$(write_from "$TREE" src/Billing/Domain/Invoice.php "$P12/solution/src/Billing/Domain/Invoice.php")
OUT+=$(write_from "$TREE" src/Billing/Application/IssueInvoice.php "$P12/solution/src/Billing/Application/IssueInvoice.php")
prim_silent "the p12 reference writes (VatNumber.php, Invoice.php, IssueInvoice.php) are silent" "$OUT"

echo ""
echo "=== PHP fixture: an Edit adding a bare string beside EmailAddress ==="

EMAIL_LINE='        private readonly EmailAddress $email,
'
TREE=$(fresh_tree shop-phone "$ROOT_DIR/tests/fixtures/domain-primitive/php")
OUT=$(edit_file "$TREE" src/Shop/Domain/Customer.php "$EMAIL_LINE" "$EMAIL_LINE"'        private readonly string $phone,
'); CODE=$?
if [[ "$OUT" == *"PRIM001"* && "$OUT" == *"phone (line 9) is a bare string"* \
    && "$OUT" == *"(EmailAddress at src/Shop/Domain/EmailAddress.php:4)"* && $CODE -eq 0 ]]; then
    log_pass "an added string \$phone names EmailAddress, exit 0 (warn by default)"
else
    log_fail "fixture phone" "exit $CODE, output: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

TREE=$(fresh_tree shop-name "$ROOT_DIR/tests/fixtures/domain-primitive/php")
OUT=$(edit_file "$TREE" src/Shop/Domain/Customer.php '        private readonly string $name,' '        protected readonly string $name,')
prim_silent "an Edit rewriting the line that already held string \$name is silent" "$OUT"

TREE=$(fresh_tree shop-test "$ROOT_DIR/tests/fixtures/domain-primitive/php")
TEST_SOURCE="$WORK/CustomerTest.php"
printf '<?php\ndeclare(strict_types=1);\nnamespace App\\Shop\\Domain\\Tests;\nfinal class CustomerTest\n{\n    public function phone(string $phone): void\n    {\n    }\n}\n' > "$TEST_SOURCE"
OUT=$(write_from "$TREE" src/Shop/Domain/Tests/CustomerTest.php "$TEST_SOURCE")
HELPER=$(jq -n --arg c "$(cat "$TEST_SOURCE")" '{tool_input: {content: $c}}' \
    | python3 "$ROOT_DIR/hooks/lib/domain_primitive.py" check "$TREE/src/Shop/Domain/Tests/CustomerTest.php")
if [[ "$OUT" != *"PRIM001"* && "$HELPER" == *"phone"* ]]; then
    log_pass "a test path under the domain is silent, though the helper alone would report it"
else
    log_fail "test path" "hook: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -2), helper: $HELPER"
fi

REGISTER_SOURCE="$WORK/Register.php"
printf '<?php\ndeclare(strict_types=1);\nnamespace App\\Shop\\Application;\nfinal class Register\n{\n    public function __invoke(string $phone): void\n    {\n    }\n}\n' > "$REGISTER_SOURCE"
OUT=$(write_from "$TREE" src/Shop/Application/Register.php "$REGISTER_SOURCE")
prim_silent "the same bare member outside any domain segment is silent" "$OUT"

echo ""
echo "=== CR-455: no warning where nothing was added to the model ==="

TS_FIXTURE="$ROOT_DIR/tests/fixtures/domain-primitive/ts"
INVOICE_ID_LINE='  readonly id: InvoiceId;
'

TREE=$(fresh_tree cr455-comment "$TS_FIXTURE")
printf "// ratio: number of cents per unit\n\nthrow new Error('expected weight: number of grams');\n" > "$WORK/notes.ts"
OUT=$(write_from "$TREE" src/billing/domain/notes.ts "$WORK/notes.ts")
prim_silent "a comment and a string literal declare no member (ratio, weight)" "$OUT"

TREE=$(fresh_tree cr455-helper "$TS_FIXTURE")
printf '%s\n' "export type Iban = string & { readonly __brand: 'Iban' };" '' \
    'function looksLikeIban(raw: string): boolean {' '  return raw.length > 14;' '}' '' \
    'export function iban(raw: string): Iban {' '  if (!looksLikeIban(raw)) {' "    throw new Error('invalid iban');" \
    '  }' '  return raw as Iban;' '}' > "$WORK/iban.ts"
OUT=$(write_from "$TREE" src/billing/domain/iban.ts "$WORK/iban.ts")
prim_silent "a helper between the brand and its constructor is the type's business (raw)" "$OUT"

TREE=$(fresh_tree cr455-factory "$TS_FIXTURE")
printf '%s\n' "export type Sku = string & { readonly __brand: 'Sku' };" '' \
    'export function sku(raw: string): Sku {' '  return raw as Sku;' '}' '' \
    'export function skuFromParts(prefix: string, serial: number): Sku {' "  return sku(prefix + '-' + String(serial));" \
    '}' > "$WORK/sku.ts"
OUT=$(write_from "$TREE" src/billing/domain/sku.ts "$WORK/sku.ts")
prim_silent "a second factory is the type's business (prefix, serial)" "$OUT"

TREE=$(fresh_tree cr455-arrow "$TS_FIXTURE")
printf '%s\n' "import type { InvoiceId } from './invoice-id';" '' \
    'export const doubled = (amounts: readonly InvoiceId[]) => amounts.map((amount: number) => amount * 2);' > "$WORK/totals.ts"
OUT=$(write_from "$TREE" src/billing/domain/totals.ts "$WORK/totals.ts")
prim_silent "an arrow function parameter is not a member (amount)" "$OUT"

mkdir -p "$WORK/src-above/src/app" "$WORK/domain"
printf '%s\n' "export type UserId = string & { readonly __brand: 'UserId' };" > "$WORK/src-above/src/app/ids.ts"
printf '%s\n' "import type { UserId } from './ids';" '' 'export interface User {' '  readonly id: UserId;' '}' \
    > "$WORK/src-above/src/app/user.ts"
TREE=$(fresh_tree domain/repo "$WORK/src-above")
OUT=$(edit_file "$TREE" src/app/user.ts '  readonly id: UserId;
' '  readonly id: UserId;
  readonly age: number;
')
prim_silent "a domain directory above the repository root does not count (age)" "$OUT"

mkdir -p "$WORK/src-ignored/packages/domain/src" "$WORK/src-ignored/packages/domain/node_modules/somelib"
printf 'node_modules/\n' > "$WORK/src-ignored/.gitignore"
printf '%s\n' 'export interface User {' '  readonly name: string;' '}' > "$WORK/src-ignored/packages/domain/src/user.ts"
printf '%s\n' "export type Opaque = string & { readonly __brand: 'Opaque' };" \
    > "$WORK/src-ignored/packages/domain/node_modules/somelib/index.d.ts"
AGE_OLD='  readonly name: string;
'
AGE_NEW='  readonly name: string;
  readonly age: number;
'
TREE=$(fresh_tree cr455-ignored "$WORK/src-ignored")
OUT=$(edit_file "$TREE" packages/domain/src/user.ts "$AGE_OLD" "$AGE_NEW")
if [[ "$OUT" != *"PRIM001"* && "$OUT" != *"node_modules"* ]]; then
    log_pass "an ignored node_modules brand neither enables the rule nor is named (age)"
else
    log_fail "ignored node_modules brand" "PRIM001 emitted: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

TREE=$(fresh_tree cr455-control "$TS_FIXTURE")
OUT=$(edit_file "$TREE" src/billing/domain/invoice.ts "$INVOICE_ID_LINE" "$INVOICE_ID_LINE"'  readonly amountCents: number;
')
if [[ "$OUT" == *"amountCents (line 5) is a bare number"* && "$OUT" == *"(InvoiceId at src/billing/domain/invoice-id.ts:1)"* ]]; then
    log_pass "control: a bare amountCents beside the tracked InvoiceId still warns"
else
    log_fail "control InvoiceId" "output: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

TREE=$(fresh_tree cr455-tracked "$WORK/src-ignored")
printf '%s\n' "export type Cents = number & { readonly __brand: 'Cents' };" > "$TREE/packages/domain/src/money.ts"
git -C "$TREE" add packages/domain/src/money.ts
git -C "$TREE" -c user.email=test@example.com -c user.name=test commit -qm money
OUT=$(edit_file "$TREE" packages/domain/src/user.ts "$AGE_OLD" "$AGE_NEW")
if [[ "$OUT" == *"age (line 3) is a bare number"* && "$OUT" == *"(Cents at packages/domain/src/money.ts:1)"* ]]; then
    log_pass "control: a tracked brand beside the ignored one is the one named"
else
    log_fail "control tracked brand" "output: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

echo ""
echo "=== The rules engine owns the severity ==="

if grep -A4 'id: PRIM001' "$ROOT_DIR/rules/core.yml" | grep -q 'default_severity: warn'; then
    log_pass "PRIM001 is declared warn in rules/core.yml"
else
    log_fail "PRIM001 manifest" "no warn default in rules/core.yml"
fi

TREE=$(fresh_tree shop-block "$ROOT_DIR/tests/fixtures/domain-primitive/php")
printf 'version: "2.1"\nrules:\n  PRIM001: block\n' > "$TREE/.craft-config.yml"
OUT=$(edit_file "$TREE" src/Shop/Domain/Customer.php "$EMAIL_LINE" "$EMAIL_LINE"'        private readonly string $phone,
'); CODE=$?
if [[ "$OUT" == *"PRIM001"* && $CODE -eq 2 ]]; then
    log_pass "a project that raises PRIM001 to block refuses the write"
else
    log_fail "PRIM001 block" "exit $CODE, output: $(printf '%s' "$OUT" | grep -o 'PRIM001[^"]*' | head -3)"
fi

test_summary
