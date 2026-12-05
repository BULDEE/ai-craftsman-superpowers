#!/usr/bin/env python3
# =============================================================================
# Structural metrics for C-like sources (PHP, TypeScript/TSX, JS/JSX).
#
# NOT a replacement for SonarQube / PHPStan / ESLint complexity rules. This is
# the ZERO-DEPENDENCY, REAL-TIME FALLBACK: it runs on every Write/Edit in the AI
# loop, in milliseconds, with no tool installed, and is language-agnostic so a
# new pack inherits structural signals for free. When a project runs a real
# analysis tool, that tool is the source of truth for its axis: relax the
# overlapping rule via the rules engine (e.g. `GOD001: off` at project level)
# and let `/craftsman:legacy audit --from <report>` ingest the tool's output.
# See knowledge/tooling-integration.md for the full boundary.
#
# Emits one "RULE|message" line per finding on stdout. The bash wrapper
# (structural.sh) routes each through add_violation, so severity is decided by
# the rules engine (warn-first rollout; see rules-engine.sh).
#
# Rules:
#   NEST001  control-flow nesting depth >= NEST_MAX inside a method (if/if/if)
#   LOC001   method body longer than LOC_MAX lines
#   GOD001   class longer than CLASS_LOC_MAX lines (god-class signal)
#   PARAM001 non-constructor function with more than PARAM_MAX parameters
#
# The brace walk and the source reader are hooks/lib/brace_scanner.py's, shared
# with Go and Rust: this module supplies the php-like and c-like profiles.
# Brace/paren counting is done on a cleaned copy where string literals and
# comments are blanked (newlines preserved) so they never skew the depth.
# Object/array literals are NOT counted as control nesting: only braces whose
# header carries a control keyword count toward NEST001, which keeps the signal
# focused on real if/for/while pyramids rather than data structures.
#
# Conservative thresholds on purpose: this ships as advisory (warn) first to
# measure real noise before any escalation to block. Tune the constants below.
#
# The scanner functions stay single, sequential state machines on purpose:
# splitting them would scatter the brace/string state and hurt readability.
# craftsman-ignore: PY002 (debt: the scanner is one long state machine, until: it is split per state)
# =============================================================================
import functools
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from brace_scanner import MAX_SOURCE_BYTES, Profile, read_source, split_params, walk_braces  # noqa: E402,F401

NEST_MAX = 3          # 3 nested control blocks = the "if if if" smell
LOC_MAX = 50          # method body lines (blank/comment lines already blanked)
CLASS_LOC_MAX = 300   # class span in lines
PARAM_MAX = 3         # global rule: max 3 params (constructors are exempt)

CONTROL_HEAD_RE = re.compile(r'\b(if|for|foreach|while|switch|catch)\b\s*\(|\b(else|do|try|finally)\b')
FUNC_PHP_RE = re.compile(r'\bfunction\b\s*&?\s*(\w+)?\s*\(')
FUNC_TS_NAMED_RE = re.compile(r'\bfunction\b\s*\*?\s*(\w+)?\s*\(')
ARROW_RE = re.compile(r'=>\s*$')
CLASS_RE = re.compile(r'\b(class|trait)\s+(\w+)')
# The walk tests the function head before the container head (Rust's
# `fn f() -> impl Trait {` needs that order), so a header naming a class is
# kept out of the function heads here: the class wins, as it always has.
NOT_A_CLASS = r'(?s)^(?!.*\b(?:class|trait)\s+\w).*?'
PHP_FUNCTION_RE = re.compile(NOT_A_CLASS + FUNC_PHP_RE.pattern)
C_FUNCTION_RE = re.compile(NOT_A_CLASS + '(?:' + FUNC_TS_NAMED_RE.pattern + '|' + ARROW_RE.pattern + ')')
CONSTRUCTORS = frozenset(('__construct', 'constructor'))


def _regex_can_start(out):
    """Distinguish the common expression-prefix regex from division."""
    for previous in reversed(out):
        if previous.isspace():
            continue
        if previous in '=([{,:;!?|&+-*%^~<>':
            return True
        tail = ''.join(out[-12:])
        return bool(re.search(r'\b(return|case|throw|delete|typeof|void)\s*$', tail))
    return True


class _Cleaner:
    """Blanks literals and comments, one state per method.

    The states are None (code), 'line', 'block', 'regex', a quote character, and
    '`' (the raw part of a template literal). Each backtick frame keeps its
    ${...} brace depth, so a nested template inside an expression is read as code
    and its braces are counted.
    """

    def __init__(self, source):
        self.source = source
        self.length = len(source)
        self.out = []
        self.cursor = 0
        self.state = None
        self.templates = []
        self.regex_class = False

    def run(self):
        steps = {None: self._code, 'line': self._line, 'block': self._block, 'regex': self._regex}
        while self.cursor < self.length:
            char = self.source[self.cursor]
            peek = self.source[self.cursor + 1] if self.cursor + 1 < self.length else ''
            steps.get(self.state, self._quoted)(char, peek)
        return ''.join(self.out)

    def _move(self, text, width, state):
        self.out.append(text)
        self.cursor += width
        self.state = state

    def _blank(self, char):
        self.out.append('\n' if char == '\n' else ' ')
        self.cursor += 1

    def _code(self, char, peek):
        if char == '/' and peek == '/':
            return self._move('  ', 2, 'line')
        if char == '/' and peek == '*':
            return self._move('  ', 2, 'block')
        if char == '/' and _regex_can_start(self.out):
            self.regex_class = False
            return self._move(' ', 1, 'regex')
        if char == '`':
            self.templates.append({'expression': False, 'depth': 0})
            return self._move(' ', 1, '`')
        if char in ("'", '"'):
            return self._move(' ', 1, char)
        if self.templates and self.templates[-1]['expression'] and self._template_brace(char):
            return None
        self.out.append(char)
        self.cursor += 1
        return None

    def _template_brace(self, char):
        """Count a brace inside ${...}; True when it closes the expression."""
        frame = self.templates[-1]
        if char == '{':
            frame['depth'] += 1
        elif char == '}':
            if frame['depth'] == 0:
                frame['expression'] = False
                self._move(' ', 1, '`')
                return True
            frame['depth'] -= 1
        return False

    def _line(self, char, peek):
        self._blank(char)
        if char == '\n':
            self.state = None

    def _block(self, char, peek):
        if char == '*' and peek == '/':
            return self._move('  ', 2, None)
        return self._blank(char)

    def _regex(self, char, peek):
        if char == '\\':
            return self._move('  ', 2, 'regex')
        if char == '[':
            self.regex_class = True
        elif char == ']':
            self.regex_class = False
        elif char == '/' and not self.regex_class:
            return self._move(' ', 1, None)
        elif char == '\n':
            self.state = None
        return self._blank(char)

    def _quoted(self, char, peek):
        """Inside a quoted string or the raw portion of a template literal."""
        if self.state == '`' and char == '$' and peek == '{':
            self.out.append('  ')
            self.cursor += 2
            self.templates[-1]['expression'] = True
            self.templates[-1]['depth'] = 0
            self.state = None
            return None
        if char == '\\':
            return self._move('  ', 2, self.state)
        if char == self.state:
            self._move(' ', 1, None)
            if char == '`':
                self.templates.pop()
            return None
        return self._blank(char)


def clean(source):
    """Blank literals/comments, preserving newlines, length and ${expressions}."""
    return _Cleaner(source).run()


def _group_start(header, end):
    """Index of the `(` that balances the `)` at `end`, -1 when none does."""
    depth = 0
    for idx in range(end, -1, -1):
        if header[idx] == ')':
            depth += 1
        elif header[idx] == '(':
            depth -= 1
            if depth == 0:
                return idx
    return -1


def last_group_params(header, angle_brackets=False):
    """The top-level params of the LAST balanced (...) group of a func header.

    The split is brace_scanner's, the one Go and Rust already used: a trailing
    comma is no parameter (one per line is how formatters lay out a long
    signature), and with `angle_brackets` a generic `Map<string, number>` is
    one type, not two parameters (rule audit, 2026-12-02).
    """
    end = header.rfind(')')
    start = _group_start(header, end) if end != -1 else -1
    if start == -1:
        return []
    return split_params(header[start + 1:end], angle_brackets)


def _parameters(function_re, angle_brackets, header):
    """PARAM001's list: none for a constructor, whose parameters are exempt."""
    match = function_re.search(header)
    if match and match.group(1) in CONSTRUCTORS:
        return []
    return last_group_params(header, angle_brackets)


def _last_statement(header):
    """The header after its last `;`, as the walk this one replaced bounded it."""
    return header.rsplit(';', 1)[-1]


def _god_class(scan, frame, span):
    """GOD001 when a class or trait spans more than CLASS_LOC_MAX lines."""
    if frame['kind'] == 'container' and span > CLASS_LOC_MAX:
        scan.report('GOD001', 'line %d: class spans %d lines (max %d): too many responsibilities, '
                    'extract value objects/services' % (scan.line(frame['open']), span, CLASS_LOC_MAX))


def _profile(function_re, angle_brackets):
    return Profile(function_re, CONTROL_HEAD_RE, functools.partial(_parameters, function_re, angle_brackets),
                   container_re=CLASS_RE, head_of=_last_statement, on_close=_god_class,
                   param_remedy='pass an object/DTO',
                   nest_message='control-flow nested {depth} levels deep: extract a method or use guard clauses',
                   loc_message='{name}() body is {span} lines (max {limit}): extract methods',
                   nest_max=NEST_MAX, loc_max=LOC_MAX, param_max=PARAM_MAX)


# `lang` is a metrics dialect, not a language: every brace-delimited language
# shares these two profiles, which is what lets a pack get NEST/LOC/GOD/PARAM by
# declaring metrics_dialect: c-like and nothing else.
PROFILES = {
    'php-like': _profile(PHP_FUNCTION_RE, angle_brackets=False),
    'c-like': _profile(C_FUNCTION_RE, angle_brackets=True),
}


def analyze(path, lang):
    raw = read_source(path)
    if raw is None:
        return []
    return walk_braces(clean(raw), PROFILES[lang]).findings


DIALECTS = frozenset(('php-like', 'c-like'))


def main():
    if len(sys.argv) < 3:
        return
    path, lang = sys.argv[1], sys.argv[2]
    if lang not in DIALECTS:
        # A language name in place of its dialect was accepted for four
        # releases, which is how the manifest's metrics_dialect went unread.
        sys.stderr.write("structural_metrics: %r is not a metrics dialect (%s)\n"
                         % (lang, ", ".join(sorted(DIALECTS))))
        return 2
    for rule, message in analyze(path, lang):
        print('%s|%s' % (rule, message))


if __name__ == '__main__':
    sys.exit(main())
