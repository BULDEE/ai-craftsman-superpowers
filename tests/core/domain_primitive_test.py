from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'hooks/lib'))
import lang_registry_read
import domain_primitive
from brace_scanner import line_of

BENCHMARK = ROOT / 'benchmarks/outcome'
TS_DOMAIN = BENCHMARK / 'repos/ts/src/catalog/domain'
PHP_SOURCE = BENCHMARK / 'repos/php/src'
T12 = BENCHMARK / 'tasks/t12-product-weight'
P12 = BENCHMARK / 'tasks/p12-vat-number'


def patterns(language: str, capability: str) -> list:
    return lang_registry_read.values(language, capability)


def types_in(language: str, path: Path) -> list:
    """(name, first line, last line) per type the file declares."""
    text = path.read_text()
    found = domain_primitive.declared_types(text, patterns(language, 'domain_type_patterns'))
    return [(name, line_of(text, start), line_of(text, end - 1)) for name, start, end in found]


def types_of(language: str, text: str) -> list:
    found = domain_primitive.declared_types(text, patterns(language, 'domain_type_patterns'))
    return [(name, line_of(text, start), line_of(text, end - 1)) for name, start, end in found]


def members_in(language: str, text: str) -> list:
    """(line, member, scalar) per bare scalar member the text declares."""
    found = domain_primitive.scalar_members(text, patterns(language, 'scalar_member_patterns'))
    return [(line, member, scalar) for line, member, scalar, _ in found]


class DomainTypePatternsTest(unittest.TestCase):
    def test_typescript_brand_and_its_smart_constructor_are_one_type(self) -> None:
        self.assertEqual(types_in('typescript', TS_DOMAIN / 'product.ts'), [('Sku', 1, 8)])

    def test_typescript_reference_weight_is_a_type(self) -> None:
        self.assertEqual(
            [name for name, _, _ in types_in('typescript', T12 / 'solution/src/catalog/domain/weight.ts')],
            ['WeightGrams'],
        )

    def test_php_single_primitive_value_object_is_a_type(self) -> None:
        self.assertEqual(
            [name for name, _, _ in types_in('php', P12 / 'solution/src/Billing/Domain/VatNumber.php')],
            ['VatNumber'],
        )

    def test_typescript_helper_before_the_constructor_is_inside_the_type(self) -> None:
        text = (
            "export type Iban = string & { readonly __brand: 'Iban' };\n"
            '\n'
            'function looksLikeIban(raw: string): boolean {\n'
            '  return raw.length > 14;\n'
            '}\n'
            '\n'
            'export function iban(raw: string): Iban {\n'
            '  return raw as Iban;\n'
            '}\n'
        )
        self.assertEqual(types_of('typescript', text), [('Iban', 1, 9)])

    def test_typescript_second_factory_ends_the_type(self) -> None:
        text = (
            "export type Sku = string & { readonly __brand: 'Sku' };\n"
            '\n'
            'export function sku(raw: string): Sku {\n'
            '  return raw as Sku;\n'
            '}\n'
            '\n'
            'export function skuFromParts(prefix: string, serial: number): Sku {\n'
            '  return sku(`${prefix}-${serial}`);\n'
            '}\n'
        )
        self.assertEqual(types_of('typescript', text), [('Sku', 1, 9)])

    def test_entities_repositories_and_ports_are_not_types(self) -> None:
        self.assertEqual(types_in('typescript', TS_DOMAIN / 'product-repository.ts'), [])
        for relative in (
            'Billing/Domain/Invoice.php',
            'Billing/Domain/InvoiceLine.php',
            'Billing/Domain/InvoiceRepository.php',
            'Shared/Domain/Clock.php',
        ):
            self.assertEqual(types_in('php', PHP_SOURCE / relative), [], relative)
        self.assertEqual(types_in('php', P12 / 'known-bad/src/Billing/Domain/Invoice.php'), [])


class ScalarMemberPatternsTest(unittest.TestCase):
    def test_typescript_property_and_parameter_are_found(self) -> None:
        text = (T12 / 'known-bad/src/catalog/domain/product.ts').read_text()
        weight = [(line, scalar) for line, member, scalar in members_in('typescript', text) if member == 'weightGrams']
        self.assertEqual(weight, [(15, 'number'), (18, 'number')])

    def test_php_promoted_property_and_parameter_are_found(self) -> None:
        text = (P12 / 'known-bad/src/Billing/Domain/Invoice.php').read_text()
        vat = [(line, scalar) for line, member, scalar in members_in('php', text) if member == 'vatNumber']
        self.assertEqual(vat, [(11, 'string'), (15, 'string')])

    def test_typescript_return_types_locals_arrays_unions_and_brands_are_not_members(self) -> None:
        for line in (
            'export function id(): string {',
            'export function total(lines: Line[]): number {',
            '  let total: number = 0;',
            '  const n: number = 1;',
            '  var legacy: string = "";',
            '  readonly ids: number[];',
            '  readonly label: string | null;',
            '  readonly tags: Array<string>;',
            "export type Sku = string & { readonly __brand: 'Sku' };",
        ):
            self.assertEqual(members_in('typescript', line), [], line)

    def test_arrow_function_parameters_are_not_members(self) -> None:
        for language, line in (
            ('typescript', 'export const doubled = (amounts: readonly Cents[]) => amounts.map((amount: number) => amount * 2);'),
            ('typescript', 'const twice = (amount: number): number => amount * 2;'),
            ('php', '        $doubled = array_map(fn(int $amount) => $amount * 2, $amounts);'),
            ('php', '        $doubled = array_map(fn(int $amount): int => $amount * 2, $amounts);'),
        ):
            self.assertEqual(members_in(language, line), [], line)

    def test_a_named_function_holding_an_arrow_keeps_its_parameter(self) -> None:
        text = 'export function total(amount: number): number { return items.map((x) => x); }'
        self.assertIn('amount', [member for _, member, _ in members_in('typescript', text)])
        text = '    public function total(int $amount): int { return array_sum(array_map(fn($x) => $x, [])); }'
        self.assertIn('amount', [member for _, member, _ in members_in('php', text)])

    def test_php_return_types_are_not_members(self) -> None:
        for line in ('    public function id(): string', '    public function total(): int'):
            self.assertEqual(members_in('php', line), [], line)


class NewMemberNamesTest(unittest.TestCase):
    def names(self, tool_input: dict, committed: str = '') -> set:
        return domain_primitive.new_member_names(tool_input, committed, 'typescript')

    def test_an_edit_adds_what_its_old_string_did_not_hold(self) -> None:
        tool_input = {
            'old_string': '  readonly name: string;\n',
            'new_string': '  readonly name: string;\n  readonly weightGrams: number;\n',
        }
        self.assertEqual(self.names(tool_input), {'weightGrams'})

    def test_a_multi_edit_compares_each_edit_with_its_own_old_string(self) -> None:
        tool_input = {'edits': [
            {'old_string': '  readonly stock: number;\n', 'new_string': '  readonly name: string;\n'},
            {'old_string': '}\n', 'new_string': '  readonly stock: number;\n  readonly color: string;\n}\n'},
        ]}
        self.assertEqual(self.names(tool_input), {'name', 'stock', 'color'})

    def test_a_write_adds_what_head_did_not_hold(self) -> None:
        committed = 'interface P {\n  readonly name: string;\n}\n'
        content = 'interface P {\n  readonly name: string;\n  readonly weightGrams: number;\n}\n'
        self.assertEqual(self.names({'content': content}, committed), {'weightGrams'})

    def test_a_write_with_no_head_version_adds_every_member(self) -> None:
        content = 'interface P {\n  readonly name: string;\n  readonly weightGrams: number;\n}\n'
        self.assertEqual(self.names({'content': content}), {'name', 'weightGrams'})

    def test_a_payload_with_no_text_adds_nothing(self) -> None:
        self.assertEqual(self.names({'file_path': 'src/domain/p.ts'}, 'readonly name: string;\n'), set())

    def test_a_comment_or_a_string_adds_no_member(self) -> None:
        content = "// ratio: number of cents per unit\n\nthrow new Error('expected weight: number of grams');\n"
        self.assertEqual(self.names({'content': content}), set())


class FindingsTest(unittest.TestCase):
    def test_a_member_inside_a_type_span_is_not_reported_and_the_same_outside_is(self) -> None:
        text = (T12 / 'solution/src/catalog/domain/weight.ts').read_text()
        text += '\nexport interface Parcel {\n  readonly value: number;\n}\n'
        found = domain_primitive.findings(text, {'value'}, 'typescript')
        self.assertEqual(found, [(11, 'value', 'number')])

    def test_one_finding_per_member_at_its_first_line(self) -> None:
        text = (T12 / 'known-bad/src/catalog/domain/product.ts').read_text()
        found = domain_primitive.findings(text, {'weightGrams'}, 'typescript')
        self.assertEqual(found, [(15, 'weightGrams', 'number')])


    def test_a_comment_or_a_string_in_typescript_is_no_finding(self) -> None:
        text = "// ratio: number of cents per unit\n\nthrow new Error('expected weight: number of grams');\n"
        self.assertEqual(domain_primitive.findings(text, {'ratio', 'weight'}, 'typescript'), [])

    def test_a_comment_or_a_string_in_php_is_no_finding(self) -> None:
        text = (
            '<?php\n'
            '    // keep(string $phone) for later\n'
            "    $x = 'call(string $phone)';\n"
            '/* fn(int $n) */\n'
        )
        self.assertEqual(domain_primitive.findings(text, {'phone', 'n'}, 'php'), [])

    def test_a_generic_closing_bracket_keeps_the_next_member(self) -> None:
        text = 'export interface P {\n  readonly tags: Array<string>;\n  readonly weightGrams: number;\n}\n'
        found = domain_primitive.findings(text, {'weightGrams'}, 'typescript')
        self.assertEqual(found, [(3, 'weightGrams', 'number')])


class DomainDirectoryTest(unittest.TestCase):
    def test_the_last_domain_segment_bounds_the_domain(self) -> None:
        self.assertEqual(
            domain_primitive.domain_directory('src/catalog/domain/product.ts'), 'src/catalog/domain',
        )
        self.assertEqual(
            domain_primitive.domain_directory('src/Billing/Domain/Model/Invoice.php'), 'src/Billing/Domain',
        )
        self.assertEqual(
            domain_primitive.domain_directory('domain/sub/DOMAIN/x.ts'), 'domain/sub/DOMAIN',
        )

    def test_a_path_with_no_domain_segment_has_no_domain(self) -> None:
        self.assertEqual(domain_primitive.domain_directory('src/app/user.ts'), '')
        self.assertEqual(domain_primitive.domain_directory('src/domain.ts'), '')


BRAND = "export type {0} = string & {{ readonly __brand: '{0}' }};\n"


def git(root: str, *arguments: str) -> None:
    subprocess.run(['git', '-C', root] + list(arguments), check=True, capture_output=True)


class TrackedFilesTest(unittest.TestCase):
    def setUp(self) -> None:
        self.root = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(subprocess.run, ['rm', '-rf', self.root], check=False)
        os.makedirs(os.path.join(self.root, 'x/domain/ignored'))
        git(self.root, 'init', '-q')
        self.write('.gitignore', 'ignored/\n')
        self.write('x/domain/ignored/a.ts', BRAND.format('Opaque'))

    def write(self, relative: str, text: str) -> None:
        with open(os.path.join(self.root, relative), 'w', encoding='utf-8') as handle:
            handle.write(text)

    def test_only_a_tracked_file_names_the_domain_type(self) -> None:
        self.write('x/domain/b.ts', BRAND.format('Tracked'))
        git(self.root, 'add', '.gitignore', 'x/domain/b.ts')
        self.assertEqual(
            domain_primitive.first_domain_type(self.root, 'x/domain', 'typescript'), ('Tracked', 'x/domain/b.ts', 1),
        )

    def test_an_ignored_brand_alone_gives_no_domain_type(self) -> None:
        self.write('x/domain/b.ts', 'export interface B {}\n')
        git(self.root, 'add', '.gitignore', 'x/domain/b.ts')
        self.assertEqual(domain_primitive.first_domain_type(self.root, 'x/domain', 'typescript'), ())


if __name__ == '__main__':
    unittest.main()
