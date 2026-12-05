#!/usr/bin/env python3
"""The brace walk every brace-delimited language pack needs, written once (#38).

packs/go/hooks/go_structure.py and packs/rust/hooks/rust_structure.py each
scanned braces on their own, because hooks/lib/structural_metrics.py keys on
the word `function` and on control heads that open with a parenthesis, and
neither language writes either. Measured against each other, 134 of their
lines were identical, whole functions: the scan state, the control-depth
count behind NEST001, the span behind LOC001, the parameter count behind
PARAM001, the ignore filter, the line arithmetic. The next fix to the brace
stack would have been carried by hand three times, and one of the two copies
had already grown a different docstring on the same function.

The engine knows no language, so what carries one stays in the pack: a
profile names the function head, the control heads, an optional container
head (a Rust `impl`), how to split a parameter list, and two hooks for what
only that language measures (a Go `context.Context` out of first position, a
Rust type's impl blocks summed). Adding a third brace-delimited language means
writing a profile, not a scanner.

    profile = Profile(function_re=..., control_re=..., parameter_list=...)
    scan = walk_braces(source, profile)
    findings = drop_ignored(scan.findings, raw)

structural_metrics.py runs its two dialects, php-like and c-like, as two
profiles over this walk too (#156). Their wording predates the shared one, so
NEST001 and LOC001 take a message template per profile, and a golden master
(tests/packs/test-structural-parity.sh) pins every finding they emit.
"""

from __future__ import annotations

import os
import re
import stat
from typing import Callable, Optional

NEST_MAX = 3
LOC_MAX = 50
PARAM_MAX = 3

# A source past this size is a generated file or a vendored one, and a scan
# that reads it in full costs a hook its latency budget for no finding anyone
# will act on. A hostile repository can ship an enormous file, and reading it
# costs several times its size once split into lines. One cap for every
# structural scanner: structural_metrics and hotspot_analysis read this one.
MAX_SOURCE_BYTES = 2 * 1024 * 1024

# The text after `line N: `. The prefix stays outside, because drop_ignored
# reads it to find the line a finding belongs to.
NEST_MESSAGE = "control flow nested {depth} levels deep: extract a {word} or return early"
LOC_MESSAGE = "{name}() body is {span} lines (max {limit}): extract a {word}"


def line_of(source: str, position: int) -> int:
    return source.count("\n", 0, position) + 1


def read_source(path: str) -> Optional[str]:
    """The file's text, or None when it is a link, not a regular file, too large or unreadable.

    One lstat refuses a symlink and a device in one check: a link to /dev/zero
    reports a size of 0, and a read through it never ends. The read is bounded
    in bytes, not characters, and newlines are translated as text mode does,
    so line numbers do not move.
    """
    try:
        status = os.lstat(path)
        if not stat.S_ISREG(status.st_mode) or status.st_size > MAX_SOURCE_BYTES:
            return None
        with open(path, "rb") as handle:
            data = handle.read(MAX_SOURCE_BYTES + 1)
    except OSError:
        return None
    if len(data) > MAX_SOURCE_BYTES:
        return None
    text = data.decode("utf-8", errors="replace")
    return text.replace("\r\n", "\n").replace("\r", "\n")


def balanced_group(header: str, start: int) -> str:
    """Text inside the parentheses opening at `start`, or "" when unbalanced.

    Only parentheses count toward the depth. Counting `<` and `>` as well
    looks right until a parameter is `f: impl Fn(u32) -> u32`: the `>` of the
    arrow took the depth to zero without a `)`, the walk gave up, and the
    function was reported as having no parameters at all.
    """
    depth = 0
    for index in range(start, len(header)):
        depth += _paren_delta(header[index])
        if depth == 0 and header[index] == ")":
            return header[start + 1:index]
    return ""


def _paren_delta(char: str) -> int:
    if char == "(":
        return 1
    if char == ")":
        return -1
    return 0


def _angle_delta(inner: str, index: int, depth: int) -> int:
    """How `<` and `>` move the depth, for a language whose generics use them."""
    char = inner[index]
    previous = inner[index - 1] if index else ""
    if char == "<" and (previous.isalnum() or previous == "_"):
        return 1
    if char == ">" and previous != "-" and depth > 0:
        return -1
    return 0


def split_params(inner: str, angle_brackets: bool = False) -> list:
    """The top-level comma-separated parts of a parameter list.

    `angle_brackets` makes `<...>` nest too, for a language whose generics are
    written that way and whose `->` must not close one.
    """
    parts, depth, current = [], 0, ""
    for index, char in enumerate(inner):
        depth += _bracket_delta(inner, index, depth, angle_brackets)
        if char == "," and depth == 0:
            parts.append(current.strip())
            current = ""
            continue
        current += char
    parts.append(current.strip())
    return [part for part in parts if part]


def _bracket_delta(inner: str, index: int, depth: int, angle_brackets: bool) -> int:
    char = inner[index]
    if char in "([{":
        return 1
    if char in ")]}":
        return -1
    if angle_brackets:
        return _angle_delta(inner, index, depth)
    return 0


class Profile:
    """What carries a language: the heads, the parameter split, three hooks.

    function_re    group(1) is the function name, or None for a closure
    control_re     a head that opens a control block
    container_re   a head that opens a container measured as a whole
                   (a Rust impl); group(1) names it. Optional.
    parameter_list header -> list of parameters, the receiver excluded
    head_of        header -> the part of it to classify. The header runs from
                   the previous brace, so a language whose declarations end
                   without one (Kotlin's `fun short(a) = a + 1`, a trait's
                   `fn area(&self) -> f64;`) needs to narrow it to the last
                   statement, or the earlier declaration names the brace.
                   Identity by default; Go and Rust need none.
    on_function    (scan, cursor, header, name, params) after the shared
                   PARAM001 check, for what only this language measures
    on_close       (scan, frame, span) after the shared LOC001 check, for a
                   frame the language accumulates
    function_word  the noun the messages use: "function"
    param_remedy   what PARAM001 tells the reader to do: "pass an object";
                   a language with a word for it says so ("pass a struct")
    nest_message   str.format template for NEST001 after `line N: `, with
                   {depth} and {word}; NEST_MESSAGE by default
    loc_message    str.format template for LOC001 after `line N: `, with
                   {name}, {span}, {limit} and {word}; LOC_MESSAGE by default

    Every option is keyword-only, so a misspelled one is a TypeError at
    construction rather than a rule that never fires, in a module the next
    pack builds on.
    """

    def __init__(self, function_re: "re.Pattern", control_re: "re.Pattern",
                 parameter_list: Callable[[str], list], *,
                 container_re: Optional["re.Pattern"] = None,
                 head_of: Optional[Callable[[str], str]] = None,
                 on_function: Optional[Callable] = None,
                 on_close: Optional[Callable] = None,
                 function_word: str = "function",
                 param_remedy: str = "pass an object",
                 nest_message: str = NEST_MESSAGE,
                 loc_message: str = LOC_MESSAGE,
                 nest_max: int = NEST_MAX,
                 loc_max: int = LOC_MAX,
                 param_max: int = PARAM_MAX) -> None:
        self.function_re = function_re
        self.control_re = control_re
        self.parameter_list = parameter_list
        self.container_re = container_re
        self.head_of = head_of
        self.on_function = on_function
        self.on_close = on_close
        self.function_word = function_word
        self.param_remedy = param_remedy
        self.nest_message = nest_message
        self.loc_message = loc_message
        self.nest_max = nest_max
        self.loc_max = loc_max
        self.param_max = param_max


class Scan:
    """Mutable state of one pass over a file, kept out of the argument lists.

    `state` is the pack's own scratch space, for what it accumulates across
    frames and judges at the end.
    """

    def __init__(self, source: str, profile: Profile) -> None:
        self.source = source
        self.profile = profile
        self.findings: list = []
        self.stack: list = []
        self.control_depth = 0
        self.seen_nest: set = set()
        self.state: dict = {}

    def report(self, rule: str, message: str) -> None:
        self.findings.append((rule, message))

    def line(self, position: int) -> int:
        return line_of(self.source, position)


def _open_function(scan: Scan, cursor: int, header: str, name: Optional[str]) -> None:
    profile = scan.profile
    params = profile.parameter_list(header)
    if len(params) > profile.param_max:
        scan.report("PARAM001",
                    "line %d: %s() has %d parameters (max %d): %s"
                    % (scan.line(cursor), name or "closure", len(params), profile.param_max,
                       profile.param_remedy))
    if profile.on_function:
        profile.on_function(scan, cursor, header, name, params)


def _open_control(scan: Scan, cursor: int) -> None:
    scan.control_depth += 1
    if scan.control_depth < scan.profile.nest_max:
        return
    line_number = scan.line(cursor)
    if line_number in scan.seen_nest:
        return
    scan.seen_nest.add(line_number)
    profile = scan.profile
    scan.report("NEST001", "line %d: " % line_number + profile.nest_message.format(
        depth=scan.control_depth, word=profile.function_word))


def _classify(profile: Profile, header: str) -> tuple:
    function_match = profile.function_re.search(header)
    if function_match:
        return "function", function_match.group(1)
    container_match = profile.container_re.search(header) if profile.container_re else None
    if container_match:
        return "container", container_match.group(1)
    if profile.control_re.search(header):
        return "control", None
    return "other", None


def _open_brace(scan: Scan, cursor: int, header: str) -> None:
    if scan.profile.head_of:
        header = scan.profile.head_of(header)
    kind, name = _classify(scan.profile, header)
    if kind == "function":
        _open_function(scan, cursor, header, name)
    elif kind == "control":
        _open_control(scan, cursor)
    scan.stack.append({"kind": kind, "open": cursor, "name": name})


def _close_brace(scan: Scan, cursor: int) -> None:
    if not scan.stack:
        return
    frame = scan.stack.pop()
    span = scan.line(cursor) - scan.line(frame["open"])
    profile = scan.profile
    if frame["kind"] == "control":
        scan.control_depth = max(0, scan.control_depth - 1)
    elif frame["kind"] == "function" and span > profile.loc_max:
        scan.report("LOC001", "line %d: " % scan.line(frame["open"]) + profile.loc_message.format(
            name=frame["name"] or "closure", span=span, limit=profile.loc_max,
            word=profile.function_word))
    if profile.on_close:
        profile.on_close(scan, frame, span)


def walk_braces(source: str, profile: Profile) -> Scan:
    """Walk the braces. Only `{` and `}` bound a header.

    The PHP and TypeScript profiles narrow their header at its last `;`
    through head_of, as their own walk did before #156. In Go that would hide
    the language's most common control statement: in `if err := check(); err
    != nil {` the keyword sits before the semicolon, so the header seen would be
    ` err != nil ` and NEST001 would never fire on idiomatic error handling. Rust's
    `if let Some(x) = f() {` and `while let` hide the same way.
    """
    scan = Scan(source, profile)
    header_start = 0
    for cursor, char in enumerate(source):
        if char not in "{}":
            continue
        _step(scan, cursor, char, source[header_start:cursor])
        header_start = cursor + 1
    return scan


def _step(scan: Scan, cursor: int, char: str, header: str) -> None:
    if char == "{":
        _open_brace(scan, cursor, header)
        return
    _close_brace(scan, cursor)


def drop_ignored(findings: list, raw: str, also_exempt: Optional[Callable] = None) -> list:
    """Remove any finding whose own line carries `craftsman-ignore: <RULE>`.

    The bash validators call line_has_ignore per rule; a scanner that reports
    line numbers can do it once, at the end, for every rule it emits.
    `also_exempt(rule, lines, index)` lets a language honour its own syntax
    too, a `#[allow(clippy::...)]` above the item for instance.
    """
    lines = raw.split("\n")
    return [(rule, message) for rule, message in findings
            if not _exempt(rule, message, lines, also_exempt)]


def _exempt(rule: str, message: str, lines: list, also_exempt: Optional[Callable]) -> bool:
    match = re.match(r"line (\d+):", message)
    index = int(match.group(1)) - 1 if match else -1
    if not 0 <= index < len(lines):
        return False
    if ("craftsman-ignore: %s" % rule) in lines[index]:
        return True
    return bool(also_exempt and also_exempt(rule, lines, index))
