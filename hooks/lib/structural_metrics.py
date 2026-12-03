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
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from brace_scanner import split_params  # noqa: E402

NEST_MAX = 3          # 3 nested control blocks = the "if if if" smell
LOC_MAX = 50          # method body lines (blank/comment lines already blanked)
CLASS_LOC_MAX = 300   # class span in lines
PARAM_MAX = 3         # global rule: max 3 params (constructors are exempt)

CONTROL_HEAD_RE = re.compile(r'\b(if|for|foreach|while|switch|catch)\b\s*\(|\b(else|do|try|finally)\b')
FUNC_PHP_RE = re.compile(r'\bfunction\b\s*&?\s*(\w+)?\s*\(')
FUNC_TS_NAMED_RE = re.compile(r'\bfunction\b\s*\*?\s*(\w+)?\s*\(')
ARROW_RE = re.compile(r'=>\s*$')
CLASS_RE = re.compile(r'\b(class|trait)\s+(\w+)')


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


def line_of(source, pos):
    return source.count('\n', 0, pos) + 1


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


def count_params(header, angle_brackets=False):
    """Count top-level params in the LAST balanced (...) group of a func header.

    The split is brace_scanner's, the one Go and Rust already used: a trailing
    comma is no parameter (one per line is how formatters lay out a long
    signature), and with `angle_brackets` a generic `Map<string, number>` is
    one type, not two parameters (rule audit, 2026-12-02).
    """
    end = header.rfind(')')
    start = _group_start(header, end) if end != -1 else -1
    if start == -1:
        return 0
    return len(split_params(header[start + 1:end], angle_brackets))


# This runs on every write. A hostile repository can ship an enormous file,
# and reading it costs several times its size once split into lines; source
# code past this point is not worth analysing.
MAX_SOURCE_BYTES = 2 * 1024 * 1024


def _read_source(path):
    """The file's text, None when it is a link, not a file, too large or unreadable."""
    try:
        # islink first: getsize on a symlink to /dev/zero reports 0 and the
        # read below would never end.
        if os.path.islink(path) or not os.path.isfile(path):
            return None
        if os.path.getsize(path) > MAX_SOURCE_BYTES:
            return None
        with open(path, 'r', encoding='utf-8', errors='replace') as handle:
            return handle.read()
    except OSError:
        return None


def _walk_braces(source, lang):
    """Every NEST001 and PARAM001 of one cleaned source, from its braces."""
    findings = []
    seen_nest = set()
    stack = []
    control_depth = 0
    header_start = 0
    # `lang` is a metrics dialect, not a language: 'php-like' or 'c-like'. Every
    # brace-delimited language shares one extractor, which is what lets a pack
    # get NEST/LOC/GOD/PARAM by declaring metrics_dialect: c-like and nothing
    # else. main() refuses anything that is not one of the two.
    func_name_re = FUNC_PHP_RE if lang == 'php-like' else FUNC_TS_NAMED_RE
    cursor, length = 0, len(source)
    while cursor < length:
        char = source[cursor]
        if char in ';}{':
            if char == '{':
                control_depth = _open_brace(source, cursor, header_start, lang, func_name_re, stack, control_depth, findings, seen_nest)
            elif char == '}':
                control_depth = _close_brace(source, cursor, stack, control_depth, findings)
            header_start = cursor + 1
        cursor += 1
    return findings


def analyze(path, lang):
    raw = _read_source(path)
    if raw is None:
        return []
    return _walk_braces(clean(raw), lang)


def _check_function(source, pos, header, lang, func_name_re, findings):
    """The function's name, and PARAM001 when it takes too many parameters."""
    match = func_name_re.search(header)
    name = match.group(1) if match else None
    params = count_params(header, angle_brackets=lang != 'php-like')
    if name not in ('__construct', 'constructor') and params > PARAM_MAX:
        findings.append(('PARAM001', 'line %d: %s() has %d parameters (max %d): pass an object/DTO'
                         % (line_of(source, pos), name or 'closure', params, PARAM_MAX)))
    return name


def _check_nesting(source, pos, control_depth, findings, seen_nest):
    """NEST001, once per line, when control flow is nested too deep."""
    if control_depth < NEST_MAX:
        return
    line_num = line_of(source, pos)
    if line_num not in seen_nest:
        seen_nest.add(line_num)
        findings.append(('NEST001', 'line %d: control-flow nested %d levels deep: extract a method or use guard clauses'
                         % (line_num, control_depth)))


def _open_brace(source, pos, header_start, lang, func_name_re, stack, control_depth, findings, seen_nest):
    header = source[header_start:pos]
    kind, name = 'other', None
    if CLASS_RE.search(header):
        kind = 'class'
    elif func_name_re.search(header) or (
        lang != 'php-like' and ARROW_RE.search(header.rstrip())
    ):
        kind = 'func'
        name = _check_function(source, pos, header, lang, func_name_re, findings)
    elif CONTROL_HEAD_RE.search(header):
        kind = 'control'
    if kind == 'control':
        control_depth += 1
        _check_nesting(source, pos, control_depth, findings, seen_nest)
    stack.append({'kind': kind, 'open': pos, 'name': name})
    return control_depth


def _close_brace(source, pos, stack, control_depth, findings):
    if not stack:
        return control_depth
    frame = stack.pop()
    span = line_of(source, pos) - line_of(source, frame['open'])
    if frame['kind'] == 'control':
        return max(0, control_depth - 1)
    if frame['kind'] == 'func' and span > LOC_MAX:
        findings.append(('LOC001', 'line %d: %s() body is %d lines (max %d): extract methods'
                         % (line_of(source, frame['open']), frame['name'] or 'closure', span, LOC_MAX)))
    elif frame['kind'] == 'class' and span > CLASS_LOC_MAX:
        findings.append(('GOD001', 'line %d: class spans %d lines (max %d): too many responsibilities, extract value objects/services'
                         % (line_of(source, frame['open']), span, CLASS_LOC_MAX)))
    return control_depth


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
