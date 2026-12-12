#!/usr/bin/env python3
"""
Domain primitive: a bare scalar added where the domain types its primitives
(PRIM001, CR-435).

A domain that already gives a primitive a type of its own (a branded type, a
single-primitive value object) states its convention. A write that adds a
property or a parameter typed with a bare scalar beside it breaks that
convention without a word, and the reviewer is the only one left to see it.

    domain_primitive.py check <file>  (the hook payload on stdin)
        One line per new bare member the write adds:
        <line>\t<member>\t<scalar>\t<type>\t<path>:<line>
        the type being the domain's first own type, by path then line.

The syntax is the pack's: `domain_type_patterns` (whole file, re.MULTILINE,
group `type`, the span is the type's declaration) and `scalar_member_patterns`
(one line, groups `member` and `scalar`). Members are read on the code alone:
the text is blanked under the grammar the language's `literal_syntax` names,
so a comment or a string declares nothing. A language that names none is read
raw. The domain is the directory up to the last segment named `domain`, case
ignored, of the path RELATIVE to the repository root: a `domain` above the
root does not count, and a file in no repository is not judged. The domain's
own types come from the files git tracks under it, so an ignored
`node_modules` neither enables the rule nor is named. A member is new when the
payload's replaced text, or the file's HEAD version for a Write, does not
hold its name. A member declared inside a type's own span is that type's
business: the primitive it wraps, its smart constructor or its factory. The
packs' patterns leave out arrow-function parameters: they live and die inside
one expression and are no member of the model.
A failure prints nothing and exits 0: no verdict is not a finding.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import lang_registry_read  # noqa: E402
from brace_scanner import line_of  # noqa: E402
from literal_blanker import blank, without_jsx_text  # noqa: E402
from reuse_map import committed_text, git_tracked_under, repository_root  # noqa: E402

DOMAIN_SEGMENT = "domain"


def domain_directory(path: str) -> str:
    """The directory up to its last `domain` segment, empty when none."""
    segments = os.path.dirname(path).split(os.sep)
    marks = [index for index, segment in enumerate(segments) if segment.lower() == DOMAIN_SEGMENT]
    return os.sep.join(segments[: marks[-1] + 1]) if marks else ""


def declared_types(text: str, patterns: list) -> list:
    """(name, start, end) per type of its own the text declares."""
    found = []
    for pattern in patterns:
        for match in re.finditer(pattern, text, re.MULTILINE):
            found.append((match.group("type"), match.start(), match.end()))
    return sorted(found, key=lambda entry: entry[1])


def scalar_members(text: str, patterns: list) -> list:
    """(line, member, scalar, offset) per bare scalar member, line by line."""
    compiled = [re.compile(pattern) for pattern in patterns]
    found = []
    offset = 0
    for number, line in enumerate(text.split("\n"), start=1):
        found.extend(_line_members((number, offset), line, compiled))
        offset += len(line) + 1
    return sorted(found, key=lambda entry: entry[3])


def _line_members(position: tuple, line: str, compiled: list) -> list:
    """The members one line declares, at (line number, line start offset)."""
    number, offset = position
    return [
        (number, match.group("member"), match.group("scalar"), offset + match.start())
        for regex in compiled
        for match in regex.finditer(line)
    ]


def code_members(text: str, language: str) -> list:
    """`scalar_members` on the text blanked under the language's own literal
    syntax: offsets and lines are the raw text's. No JSX prose blanking, which
    reads a generic's closing `>` as a tag and hides the next member."""
    code = blank(text or "", without_jsx_text(lang_registry_read.literal_syntax(language)))
    return scalar_members(code, lang_registry_read.values(language, "scalar_member_patterns"))


def _names(text: str, language: str) -> set:
    return {member for _, member, _, _ in code_members(text, language)}


def _added(old: str, new: str, language: str) -> set:
    return _names(new, language) - _names(old, language)


def _replaced_pairs(tool_input: dict, committed: str) -> list:
    """(replaced text, written text) per change the payload makes, none when
    it carries no text."""
    edits = tool_input.get("edits")
    if isinstance(edits, list):
        return [(edit.get("old_string", ""), edit.get("new_string", "")) for edit in edits if isinstance(edit, dict)]
    if tool_input.get("new_string") is not None:
        return [(tool_input.get("old_string", ""), tool_input["new_string"])]
    if tool_input.get("content") is not None:
        return [(committed, tool_input["content"])]
    return []


def new_member_names(tool_input: dict, committed: str, language: str) -> set:
    """The member names the payload adds: an Edit against its old_string, a
    MultiEdit edit by edit, a Write against the committed text."""
    pairs = _replaced_pairs(tool_input, committed)
    return set().union(*(_added(old, new, language) for old, new in pairs))


def findings(text: str, names: set, language: str) -> list:
    """(line, member, scalar) per new name, at its first line outside every
    span of a type the same text declares."""
    spans = declared_types(text, lang_registry_read.values(language, "domain_type_patterns"))
    reported = {}
    for line, member, scalar, offset in code_members(text, language):
        inside = any(start <= offset < end for _, start, end in spans)
        if member in names and not inside and member not in reported:
            reported[member] = (line, member, scalar)
    return sorted(reported.values())


def _file_text(path: str) -> str:
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()


def _is_source_of(path: str, language: str) -> bool:
    return (
        not os.path.islink(path)
        and os.path.isfile(path)
        and lang_registry_read.language_for_path(path) == language
    )


def _domain_files(root: str, relative_directory: str, language: str) -> list:
    """The tracked files of the language under the directory, links and
    files missing from the working tree left out."""
    return [path for path in git_tracked_under(root, relative_directory) if _is_source_of(path, language)]


def first_domain_type(root: str, relative_directory: str, language: str) -> tuple:
    """(name, path relative to the root, line) of the domain's first own
    type, by path then line, or an empty tuple when the domain declares none."""
    patterns = lang_registry_read.values(language, "domain_type_patterns")
    candidates = []
    for path in _domain_files(root, relative_directory, language):
        text = _file_text(path)
        for name, start, _ in declared_types(text, patterns):
            candidates.append((os.path.relpath(path, root), line_of(text, start), name))
    if not candidates:
        return ()
    relative, line, name = min(candidates)
    return (name, relative, line)


def domain_location(absolute: str) -> tuple:
    """(repository root, path relative to it, domain directory relative to
    it), or an empty tuple for a file in no repository or under no domain."""
    root = repository_root(absolute)
    if not root:
        return ()
    relative = os.path.relpath(absolute, root)
    directory = domain_directory(relative)
    return (root, relative, directory) if directory else ()


def write_findings(path: str, payload: str) -> list:
    absolute = os.path.realpath(path)
    language = lang_registry_read.language_for_path(absolute)
    location = domain_location(absolute)
    if not location or not lang_registry_read.values(language, "domain_type_patterns"):
        return []
    root, relative, directory = location
    tool_input = json.loads(payload).get("tool_input") or {}
    names = new_member_names(tool_input, committed_text(root, relative), language)
    found = findings(_file_text(absolute), names, language) if names else []
    own = first_domain_type(root, directory, language) if found else ()
    if not own:
        return []
    name, where, line = own
    return [f"{number}\t{member}\t{scalar}\t{name}\t{where}:{line}" for number, member, scalar in found]


def main(argv: list) -> int:
    if len(argv) != 3 or argv[1] != "check":
        sys.stderr.write("Usage: domain_primitive.py check <file> (payload on stdin)\n")
        return 2
    try:
        lines = write_findings(argv[2], sys.stdin.read())
    except (OSError, subprocess.SubprocessError, re.error, ValueError, AttributeError, IndexError, TypeError):
        return 0
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
