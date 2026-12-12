#!/usr/bin/env python3
"""The one literal blanker every scanner reads code through (#156).

Four blankers lived side by side: the ratchet's, the PHP/TypeScript cleaner in
structural_metrics.py, and one in each of the Go and Rust packs. Each knew a
piece of the lexical truth the others missed: the Rust one nested block
comments and kept a line break escaped inside a string, the ratchet's knew
heredocs and shell `#`, the cleaner knew template literals whose `${...}` is
code. A fix in one never reached the others, and the PHP cleaner left `#`
comments and heredocs in place, where a brace or a `function(` in them was
read as code.

One engine now, and a grammar says what a file's literals look like. The
engine holds no language: a grammar is named by its syntax, and a pack (or the
registry's `literal_syntax`) chooses one.

    text = blank(source, Grammar(slash_comments=True, quotes=('"',)))

Offsets and line breaks are preserved, so a position or a line number computed
on the blanked text points at the same place in the original.
"""

from __future__ import annotations

import copy
import re
from typing import Optional

HASH_MODES = (None, "word", "code")
HEREDOC_MODES = (None, "line", "tag")
REGEX_MODES = (None, "source", "emitted")


class Grammar:
    """What a file's comments and literals look like. Every option is keyword-only.

    quotes               characters that open a string
    multiline            the quotes whose string runs over line breaks; any
                         other stops at the end of its line, so one stray quote
                         cannot blank the rest of a file
    raw                  the quotes whose string has no escapes
    triples              three-character openers that close on themselves
    slash_comments       `//` to the end of the line and `/* */`
    nested_comments      `/* /* */ */` counts its depth
    hash_comments        "word": `#` opens a comment at the start of a word
                         only (`$#` and `${x#y}` are not comments); "code": `#`
                         opens one anywhere in code, except `#[`, an attribute
    heredoc              "line": `<<<TAG` through the whole line of its closing
                         tag; "tag": through the closing tag itself
    regex                which `/` opens a regex literal: "source" judges the
                         source text before it, "emitted" the code kept so far
    template_expressions a backtick string whose `${...}` is code, braces counted
    jsx_text             the prose between `>` and `<` is blanked
    raw_hash_strings     `r"..."` and `r#"..."#`
    char_literals        `'x'`, `'\\n'`, `'\\u{1F600}'`, while `'a` stays code
    keep_delimiters      the quotes stay and only the content is blanked
    """

    def __init__(self, *, quotes: tuple = (), multiline: tuple = (), raw: tuple = (),
                 triples: tuple = (), slash_comments: bool = False, nested_comments: bool = False,
                 hash_comments: Optional[str] = None, heredoc: Optional[str] = None,
                 regex: Optional[str] = None, template_expressions: bool = False,
                 jsx_text: bool = False, raw_hash_strings: bool = False,
                 char_literals: bool = False, keep_delimiters: bool = False) -> None:
        _refuse_unknown_modes(hash_comments, heredoc, regex)
        self.quotes, self.multiline, self.raw, self.triples = quotes, multiline, raw, triples
        self.slash_comments, self.nested_comments = slash_comments, nested_comments
        self.hash_comments, self.heredoc, self.regex = hash_comments, heredoc, regex
        self.template_expressions, self.jsx_text = template_expressions, jsx_text
        self.raw_hash_strings, self.char_literals = raw_hash_strings, char_literals
        self.keep_delimiters = keep_delimiters
        self.stops = _stop_pattern(self)


def _refuse_unknown_modes(hash_comments, heredoc, regex) -> None:
    """A misspelled mode would blank nothing and say nothing: refused at construction."""
    for value, modes in ((hash_comments, HASH_MODES), (heredoc, HEREDOC_MODES), (regex, REGEX_MODES)):
        if value not in modes:
            raise ValueError("unknown grammar mode %r (known: %s)" % (value, ", ".join(map(str, modes))))


def _stop_pattern(grammar: Grammar) -> "re.Pattern":
    """The characters where a literal or a comment may open: code runs between them are copied whole."""
    stops = set(grammar.quotes) | {triple[0] for triple in grammar.triples}
    flags = ((grammar.slash_comments or grammar.regex, "/"), (grammar.hash_comments, "#"),
             (grammar.heredoc, "<"), (grammar.raw_hash_strings, "r"), (grammar.char_literals, "'"),
             (grammar.template_expressions, "`{}"), (grammar.jsx_text, ">"))
    for enabled, characters in flags:
        if enabled:
            stops.update(characters)
    return re.compile("[%s]" % "".join(re.escape(char) for char in sorted(stops)) if stops else "(?!)")


# Named grammars, the values a pack may declare under `literal_syntax`
# (lang_registry.KNOWN_LITERAL_SYNTAXES). The structural ratchet measures with
# these, and its marks are versioned by RATCHET_INSTRUMENT: a change to what one
# of them blanks is a new instrument.
def _ratchet_grammar(**options) -> Grammar:
    return Grammar(keep_delimiters=True, **options)


SYNTAXES = {
    "hash": _ratchet_grammar(hash_comments="word", quotes=("'", '"')),
    "hash-triple": _ratchet_grammar(hash_comments="word", quotes=("'", '"'), triples=('"' * 3, "'" * 3)),
    "slash": _ratchet_grammar(slash_comments=True, quotes=("'", '"')),
    "slash-template": _ratchet_grammar(slash_comments=True, quotes=("'", '"', "`"), multiline=("`",),
                                       regex="source", jsx_text=True),
    "slash-raw": _ratchet_grammar(slash_comments=True, quotes=('"', "'"), multiline=("`",), raw=("`",)),
    "slash-double": _ratchet_grammar(slash_comments=True, quotes=('"',)),
    "both": _ratchet_grammar(hash_comments="word", slash_comments=True, quotes=("'", '"'), heredoc="line"),
}


def without_jsx_text(name: str) -> Optional[Grammar]:
    """A copy of the named grammar that leaves the text after a `>` as code,
    None for an unknown or empty name. A declaration scanner needs it: JSX
    prose blanking read `Array<string>;` as a tag and blanked the next line,
    a member included. `SYNTAXES` stays the ratchet's instrument, untouched."""
    named = SYNTAXES.get(name)
    if named is None:
        return None
    grammar = copy.copy(named)
    grammar.jsx_text = False
    grammar.stops = _stop_pattern(grammar)
    return grammar


def blank(source: str, grammar: Optional[Grammar]) -> str:
    """`source` with its comments and literals blanked, or unchanged with no grammar."""
    if grammar is None:
        return source
    return _Blanker(source, grammar).run()


def blank_span(text: str) -> str:
    """Same length, same line breaks, no content: offsets and counts survive."""
    return "".join("\n" if char == "\n" else " " for char in text)


def _keep_delimiters(text: str, opener: int, closer: int) -> str:
    """The content blanked, `opener` and `closer` characters at each end KEPT.

    The ratchet's IMPORT_RE needs the quotes: `from\\s+['"]...`, `require\\s+['"]`.
    Blanking them with the string sent fan_out to zero on 98 of this
    repository's 222 marked files.
    """
    if len(text) <= opener + closer:
        return text
    return text[:opener] + blank_span(text[opener:len(text) - closer]) + text[len(text) - closer:]


class _Blanker:
    """One pass. `frames` holds the open template literals and their `${...}` expressions."""

    def __init__(self, source: str, grammar: Grammar) -> None:
        self.source = source
        self.grammar = grammar
        self.cursor = 0
        self.out: list = []
        self.frames: list = []
        self.recent = ""

    def run(self) -> str:
        length = len(self.source)
        while self.cursor < length:
            if self.frames and self.frames[-1]["kind"] == "text":
                _template_text(self)
            else:
                self._code()
        return "".join(self.out)

    def _code(self) -> None:
        match = self.grammar.stops.search(self.source, self.cursor)
        end = match.start() if match else len(self.source)
        if end > self.cursor:
            self.emit_code(self.source[self.cursor:end])
            return
        if _expression_brace(self) or _template_open(self):
            return
        run = _literal_run(self)
        if run is None:
            self.emit_code(self.source[self.cursor])
            return
        end, opener, closer = run
        text = self.source[self.cursor:end]
        self.emit_blank(_keep_delimiters(text, opener, closer) if self.grammar.keep_delimiters
                        else blank_span(text), end)

    def emit_code(self, text: str) -> None:
        self.out.append(text)
        self.cursor += len(text)
        self.recent = (self.recent + text)[-16:]

    def emit_blank(self, text: str, end: int) -> None:
        self.out.append(text)
        self.cursor = end
        self.recent = self.recent.rstrip()[-16:] + " "


# --- Template literals whose ${...} is code ----------------------------------

_TEMPLATE_STOPS = re.compile(r"[$\\`]")


def _template_open(scan: _Blanker) -> bool:
    if not scan.grammar.template_expressions or scan.source[scan.cursor] != "`":
        return False
    scan.frames.append({"kind": "text"})
    scan.emit_blank(" ", scan.cursor + 1)
    return True


def _template_text(scan: _Blanker) -> None:
    """The raw part of a template: `${` opens code, a backtick closes it, the rest is blanked."""
    source, cursor = scan.source, scan.cursor
    match = _TEMPLATE_STOPS.search(source, cursor)
    end = match.start() if match else len(source)
    if end > cursor:
        scan.emit_blank(blank_span(source[cursor:end]), end)
        return
    if source.startswith("${", cursor):
        scan.frames.append({"kind": "expression", "depth": 0})
        scan.emit_blank("  ", cursor + 2)
        return
    width = 2 if source[cursor] == "\\" else 1
    if source[cursor] == "`":
        scan.frames.pop()
    scan.emit_blank(blank_span(source[cursor:cursor + width]), min(cursor + width, len(source)))


def _expression_brace(scan: _Blanker) -> bool:
    """A brace inside `${...}`: counted, and the one that closes it returns to the template."""
    char = scan.source[scan.cursor]
    if char not in "{}" or not scan.frames or scan.frames[-1]["kind"] != "expression":
        return False
    frame = scan.frames[-1]
    if char == "}" and frame["depth"] == 0:
        scan.frames.pop()
        scan.emit_blank(" ", scan.cursor + 1)
        return True
    frame["depth"] += 1 if char == "{" else -1
    scan.emit_code(char)
    return True


# --- What opens at the cursor ------------------------------------------------

def _literal_run(scan: _Blanker) -> Optional[tuple]:
    """(end, opening width, closing width) of the comment or literal at the cursor, None for code."""
    for finder in (_jsx_text, _comment, _triple, _raw_hash_string, _char_literal, _regex, _quoted):
        run = finder(scan)
        if run is not None:
            return run
    return None


def _comment(scan: _Blanker) -> Optional[tuple]:
    source, cursor, grammar = scan.source, scan.cursor, scan.grammar
    pair = source[cursor:cursor + 2]
    if grammar.slash_comments and pair == "//":
        return _line_end(source, cursor), 0, 0
    if grammar.slash_comments and pair == "/*":
        return _block_comment_end(source, cursor, grammar.nested_comments), 0, 0
    if source[cursor] == "#" and _hash_opens_comment(source, cursor, grammar.hash_comments):
        return _line_end(source, cursor), 0, 0
    if grammar.heredoc and source.startswith("<<<", cursor):
        end = _heredoc_end(source, cursor, grammar.heredoc)
        return None if end is None else (end, 0, 0)
    return None


def _triple(scan: _Blanker) -> Optional[tuple]:
    for triple in scan.grammar.triples:
        if scan.source.startswith(triple, scan.cursor):
            width = len(triple)
            return _run_to(scan.source, scan.cursor + width, triple), width, width
    return None


def _raw_hash_string(scan: _Blanker) -> Optional[tuple]:
    if not scan.grammar.raw_hash_strings or scan.source[scan.cursor] != "r":
        return None
    length = _raw_string_length(scan.source, scan.cursor)
    return (scan.cursor + length, 0, 0) if length else None


def _char_literal(scan: _Blanker) -> Optional[tuple]:
    if not scan.grammar.char_literals or scan.source[scan.cursor] != "'":
        return None
    length = _char_literal_length(scan.source, scan.cursor)
    return (scan.cursor + length, 0, 0) if length else None


def _regex(scan: _Blanker) -> Optional[tuple]:
    mode = scan.grammar.regex
    if not mode or scan.source[scan.cursor] != "/":
        return None
    opens = (_source_allows_regex(scan.source, scan.cursor) if mode == "source"
             else _emitted_allows_regex(scan.recent))
    return (_regex_end(scan.source, scan.cursor), 1, 1) if opens else None


def _quoted(scan: _Blanker) -> Optional[tuple]:
    source, cursor, grammar = scan.source, scan.cursor, scan.grammar
    quote = source[cursor]
    if quote not in grammar.quotes:
        return None
    end = _string_end(source, cursor, (quote, quote in grammar.multiline, quote in grammar.raw))
    closer = 1 if source[end - 1] == quote and end > cursor + 1 else 0
    return end, 1, closer


# JSX text between `>` and `<` is prose, and an apostrophe in it opened a
# string that ate the `&&` and the ternary on the same line: a very common
# React shape measured as having no decisions at all.
def _jsx_text(scan: _Blanker) -> Optional[tuple]:
    source, cursor = scan.source, scan.cursor
    if not scan.grammar.jsx_text or source[cursor] != ">":
        return None
    index = cursor - 1
    while index >= 0 and source[index] in " \t\"'/":
        index -= 1
    if index < 0 or not (source[index].isalnum() or source[index] in "}_"):
        return None
    end = source.find("<", cursor + 1)
    brace = source.find("{", cursor + 1)
    if brace != -1 and (end == -1 or brace < end):
        end = brace
    return (len(source) if end == -1 else end), 1, 0


# --- Where each literal ends -------------------------------------------------

def _run_to(source: str, cursor: int, closer: str) -> int:
    """Index just past `closer` from `cursor`, or the end of the source."""
    end = source.find(closer, cursor)
    return len(source) if end == -1 else end + len(closer)


def _line_end(source: str, cursor: int) -> int:
    end = source.find("\n", cursor)
    return len(source) if end == -1 else end


def _block_comment_end(source: str, cursor: int, nested: bool) -> int:
    """Past the `*/` that closes the comment at `cursor`, or the end of the source.

    A grammar whose comments nest counts them: stopping on the first `*/` handed
    the rest of a commented-out block back as live code, and rules fired on
    lines the compiler never reads.
    """
    if not nested:
        return _run_to(source, cursor + 2, "*/")
    depth, index = 0, cursor
    while index < len(source) - 1:
        pair = source[index:index + 2]
        step = {"/*": 1, "*/": -1}.get(pair, 0)
        depth += step
        index += 2 if step else 1
        if step and depth == 0:
            return index
    return len(source)


def _hash_opens_comment(source: str, cursor: int, mode: Optional[str]) -> bool:
    """"word": only at the start of a word, since `$#`, `${#arr[@]}` and
    `${x#prefix}` are not comments and treating them as one ate the closing
    brace. "code": anywhere, except `#[`, which opens an attribute."""
    if mode == "code":
        return source[cursor + 1:cursor + 2] != "["
    if mode != "word":
        return False
    return cursor == 0 or source[cursor - 1] in " \t\n;(|&"


def _string_end(source: str, cursor: int, kind: tuple) -> int:
    """Just past the closing quote. `kind` is (quote, multiline, raw): a raw
    string has no escapes (`C:\\` is a complete one), and a single-line string
    that reaches the end of its line unterminated stops there. An escaped line
    break stays a line break, so the line numbers after it do not move."""
    quote, multiline, raw = kind
    end = cursor + 1
    while end < len(source):
        char = source[end]
        if char == "\\" and not raw:
            end += 2
            continue
        if char == quote:
            return end + 1
        if char == "\n" and not multiline:
            return end
        end += 1
    return len(source)


def _heredoc_end(source: str, cursor: int, mode: str) -> Optional[int]:
    return _heredoc_line_end(source, cursor) if mode == "line" else _heredoc_tag_end(source, cursor)


def _heredoc_line_end(source: str, cursor: int) -> Optional[int]:
    """`<<<TAG` or `<<<'TAG'` through the line holding the closing tag."""
    line_end = _line_end(source, cursor)
    tag = source[cursor + 3:line_end].strip().strip("'\"")
    if not tag or not tag.replace("_", "").isalnum():
        return None
    position = line_end
    while position < len(source):
        next_end = _line_end(source, position + 1)
        if source[position + 1:next_end].strip().rstrip(";") == tag:
            return next_end
        position = next_end
    return len(source)


_HEREDOC_OPEN = re.compile(r"<<<[ \t]*([\"']?)([A-Za-z_]\w*)\1[ \t]*\r?\n")


def _heredoc_tag_end(source: str, cursor: int) -> Optional[int]:
    """`<<<TAG`, `<<<"TAG"` or `<<<'TAG'` through the closing tag, which may be
    indented and followed by `;`, `)` or `,` on its line: those stay code."""
    opening = _HEREDOC_OPEN.match(source, cursor)
    if not opening:
        return None
    closing = re.compile(r"^[ \t]*" + re.escape(opening.group(2)) + r"(?!\w)", re.M)
    found = closing.search(source, opening.end())
    return found.end() if found else len(source)


def _raw_string_length(source: str, cursor: int) -> int:
    """Length of a raw string `r"..."` or `r#"..."#` starting at `cursor`, 0 when none does."""
    match = re.compile(r'r(#*)"').match(source, cursor)
    if not match:
        return 0
    terminator = '"' + match.group(1)
    end = source.find(terminator, match.end())
    if end == -1:
        return len(source) - cursor
    return end + len(terminator) - cursor


def _char_literal_length(source: str, cursor: int) -> int:
    """Length of the char literal at `cursor`, or 0 for a lifetime.

    `'a` in `&'a str` is a lifetime, not an unterminated char literal: reading
    it as one swallowed the rest of the file. A char literal always closes,
    within a bounded distance.
    """
    if cursor + 1 >= len(source):
        return 0
    if source[cursor + 1] == "\\":
        return _escaped_char_length(source, cursor)
    return 3 if source[cursor + 2:cursor + 3] == "'" else 0


def _escaped_char_length(source: str, cursor: int) -> int:
    """`'\\n'` or `'\\u{1F600}'`: the escape decides where the closing quote is.

    `find` on the closing quote is wrong for `'\\''`: it stops on the escaped
    quote, and the real one pairs with the next quote in the file.
    """
    index = cursor + 2
    if source[index:index + 1] == "u" and source[index + 1:index + 2] == "{":
        index = source.find("}", index)
        if index == -1:
            return 0
    index += 1
    return index - cursor + 1 if source[index:index + 1] == "'" else 0


# --- Which `/` opens a regex literal -----------------------------------------

# Judged on the source: `x = a / b` divides, `if (/if|for/.test(u))` and
# `const re = /[/*]/g` do not, and the second used to open a block comment to
# the end of the file.
_REGEX_PRECEDERS = set("(=,:[!&|?{};\n")
_REGEX_PRECEDING_WORDS = ("return", "typeof", "case", "in", "of", "do", "else")
# Judged on the code kept so far, blanked literals reading as a space.
_EMITTED_OPERATORS = "=([{,:;!?|&+-*%^~<>"
_EMITTED_KEYWORD = re.compile(r"\b(return|case|throw|delete|typeof|void)\s*$")


def _source_allows_regex(source: str, cursor: int) -> bool:
    index = cursor - 1
    while index >= 0 and source[index] in " \t":
        index -= 1
    if index < 0 or source[index] in _REGEX_PRECEDERS:
        return True
    word_end = index + 1
    while index >= 0 and (source[index].isalnum() or source[index] == "_"):
        index -= 1
    return source[index + 1:word_end] in _REGEX_PRECEDING_WORDS


def _emitted_allows_regex(recent: str) -> bool:
    kept = recent.rstrip()
    if not kept or kept[-1] in _EMITTED_OPERATORS:
        return True
    return bool(_EMITTED_KEYWORD.search(kept))


def _regex_end(source: str, cursor: int) -> int:
    """Just past the closing `/`, honouring escapes and character classes, or
    the end of the line when it never closes."""
    end, in_class = cursor + 1, False
    while end < len(source):
        char = source[end]
        if char == "\\":
            end += 2
            continue
        if char == "\n":
            return end
        if char == "/" and not in_class:
            return end + 1
        in_class = {"[": True, "]": False}.get(char, in_class)
        end += 1
    return len(source)
