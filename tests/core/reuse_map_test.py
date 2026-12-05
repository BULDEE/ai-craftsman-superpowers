from pathlib import Path
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'hooks/lib'))
import lang_registry_read
import reuse_map

FIXTURES = ROOT / 'tests/fixtures/reuse-map'


def extracted_names(language: str, fixture: str) -> list:
    text = (FIXTURES / fixture).read_text()
    patterns = lang_registry_read.symbol_patterns(language)
    return [name for _, name in reuse_map.declared_names(text, patterns)]


def grep_lines(language: str, fixture: str) -> list:
    arguments = ['grep', '-nE']
    for pattern in lang_registry_read.symbol_patterns(language):
        arguments += ['-e', pattern.replace('\\t', '\t')]
    found = subprocess.run(
        arguments + ['--', str(FIXTURES / fixture)], capture_output=True, text=True, stdin=subprocess.DEVNULL,
    )
    return [int(line.split(':', 1)[0]) for line in found.stdout.splitlines()]


class SymbolPatternsTest(unittest.TestCase):
    def test_php_free_functions_are_extracted(self) -> None:
        self.assertEqual(
            extracted_names('php', 'php/free-functions.php'),
            ['format_money', 'registry', 'spaced_name', 'Upper_Keyword', 'multi_line', 'guarded', 'in_block'],
        )

    def test_php_methods_closures_and_comments_are_not_extracted(self) -> None:
        self.assertEqual(extracted_names('php', 'php/not-free-functions.php'), [])

    def test_typescript_top_level_functions_are_extracted(self) -> None:
        self.assertEqual(
            extracted_names('typescript', 'typescript/functions.ts'),
            ['addProduct', 'localHelper', 'main', 'fetchAll', 'load', 'ids', 'formatMoney', 'toCents', 'lower'],
        )

    def test_bash_functions_are_extracted_in_every_form(self) -> None:
        self.assertEqual(
            extracted_names('bash', 'bash/functions.sh'),
            ['plain', 'spaced', 'keyword', 'keyword_parens', 'keyword_spaced', 'nested', 'my-helper', 'lib::func'],
        )

    def test_python_module_level_functions_are_extracted_and_methods_are_not(self) -> None:
        self.assertEqual(
            extracted_names('python', 'python/functions.py'),
            ['format_money', 'fetch_all', 'spaced_async', 'tabbed'],
        )

    def test_go_functions_are_extracted_and_methods_with_a_receiver_are_not(self) -> None:
        self.assertEqual(
            extracted_names('go', 'go/functions.go'),
            ['FormatMoney', 'toCents', 'Map', 'tabbed'],
        )

    def test_rust_free_functions_are_extracted_and_impl_or_trait_fns_are_not(self) -> None:
        self.assertEqual(
            extracted_names('rust', 'rust/functions.rs'),
            [
                'format_money', 'to_cents', 'crate_only', 'scoped', 'constant',
                'fetch_all', 'raw', 'exported', 'default_abi', 'both', 'generic',
            ],
        )

    def test_grep_matches_the_lines_python_extracts(self) -> None:
        cases = [
            ('php', 'php/free-functions.php'),
            ('php', 'php/not-free-functions.php'),
            ('typescript', 'typescript/functions.ts'),
            ('bash', 'bash/functions.sh'),
            ('python', 'python/functions.py'),
            ('go', 'go/functions.go'),
            ('rust', 'rust/functions.rs'),
        ]
        for language, fixture in cases:
            with self.subTest(fixture=fixture):
                text = (FIXTURES / fixture).read_text()
                patterns = lang_registry_read.symbol_patterns(language)
                python_lines = [line for line, _ in reuse_map.declared_names(text, patterns)]
                self.assertEqual(grep_lines(language, fixture), python_lines)

    def test_a_language_without_patterns_declares_none(self) -> None:
        self.assertEqual(lang_registry_read.symbol_patterns('javascript'), [])


def conventional_in(language: str, name: str) -> bool:
    return reuse_map.is_conventional(name, reuse_map.conventional(language))


class ConventionalNamesTest(unittest.TestCase):
    def test_the_mapped_languages_with_a_runtime_convention_declare_names(self) -> None:
        for language in ('go', 'rust', 'python', 'bash'):
            with self.subTest(language=language):
                self.assertNotEqual(lang_registry_read.conventional_names(language), [])

    def test_the_languages_without_one_declare_none(self) -> None:
        for language in ('typescript', 'php', 'javascript'):
            with self.subTest(language=language):
                self.assertEqual(lang_registry_read.conventional_names(language), [])

    def test_go_entry_points_and_the_go_test_family_are_conventional(self) -> None:
        for name in ('main', 'init', 'Test', 'TestParse', 'TestMain', 'Benchmark_x', 'ExampleLedger_Save', 'FuzzParse'):
            with self.subTest(name=name):
                self.assertTrue(conventional_in('go', name))

    def test_go_names_outside_the_family_are_not(self) -> None:
        for name in ('Testdata', 'Tests', 'mainly', 'initialize', 'ParseAmount'):
            with self.subTest(name=name):
                self.assertFalse(conventional_in('go', name))

    def test_python_main_and_test_functions_are_conventional(self) -> None:
        self.assertEqual(
            [conventional_in('python', name) for name in ('main', 'test_slug', 'testing', 'slugify_title')],
            [True, True, False, False],
        )

    def test_rust_and_bash_main_is_conventional_and_a_helper_is_not(self) -> None:
        self.assertEqual(
            [conventional_in('rust', 'main'), conventional_in('rust', 'main_loop')],
            [True, False],
        )
        self.assertEqual(
            [conventional_in('bash', 'main'), conventional_in('bash', 'helper')],
            [True, False],
        )


class NormalizationTest(unittest.TestCase):
    def test_case_and_separators_are_ignored(self) -> None:
        for name in ('format_money', 'formatMoney', 'FormatMoney', 'format-money'):
            with self.subTest(name=name):
                self.assertEqual(reuse_map.normalize(name), 'formatmoney')

    def test_a_longer_name_stays_distinct(self) -> None:
        self.assertNotEqual(reuse_map.normalize('formatMoneyRounded'), 'formatmoney')


if __name__ == '__main__':
    unittest.main()
