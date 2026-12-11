from pathlib import Path
import sys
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

    def test_php_return_types_are_not_members(self) -> None:
        for line in ('    public function id(): string', '    public function total(): int'):
            self.assertEqual(members_in('php', line), [], line)


class NewMemberNamesTest(unittest.TestCase):
    def names(self, tool_input: dict, committed: str = '') -> set:
        return domain_primitive.new_member_names(
            tool_input, committed, patterns('typescript', 'scalar_member_patterns'),
        )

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


class DomainDirectoryTest(unittest.TestCase):
    def test_the_last_domain_segment_bounds_the_domain(self) -> None:
        self.assertEqual(
            domain_primitive.domain_directory('/r/src/catalog/domain/product.ts'), '/r/src/catalog/domain',
        )
        self.assertEqual(
            domain_primitive.domain_directory('/r/src/Billing/Domain/Model/Invoice.php'), '/r/src/Billing/Domain',
        )
        self.assertEqual(
            domain_primitive.domain_directory('/r/domain/sub/DOMAIN/x.ts'), '/r/domain/sub/DOMAIN',
        )

    def test_a_path_with_no_domain_segment_has_no_domain(self) -> None:
        self.assertEqual(domain_primitive.domain_directory('/r/src/catalog/application/add.ts'), '')
        self.assertEqual(domain_primitive.domain_directory('/r/src/domain.ts'), '')


if __name__ == '__main__':
    unittest.main()
