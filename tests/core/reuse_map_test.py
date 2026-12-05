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
    found = subprocess.run(arguments + ['--', str(FIXTURES / fixture)], capture_output=True, text=True)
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

    def test_grep_matches_the_lines_python_extracts(self) -> None:
        cases = [
            ('php', 'php/free-functions.php'),
            ('php', 'php/not-free-functions.php'),
            ('typescript', 'typescript/functions.ts'),
            ('bash', 'bash/functions.sh'),
        ]
        for language, fixture in cases:
            with self.subTest(fixture=fixture):
                text = (FIXTURES / fixture).read_text()
                patterns = lang_registry_read.symbol_patterns(language)
                python_lines = [line for line, _ in reuse_map.declared_names(text, patterns)]
                self.assertEqual(grep_lines(language, fixture), python_lines)

    def test_a_language_without_patterns_declares_none(self) -> None:
        self.assertEqual(lang_registry_read.symbol_patterns('python'), [])


class NormalizationTest(unittest.TestCase):
    def test_case_and_separators_are_ignored(self) -> None:
        for name in ('format_money', 'formatMoney', 'FormatMoney', 'format-money'):
            with self.subTest(name=name):
                self.assertEqual(reuse_map.normalize(name), 'formatmoney')

    def test_a_longer_name_stays_distinct(self) -> None:
        self.assertNotEqual(reuse_map.normalize('formatMoneyRounded'), 'formatmoney')


if __name__ == '__main__':
    unittest.main()
