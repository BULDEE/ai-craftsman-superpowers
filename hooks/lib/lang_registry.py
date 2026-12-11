#!/usr/bin/env python3
"""
Language registry builder.

Reads every pack.yml handed to it and emits one flat TSV describing the
languages those packs contribute. The engine holds no list of languages of its
own: adding the fiftieth language is adding a fiftieth pack.

Output, one capability value per line:

    <lang_id>\t<capability>\t<value>\t<pack_dir>

Capabilities are deliberately flat rather than nested so bash 3.2 can query
them with grep and cut. macOS ships bash 3.2, which has no associative arrays,
and a registry the shell cannot read is a registry that gets bypassed by a
literal case statement.

Usage:
    lang_registry.py <pack.yml> [<pack.yml> ...]

Graceful degradation: works without PyYAML, on the subset of YAML that pack
manifests actually use.
"""

from __future__ import annotations

import functools
import os
import re
import sys

# A capability holding several values (emitted as one line each) as opposed to
# a scalar. Anything not listed here is emitted verbatim as a single line.
LIST_CAPABILITIES = (
    "extensions",
    "entry_markers",
    "protected_configs",
    "validators",
    "static_analysis",
    "test_commands",
    # What a test runner may be started behind in this language (a package
    # runner, `poetry run`, `php`): the prefix hooks/post-bash-test-verify.sh accepts
    # before a declared test command, then strips to compare two runs.
    "test_launchers",
    # POSIX ERE matched against each line a passing test run printed: a line
    # that says no test ran (a script that only echoes, every test skipped,
    # zero assertions) keeps that run from granting verification evidence.
    # Read by hooks/post-bash-test-verify.sh (CR-255).
    "empty_run_markers",
    # A regular expression matched against each line a branch adds: what a
    # skipped test looks like in this language. Read by the factory's gate
    # (packs/factory/scripts/factorylib/gate.py), which records the skip for
    # the reviewer and lowers the review confidence.
    "test_skip_markers",
    # POSIX ERE that finds a free-standing function declaration on one line,
    # its name in the highest-numbered group, `\t` standing for a tab. Read by
    # hooks/lib/reuse_map.py, which warns (REUSE001) when a write declares a
    # name the project already holds. Dialect checked in _index_symbol_patterns.
    "symbol_patterns",
    # A Python regular expression matched with re.fullmatch against the raw
    # name a symbol pattern captured, case-sensitive: a name the language or
    # its test runner makes every file declare (`main`, `Test([^a-z].*)?`).
    # Read by hooks/lib/reuse_map.py, which leaves such a name out of both the
    # new declarations and the map. Only Python reads it, so only
    # re.compile is checked (_index_conventional_names).
    "conventional_names",
    # Python regular expressions read by hooks/lib/domain_primitive.py, which
    # warns (PRIM001) when a domain write adds a bare scalar member beside the
    # types the domain already declares. domain_type_patterns runs over a whole
    # file with re.MULTILINE, one match per type of its own, named by the group
    # `type`, its span being that type's declaration. scalar_member_patterns
    # runs over one line, one match per member typed with a bare scalar, groups
    # `member` and `scalar`. Groups checked in _index_named_patterns.
    "domain_type_patterns",
    "scalar_member_patterns",
    "supersedes",  # <tool>=<RULE>,... see precedence_defers in precedence.sh
    # <RULE>=<script>, the script relative to the pack directory: what rewrites
    # a write whose one blocking finding is RULE. Read by hooks/pre-write-check.sh
    # through lang_fixer. Paths checked in _index_fixers.
    "fixers",
    # One `|`-separated string per entry, read by hooks/lib/tooling_detect.py:
    # quality_tooling `<needle>|<label>|<report command>`, quality_suggestions
    # `<label>|<install page>`, security_tooling `<tool>|<command or install page>|<catches>`,
    # quality_configs `<file>|<label>|<report command>` (the file's presence at
    # the project root declares the tool, so <file> is a bare file name). Field
    # counts checked in _index_tooling against TOOLING_FIELDS.
    "quality_tooling",
    "quality_suggestions",
    "security_tooling",
    "quality_configs",
)

SCALAR_CAPABILITIES = (
    "lsp",
    "metrics_dialect",
    "literal_syntax",  # which comment and string syntax a file uses, see literal_blanker.py
    # The longest function this language tolerates in production code, the number
    # its own rule states (SH002 30, PY002 25). Absent means the pack states no
    # limit and the debt gate says so instead of judging with a borrowed one.
    "debt_function_lines",
)

# The grammars the ratchet's blanker knows. A closed set, refused at compile
# time when a manifest names one outside it, for the same reason `supersedes`
# is checked here: an open declaration (`quotes: ["'"]` on Rust) would
# reproduce the lifetime bug with nothing to refuse it, while a name can be.
KNOWN_LITERAL_SYNTAXES = (
    "hash",            # `#` comments, single and double quotes: shell
    "hash-triple",     # hash plus triple quotes: Python
    "slash",           # `//`, `/* */`, single and double quotes: C, Java
    "slash-template",  # slash plus multi-line backtick templates, JSX text: TS, JS
    "slash-raw",       # slash plus raw backtick strings and runes: Go
    "slash-double",    # slash plus double quotes only, `'` is a lifetime: Rust
    "both",            # hash and slash comments, heredoc and nowdoc: PHP
)

KNOWN_CAPABILITIES = LIST_CAPABILITIES + SCALAR_CAPABILITIES

# How many `|`-separated fields an entry of each tooling capability holds.
TOOLING_FIELDS = {
    "quality_tooling": 3,
    "quality_suggestions": 2,
    "security_tooling": 3,
    "quality_configs": 3,
}

# The named groups each Python-only pattern capability must hold: the reader
# takes the type, the member and its scalar from them, never from a position.
NAMED_PATTERN_GROUPS = {
    "domain_type_patterns": ("type",),
    "scalar_member_patterns": ("member", "scalar"),
}

_KEY_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$")

# Tokens one of the two consumers of a symbol pattern reads differently or not
# at all: grep -E has no Perl classes and no group extensions, so a pattern
# using one would match in Python and silently never in the hook's pre-check.
_SYMBOL_PATTERN_FORBIDDEN = ("\\s", "\\S", "\\b", "\\B", "\\w", "\\W", "\\d", "\\D", "(?")


def _unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


def _split_inline_list(value: str) -> list[str]:
    value = value.strip()
    if value.startswith("[") and value.endswith("]"):
        value = value[1:-1]
    return [_unquote(part) for part in value.split(",") if _unquote(part)]


def _parse_with_pyyaml(path: str) -> dict:
    import yaml

    with open(path, "r") as handle:
        return yaml.safe_load(handle) or {}


class _FallbackReader:
    """
    Minimal reader for the `languages:` block without PyYAML.

    Handles both forms a manifest may use for a capability value: an inline
    list (`extensions: [dart]`) and a block sequence. The hand-rolled reader in
    pack-loader.sh only ever handled the inline form, which silently produced
    empty packs for anyone writing idiomatic YAML.

    Indentation decides what a `- ` opens, because nothing else can. Telling a
    new entry from an item of a block sequence by "is a key pending" made a
    trailing `supersedes:` swallow the entry after it, and that entry's
    `extensions` overwrote the previous one's: a language silently stopped
    claiming its own files, on every machine without PyYAML.
    """

    def __init__(self) -> None:
        self.languages: list[dict] = []
        self._current: dict | None = None
        self._pending_key: str | None = None
        self._in_languages = False
        self._entry_indent: int | None = None

    def feed(self, raw: str) -> None:
        line = raw.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#"):
            return
        if re.match(r"^[A-Za-z_]", line):
            self._enter_top_level(line)
            return
        if self._in_languages:
            self._read_entry_line(line)

    def result(self) -> list[dict]:
        self._close_current()
        return self.languages

    def _enter_top_level(self, line: str) -> None:
        self._close_current()
        self._in_languages = line.startswith("languages:")
        self._pending_key = None
        self._entry_indent = None

    def _close_current(self) -> None:
        if self._current:
            self.languages.append(self._current)
        self._current = None

    def _is_sequence_item(self, indent: int) -> bool:
        deeper = self._entry_indent is not None and indent > self._entry_indent
        return bool(self._pending_key) and self._current is not None and deeper

    def _read_entry_line(self, line: str) -> None:
        indent = len(line) - len(line.lstrip(" "))
        stripped = line.strip()
        if not stripped.startswith("-"):
            if self._current is not None:
                self._read_key_value(stripped)
            return
        rest = stripped[1:].strip()
        if self._is_sequence_item(indent):
            self._current.setdefault(self._pending_key, []).append(_unquote(rest))
            return
        self._close_current()
        self._current = {}
        self._entry_indent = indent
        self._pending_key = None
        if rest:
            self._read_key_value(rest)

    def _read_key_value(self, stripped: str) -> None:
        match = _KEY_RE.match(stripped)
        if not match or self._current is None:
            return
        key, value = match.group(1), match.group(2).strip()
        if not value:
            self._pending_key = key
            self._current.setdefault(key, [])
            return
        self._pending_key = None
        if value.startswith("["):
            self._current[key] = _split_inline_list(value)
        else:
            self._current[key] = _unquote(value)


def _parse_languages_fallback(path: str) -> list[dict]:
    reader = _FallbackReader()
    with open(path, "r") as handle:
        for raw in handle:
            reader.feed(raw)
    return reader.result()


def _languages_of(path: str) -> list[dict]:
    try:
        manifest = _parse_with_pyyaml(path)
    except ImportError:
        return _parse_languages_fallback(path)
    except Exception:
        return []

    languages = manifest.get("languages")
    if not isinstance(languages, list):
        return []
    return [entry for entry in languages if isinstance(entry, dict)]


# craftsman-ignore: WARN-PY001 (wrong: the four parameters are the four TSV columns, wrapping one output row in an object is ceremony)
def _emit(lang_id: str, capability: str, value: str, pack_dir: str) -> None:
    if not value:
        return
    # A tab or newline inside a manifest value would corrupt every downstream
    # cut, so drop the record rather than emit a row that shifts the columns.
    if "\t" in value or "\n" in value:
        return
    sys.stdout.write(f"{lang_id}\t{capability}\t{value}\t{pack_dir}\n")


def _as_list(value) -> list:
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


def _tool_name(spec: str) -> str:
    """What a tool spec resolves to: no directory, no file extension."""
    name = str(spec).strip().split("/")[-1]
    return name.rsplit(".", 1)[0] if "." in name else name


# A tool may not be declared the owner of its own verdicts, and both shapes of
# that loop are readable from the manifest alone. Either the named tool IS one
# of the language's own Level 2/3 adapters, so it would outrank the level it
# belongs to; or the rule id is that tool's own code family (`<tool>NNN`),
# which is the same loop written in the other column. Either way the analyser
# would fall silent because the analyser is present.
#
# The engine holds no list of tools or rules to check this against: the
# contradiction is between two lines of the same manifest.
def _self_superseding(tool: str, rule: str, analysers: list) -> bool:
    name = _tool_name(tool)
    if not name:
        return True
    if any(_tool_name(adapter) == name for adapter in analysers):
        return True
    return rule.rstrip("0123456789").lower() == name.lower()


def _symbol_pattern_problem(pattern: str) -> str:
    """Why a symbol pattern is refused, empty when it is accepted."""
    used = [token for token in _SYMBOL_PATTERN_FORBIDDEN if token in pattern]
    if used:
        return f"which uses {', '.join(used)} that grep -E does not read"
    try:
        groups = re.compile(pattern).groups
    except re.error as error:
        return f"which does not compile ({error})"
    return "" if groups else "which has no group to capture the name"


def _named_pattern_problem(capability: str, pattern: str) -> str:
    """Why a named-group pattern is refused, empty when it is accepted."""
    try:
        groups = re.compile(pattern).groupindex
    except re.error as error:
        return f"which does not compile ({error})"
    missing = [name for name in NAMED_PATTERN_GROUPS[capability] if name not in groups]
    if missing:
        return f"which has no named group {', '.join(missing)}"
    return ""


def _fixer_problem(entry: str) -> str:
    """Why a fixers entry is refused, empty when it is accepted."""
    rule, separator, script = entry.partition("=")
    if not separator or not rule.strip() or not script.strip():
        return "expected <RULE>=<script>"
    if os.path.isabs(script) or ".." in script.split("/"):
        return "whose script is not a path inside the pack"
    return ""


def _tooling_problem(capability: str, entry: str) -> str:
    """Why a tooling entry is refused, empty when it is accepted."""
    fields = TOOLING_FIELDS[capability]
    parts = entry.split("|")
    if len(parts) != fields or any(not part.strip() for part in parts):
        return f"expected {fields} fields separated by |"
    if capability == "quality_configs" and not _bare_file_name(parts[0].strip()):
        return "whose file is not a bare file name at the project root"
    return ""


def _bare_file_name(name: str) -> bool:
    return "/" not in name and name not in (".", "..")


class _Indexer:
    """Carries the cross-manifest state (which language owns which extension)
    so the per-capability helpers stay within the three-parameter budget."""

    def __init__(self) -> None:
        self._owners: dict[str, str] = {}
        self.conflicts = 0
        self._pack_dir = ""

    def index_manifest(self, manifest_path: str) -> None:
        self._pack_dir = os.path.dirname(os.path.abspath(manifest_path))
        for entry in _languages_of(manifest_path):
            self._index_language(entry)

    # A key the engine does not read is refused, by name, and the entry with
    # it: skipping it silently let a pack declare `fake_cap: [x]` with no word
    # said, and a typo in `extensions` would have been a language that
    # validates nothing. The known set is the contract.
    def _refuse_unknown_keys(self, lang_id: str, entry: dict) -> bool:
        unknown = sorted(k for k in entry if k != "id" and k not in KNOWN_CAPABILITIES)
        if not unknown:
            return False
        sys.stderr.write(
            f"craftsman: language '{lang_id}' declares '{', '.join(unknown)}', "
            f"which the engine does not read (known: {', '.join(KNOWN_CAPABILITIES)}); "
            "entry refused\n"
        )
        self.conflicts += 1
        return True

    def _index_language(self, entry: dict) -> None:
        lang_id = str(entry.get("id") or "").strip()
        if not lang_id or self._refuse_unknown_keys(lang_id, entry):
            return
        for capability in KNOWN_CAPABILITIES:
            if capability in entry:
                self._index_capability(lang_id, capability, entry)

    def _index_capability(self, lang_id: str, capability: str, entry: dict) -> None:
        value = entry[capability]
        if capability == "supersedes":
            self._index_supersedes(lang_id, entry)
            return
        checked = self._checked_indexers().get(capability)
        if checked:
            checked(lang_id, value)
            return
        if capability in LIST_CAPABILITIES:
            self._index_list(lang_id, capability, value)
            return
        _emit(lang_id, capability, str(value).strip(), self._pack_dir)

    def _checked_indexers(self) -> dict:
        """The capabilities whose values are checked before they compile."""
        families = ((self._index_tooling, TOOLING_FIELDS), (self._index_named_patterns, NAMED_PATTERN_GROUPS))
        shared = {
            capability: functools.partial(indexer, capability)
            for indexer, capabilities in families
            for capability in capabilities
        }
        return {
            **shared,
            "symbol_patterns": self._index_symbol_patterns,
            "conventional_names": self._index_conventional_names,
            "literal_syntax": self._index_literal_syntax,
            "debt_function_lines": self._index_debt_limit,
            "fixers": self._index_fixers,
        }

    def _index_symbol_patterns(self, lang_id: str, value: object) -> None:
        """A pattern the two consumers would read differently, or one with no
        group to capture the name, is refused by name: the hook's grep and the
        helper's Python would disagree on which lines declare a function."""
        for pattern in (str(item).strip() for item in _as_list(value)):
            problem = _symbol_pattern_problem(pattern)
            if problem:
                sys.stderr.write(
                    f"craftsman: '{lang_id}' declares symbol_patterns '{pattern}', "
                    f"{problem}; entry ignored\n"
                )
                continue
            _emit(lang_id, "symbol_patterns", pattern, self._pack_dir)

    def _index_conventional_names(self, lang_id: str, value: object) -> None:
        """An entry Python does not compile is refused by name: the reuse map
        would otherwise lose the whole map to one bad pattern."""
        for entry in (str(item).strip() for item in _as_list(value)):
            try:
                re.compile(entry)
            except re.error as error:
                sys.stderr.write(
                    f"craftsman: '{lang_id}' declares conventional_names '{entry}', "
                    f"which does not compile ({error}); entry ignored\n"
                )
                continue
            _emit(lang_id, "conventional_names", entry, self._pack_dir)

    def _index_named_patterns(self, capability: str, lang_id: str, value: object) -> None:
        """An entry Python does not compile, or one missing a group its reader
        takes the name from, is refused by name: the domain primitive check
        would otherwise lose every finding of the language to one entry."""
        for entry in (str(item).strip() for item in _as_list(value)):
            problem = _named_pattern_problem(capability, entry)
            if problem:
                sys.stderr.write(
                    f"craftsman: '{lang_id}' declares {capability} '{entry}', "
                    f"{problem}; entry ignored\n"
                )
                continue
            _emit(lang_id, capability, entry, self._pack_dir)

    def _index_fixers(self, lang_id: str, value: object) -> None:
        """An entry that names no rule, no script, or a script outside the pack
        is refused by name: the hook runs what this row points to."""
        for entry in (str(item).strip() for item in _as_list(value)):
            problem = _fixer_problem(entry)
            if problem:
                sys.stderr.write(
                    f"craftsman: '{lang_id}' declares fixers '{entry}', {problem}; entry ignored\n"
                )
                continue
            _emit(lang_id, "fixers", entry, self._pack_dir)

    def _index_tooling(self, capability: str, lang_id: str, value: object) -> None:
        """An entry the detector would split into the wrong fields is refused by
        name: a shifted field would suggest a label as an install command."""
        for entry in (str(item).strip() for item in _as_list(value)):
            problem = _tooling_problem(capability, entry)
            if problem:
                sys.stderr.write(
                    f"craftsman: '{lang_id}' declares {capability} '{entry}', "
                    f"{problem}; entry ignored\n"
                )
                continue
            _emit(lang_id, capability, entry, self._pack_dir)

    def _index_debt_limit(self, lang_id: str, value: object) -> None:
        """A limit that is not a whole number above zero is refused: the gate
        would compare every function against a threshold that means nothing."""
        text = str(value).strip()
        if not text.isdigit() or int(text) < 1:
            sys.stderr.write(
                f"craftsman: '{lang_id}' declares debt_function_lines '{text}', "
                "expected a whole number of lines above zero; entry ignored\n"
            )
            return
        _emit(lang_id, "debt_function_lines", text, self._pack_dir)

    def _index_literal_syntax(self, lang_id: str, declared: object) -> None:
        """A grammar this engine does not know is refused, not passed along:
        the ratchet would measure the file raw and never say so, which is the
        silence the rule against extension literals exists to prevent."""
        value = str(declared).strip()
        if value not in KNOWN_LITERAL_SYNTAXES:
            sys.stderr.write(
                f"craftsman: '{lang_id}' declares literal_syntax '{value}', which this "
                f"engine does not know (known: {', '.join(KNOWN_LITERAL_SYNTAXES)}); "
                f"entry ignored, files measured raw\n"
            )
            return
        _emit(lang_id, "literal_syntax", value, self._pack_dir)

    def _index_supersedes(self, lang_id: str, entry: dict) -> None:
        """Compile-time refusal, so a self-silencing pair never reaches the
        registry the hooks read. Deferring already makes it structurally
        impossible for a Level 2/3 verdict to be held; this is the net under
        it, and it fires at the manifest rather than at runtime."""
        analysers = _as_list(entry.get("static_analysis"))
        for item in _as_list(entry.get("supersedes")):
            tool, separator, rules = str(item).strip().partition("=")
            if not separator:
                continue
            kept = self._keep_claims(tool, rules, analysers)
            if kept:
                _emit(lang_id, "supersedes", f"{tool}={kept}", self._pack_dir)

    def _keep_claims(self, tool: str, rules: str, analysers: list) -> str:
        kept = []
        for rule in (part.strip() for part in rules.split(",")):
            if not rule:
                continue
            if _self_superseding(tool, rule, analysers):
                sys.stderr.write(
                    f"craftsman: '{tool}' cannot supersede '{rule}' - a tool "
                    f"may not outrank its own verdicts; entry ignored\n"
                )
                continue
            kept.append(rule)
        return ",".join(kept)

    def _index_list(self, lang_id: str, capability: str, value) -> None:
        values = value if isinstance(value, list) else [value]
        for item in values:
            item = str(item).strip()
            if capability == "extensions":
                # Only extensions are normalised: a manifest may write `dart`
                # or `.dart`. Stripping the dot from every list turned
                # `.eslintrc.json` into `eslintrc.json`, so a declared protected
                # config silently stopped matching its own filename.
                item = item.lstrip(".")
                if not self._claim(item, lang_id):
                    continue
            _emit(lang_id, capability, item, self._pack_dir)

    def _claim(self, extension: str, lang_id: str) -> bool:
        """Two packs claiming one extension is a user-resolvable configuration
        error, not something to settle silently by load order."""
        owner = self._owners.get(extension)
        if owner and owner != lang_id:
            sys.stderr.write(
                f"craftsman: extension '{extension}' claimed by both "
                f"'{owner}' and '{lang_id}' - disable one pack\n"
            )
            self.conflicts += 1
            return False
        self._owners[extension] = lang_id
        return True


def build(paths: list[str]) -> int:
    indexer = _Indexer()
    for manifest_path in paths:
        if os.path.isfile(manifest_path):
            indexer.index_manifest(manifest_path)
    return 1 if indexer.conflicts else 0


def main() -> int:
    if len(sys.argv) < 2:
        sys.stderr.write("Usage: lang_registry.py <pack.yml> [<pack.yml> ...]\n")
        return 2
    return build(sys.argv[1:])


if __name__ == "__main__":
    sys.exit(main())
