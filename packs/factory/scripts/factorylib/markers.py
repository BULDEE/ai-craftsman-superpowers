"""A pack's marker, read with the meaning its manifest states: POSIX ERE.

The hooks feed `empty_run_markers` to `grep -E`, and the gate compiles them
with Python `re`, which reads `[[:space:]]` as a set of literal characters. The
two readers then disagree on what an empty run looks like, and the gate grants
the evidence the hooks refuse. This reader translates what POSIX and Python
spell differently, inside a bracket expression only: outside one a marker is
copied unchanged, so the `\\b` and `\\s` of `test_skip_markers` keep their
Python meaning.

A marker it cannot translate faithfully is refused with its reason, never
dropped and never read approximately: the gate fails on it and says why.
"""
from __future__ import annotations

import re
import warnings

# The C-locale content of the twelve POSIX character classes, spelled for a
# Python character set.
CLASSES = {
    'alnum': '0-9A-Za-z', 'alpha': 'A-Za-z', 'blank': ' \\t', 'cntrl': '\\x00-\\x1f\\x7f',
    'digit': '0-9', 'graph': '!-~', 'lower': 'a-z', 'print': ' -~', 'punct': '!-/:-@\\[-`{-~',
    'space': ' \\t\\n\\r\\f\\v', 'upper': 'A-Z', 'xdigit': '0-9A-Fa-f',
}


class UnreadableMarker(ValueError):
    """A marker the gate cannot read with the meaning its pack declares."""


def compile_marker(expression: str) -> re.Pattern:
    """The marker as a Python pattern that matches what `grep -E` matches."""
    translated = _translate(expression)
    with warnings.catch_warnings():
        warnings.simplefilter('error')
        try:
            return re.compile(translated)
        except (re.error, Warning) as error:
            raise UnreadableMarker(f'Python cannot read it as grep -E does: {error}') from error


def _translate(expression: str) -> str:
    parts, index = [], 0
    while index < len(expression):
        if expression[index] == '[':
            part, index = _bracket(expression, index + 1)
        else:
            step = 2 if expression[index] == '\\' else 1
            part, index = expression[index:index + step], index + step
        parts.append(part)
    return ''.join(parts)


def _bracket(expression: str, index: int) -> tuple[str, int]:
    """The bracket expression opened right before `index`, and where it ends."""
    parts = ['[']
    if expression.startswith('^', index):
        parts, index = ['[^'], index + 1
    if expression.startswith(']', index):
        parts, index = [*parts, '\\]'], index + 1
    while index < len(expression):
        if expression[index] == ']':
            return ''.join(parts) + ']', index + 1
        part, index = _bracket_item(expression, index)
        parts.append(part)
    raise UnreadableMarker('unterminated bracket expression')


def _bracket_item(expression: str, index: int) -> tuple[str, int]:
    if expression[index] == '\\':
        raise UnreadableMarker('a backslash inside a bracket expression is a literal for grep -E and an escape for Python')
    if expression.startswith(('[=', '[.'), index):
        raise UnreadableMarker('an equivalence class or a collating symbol has no Python equivalent')
    if expression.startswith('[:', index):
        return _named_class(expression, index + 2)
    if expression[index] == '[':
        return '\\[', index + 1
    return expression[index], index + 1


def _named_class(expression: str, index: int) -> tuple[str, int]:
    end = expression.find(':]', index)
    if end < 0:
        raise UnreadableMarker('unterminated character class')
    name = expression[index:end]
    if name not in CLASSES:
        raise UnreadableMarker(f'[:{name}:] is not one of the twelve POSIX character classes')
    return CLASSES[name], end + 2
