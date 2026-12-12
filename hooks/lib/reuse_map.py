#!/usr/bin/env python3
"""
Reuse map: the free function names a project already holds (REUSE001).

An agent that cannot see a helper writes it again under a near name, and the
copies drift. The map is every free-standing function declared in the tracked
files of the languages whose pack declares `symbol_patterns`, read with
`git grep`: native code over tracked files, no Python walk of the tree.

    reuse_map.py check <file>
        One line per function the file newly declares (absent from HEAD) whose
        normalized name another file already declares:
        <line>\t<name>\t<existing name>\t<existing path>:<existing line>
    reuse_map.py map <repo root>
        Every entry, <normalized>\t<name>\t<path>\t<line>, then one
        `not mapped:` line per language that declares no pattern.

A pattern is POSIX ERE where `\t` stands for a tab (docs/creating-packs.md):
grep reads it once the two characters are replaced, Python reads it as is.

A name the language makes conventional (its pack's `conventional_names`,
matched whole against the raw name: `main`, `Test([^a-z].*)?`) is left out on
both sides: never a new declaration, never the existing copy.
A failure prints nothing and exits 0: no map is not a finding.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import lang_registry_read  # noqa: E402

GIT_TIMEOUT_SECONDS = 10


def normalize(name: str) -> str:
    return name.lower().replace("_", "").replace("-", "")


def _name_on_line(line: str, compiled: list) -> str:
    for regex in compiled:
        match = regex.search(line)
        if match:
            return match.group(regex.groups) or ""
    return ""


def declared_names(text: str, patterns: list) -> list:
    """(line, name) per line a pattern matches, the name being its
    highest-numbered group. Lines are split on newlines only, as grep does."""
    compiled = [re.compile(pattern) for pattern in patterns]
    found = []
    for number, line in enumerate(text.split("\n"), start=1):
        name = _name_on_line(line, compiled)
        if name:
            found.append((number, name))
    return found


def _git(directory: str, arguments: list) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", "-C", directory] + arguments,
        capture_output=True,
        text=True,
        errors="replace",
        timeout=GIT_TIMEOUT_SECONDS,
        check=False,
    )


def repository_root(path: str) -> str:
    """The repository holding the path, empty outside one."""
    absolute = os.path.abspath(path)
    directory = absolute if os.path.isdir(absolute) else os.path.dirname(absolute)
    if not os.path.isdir(directory):
        return ""
    result = _git(directory, ["rev-parse", "--show-toplevel"])
    return os.path.realpath(result.stdout.strip()) if result.returncode == 0 else ""


def mapped_languages() -> list:
    return [
        language
        for language in lang_registry_read.languages()
        if lang_registry_read.symbol_patterns(language)
    ]


def _grep_arguments(language: str) -> list:
    arguments = ["grep", "-n", "-I", "-E", "--null", "--no-color"]
    for pattern in lang_registry_read.symbol_patterns(language):
        arguments += ["-e", pattern.replace("\\t", "\t")]
    pathspecs = ["*." + extension for extension in lang_registry_read.extensions(language)]
    return arguments + ["--"] + pathspecs


def conventional(language: str) -> list:
    """The compiled names the language makes conventional."""
    return [re.compile(entry) for entry in lang_registry_read.conventional_names(language)]


def is_conventional(name: str, matchers: list) -> bool:
    return any(matcher.fullmatch(name) for matcher in matchers)


def _language_entries(root: str, language: str) -> list:
    """(normalized, name, path, line) per declaration git grep finds, the
    names the language makes conventional left out."""
    compiled = [re.compile(pattern) for pattern in lang_registry_read.symbol_patterns(language)]
    matchers = conventional(language)
    output = _git(root, _grep_arguments(language)).stdout
    entries = []
    for record in output.splitlines():
        path, _, rest = record.partition("\0")
        number, _, content = rest.partition("\0")
        name = _name_on_line(content, compiled)
        if name and number.isdigit() and not is_conventional(name, matchers):
            entries.append((normalize(name), name, path, int(number)))
    return entries


def build_map(root: str) -> list:
    entries = []
    for language in mapped_languages():
        entries.extend(_language_entries(root, language))
    return sorted(entries, key=lambda entry: (entry[2], entry[3]))


def committed_text(root: str, relative: str) -> str:
    result = _git(root, ["show", "HEAD:" + relative])
    return result.stdout if result.returncode == 0 else ""


def git_tracked_under(root: str, relative_directory: str) -> list:
    """The absolute paths git tracks under the directory, none when git
    refuses: never a walk, so an ignored file is never read. Literal
    pathspecs: a `*` or `:` in a name is a name."""
    result = _git(root, ["--literal-pathspecs", "ls-files", "-z", "--", relative_directory])
    if result.returncode != 0:
        return []
    return [os.path.join(root, entry) for entry in result.stdout.split("\0") if entry]


def _new_declarations(root: str, relative: str, patterns: list) -> list:
    with open(os.path.join(root, relative), encoding="utf-8", errors="replace") as handle:
        current = declared_names(handle.read(), patterns)
    committed = {name for _, name in declared_names(committed_text(root, relative), patterns)}
    return [(line, name) for line, name in current if name not in committed]


def _unconventional(declarations: list, language: str) -> list:
    matchers = conventional(language)
    return [(line, name) for line, name in declarations if not is_conventional(name, matchers)]


def _duplicates(declarations: list, entries: list, relative: str) -> list:
    first = {}
    for normalized, name, path, line in entries:
        if path != relative:
            first.setdefault(normalized, (name, path, line))
    lines = []
    for line, name in declarations:
        existing = first.get(normalize(name))
        if existing:
            lines.append(f"{line}\t{name}\t{existing[0]}\t{existing[1]}:{existing[2]}")
    return lines


def check(path: str) -> list:
    absolute = os.path.realpath(path)
    language = lang_registry_read.language_for_path(absolute)
    patterns = lang_registry_read.symbol_patterns(language)
    root = repository_root(absolute) if patterns else ""
    if not root:
        return []
    relative = os.path.relpath(absolute, root)
    declarations = _unconventional(_new_declarations(root, relative, patterns), language)
    if not declarations:
        return []
    return _duplicates(declarations, build_map(root), relative)


def map_lines(given_root: str) -> list:
    root = repository_root(given_root)
    if not root:
        return [f"not mapped: {given_root} is not a git repository"]
    lines = ["\t".join(str(field) for field in entry) for entry in build_map(root)]
    for language in lang_registry_read.languages():
        if not lang_registry_read.symbol_patterns(language):
            lines.append(f"not mapped: {language} (declares no symbol_patterns)")
    return lines


COMMANDS = {"check": check, "map": map_lines}


def main(argv: list) -> int:
    if len(argv) != 3 or argv[1] not in COMMANDS:
        sys.stderr.write("Usage: reuse_map.py check <file> | map <repo root>\n")
        return 2
    try:
        lines = COMMANDS[argv[1]](argv[2])
    except (OSError, subprocess.SubprocessError, re.error, ValueError):
        return 0
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
