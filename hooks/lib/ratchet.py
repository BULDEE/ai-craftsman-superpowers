#!/usr/bin/env python3
"""Structural ratchet (ADR-0025): per-file metrics and a one-way baseline.

Usage:
  ratchet.py measure <file>
  ratchet.py check <file>... [--baseline FILE] [--tight] [--read-only]
  ratchet.py update <file> [--baseline FILE]
  ratchet.py init [paths...] [--baseline FILE]

Debt can tighten (metrics improve) but never loosen: `check` exits 1 when a
touched file regresses against its committed high-water mark, and `update`
only ever writes lower values. `check --tight` also exits 1 when the mark is
looser than the file, so a pipeline can require the tightened mark to be
committed rather than trust a hook that only runs after a Write or Edit.
`check` writes the row of a new file (born clean) and moves the row of a
renamed one; `check --read-only` judges the same way and writes nothing, which
is how a pipeline runs it on a checkout's tracked mark.

`complexity` counts decision points (branch keywords, boolean operators,
ternaries) inside the WORST function span of the file, so extracting a method
lowers the score. Raw indentation is deliberately not part of it: it reflects
the formatter, not the structure.

Zero dependency, single pass, no AST: this runs on every Write/Edit in the AI
loop and in CI from the same code path (zero drift).

Function spans (_body_end). Spans used to run from one header to the next,
which charged every line between them to the earlier function. In a sequential
test script that is the whole file: run_file_changed in tests/core/test-hooks.sh
is 7 lines and was measured at 600, and a function inserted above a block of
regex constants took their keywords into its own complexity. Both numbers then
look like debt, and refactoring in response to them is refactoring to flatter a
broken instrument. Brace-delimited bodies close on balance. Indentation-delimited
ones close on the first line indented no deeper than the header. Anything
unresolved falls back to the old bound, so this can only narrow a span, never
widen it.

The project root (project_root). Not `Path.cwd()`. A pipeline that runs
`cd packages/api && craftsman-ci src`, or a hook fired while the shell sat in a
subdirectory, looked for the baseline in that subdirectory, found none, and
reported every recorded violation as new: the exact failure this file exists to
prevent, silently. A pinned anchor answers for everything; otherwise the walk
starts where the caller says, which is the file's own directory when there is a
file. An existing baseline wins over the repository root, so a package that
marked its own state keeps it, and cwd is the last resort for a directory
outside any repository. `check` and `update` start that walk at each file they
judge, never at the shell's directory: a hook fired from a checkout on a file
in a worktree nested inside it keyed that file against the OUTER checkout and
wrote it into the outer mark (issue 179). A worktree's `.git` is a file, and
it ends the walk like a directory does. Whatever chose the anchor (the file's
repository, cwd, CRAFTSMAN_PROJECT_ROOT or --baseline), a key never crosses a
`.git` below it into another checkout (CR-429). A file outside any repository is
still anchored on cwd. A file git ignores in its own
repository is never born clean: a row for it would land in a tracked mark.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from literal_blanker import SYNTAXES, blank  # noqa: E402
try:
    import lang_registry_read
except ImportError:
    lang_registry_read = None


# Reading a file costs roughly five times its size in memory once split into
# lines. A hostile repository can ship a 1 GB "source" file, and this runs on
# every write: anything past this size is not code worth measuring.
MAX_SOURCE_BYTES = 2 * 1024 * 1024
# The baseline is repo-supplied too, and it is parsed on every write.
MAX_BASELINE_BYTES = 8 * 1024 * 1024
BASELINE_NAME = ".craftsman-baseline.json"
RATCHETED_METRICS = ["complexity", "max_fn_lines", "ignores"]

# Measured by `measure`, never recorded in a mark (CR-288). On this repository
# 270 of 473 budget raises moved file_lines alone, and only 15% touched a
# function-level metric of production code: a file that grows with a feature
# is not debt, and LOC001, the rule that owns file length, is advisory for
# good. A row from an older baseline loses them on its next update.
RETIRED_METRICS = ("file_lines", "fan_out")

# The version of the ruler, written into every mark it takes.
#
# Instrument 1 counted control keywords inside strings and comments, and FN_RE
# matched a `def` inside a docstring, so a function whose docstring held one
# had its span cut short. Instrument 2 blanks literals first. The two do not
# agree on an untouched file, and not in one direction: the docstring case
# measured complexity 0 and max_fn_lines 4 under the old ruler and 5 and 17
# under the new one. Compared blindly, `check` reported `RATCHET001 complexity
# 0 -> 5` on a file nobody had edited, and a plugin upgrade put CI in the red
# with no change in the code.
#
# So a mark taken by an older instrument is not a mark. It is re-taken on the
# next touch, the way a file with no mark is, and `check` says so on stderr
# rather than judging the present with a ruler that no longer exists. ADR-0025
# left versioning unaddressed; this is the case that required it.
#
# Instrument 3 (CR-288) finds a body whose brace opens on the line after the
# header (PSR-12 methods) or after a signature over several lines; instrument
# 2 closed such a function on its brace and measured complexity 0.
RATCHET_INSTRUMENT = 3


def _mark_is_current(entry) -> bool:
    return isinstance(entry, dict) and entry.get("instrument") == RATCHET_INSTRUMENT

CONTROL_WORDS = (
    "if|elif|elseif|else|for|foreach|while|switch|case|catch|do|try|return|match"
)

BRANCH_RE = re.compile(
    r"\b(?:if|elif|elseif|for|foreach|while|case|catch|when)\b|&&|\|\||\s\?\s"
)
IMPORT_RE = re.compile(
    r"^\s*(?:use\s+[A-Z][\w\\]+|import\s+.+?from\s+['\"][^'\"]+['\"]|"
    r"import\s+[\w.]+|from\s+[\w.]+\s+import|require\s+['\"][^'\"]+['\"]|"
    r"source\s+\S+)"
)
# `export` and `export default` are prefixes too. Without them a TypeScript
# module's every function was invisible to the span finder, and the only
# matches came from the word `function` inside its comments: blanking those
# comments left the file as one 267-line span and a max_fn_lines that meant
# nothing in either direction.
FN_RE = re.compile(
    r"^\s*(?:export\s+(?:default\s+)?)?"
    r"(?:public\s+|private\s+|protected\s+|static\s+|async\s+|final\s+|abstract\s+)*"
    r"(?:function\s+\w+|def\s+\w+|const\s+\w+\s*=[^=]*=>|"
    r"(?!(?:" + CONTROL_WORDS + r")\b)\w+\s*\([^)]*\)\s*\{)"
)
IGNORE_RE = re.compile(r"craftsman-ignore:")

# Comments and string literals are blanked, delimiters and everything else
# kept, by the engine's one blanker (literal_blanker.py) under the grammar the
# file's pack names in `literal_syntax`. A file whose pack declares none is
# measured raw, the convention `metrics_dialect` already follows.
#
# The point is not tidiness. `BRANCH_RE` matched `for` anywhere on a line, so
# `logger.info("retrying if the lock is free")` carried two decision points and
# rewording a log message moved a file's complexity. RATCHET001 refuses a file
# whose complexity rose above its mark, so prose could fail a build. The other
# direction is worse: a reworded message could LOWER the number, `update` would
# write that as the new mark, and a real branch added later would fit under a
# budget nobody earned. What the named grammars blank is part of the
# instrument: changing it means a new RATCHET_INSTRUMENT.

# Which grammar a file uses is the pack's answer too, through the registry. An
# extension table lived here for one commit and was refused on review: it is
# the rule in CLAUDE.md that the engine holds no list of languages, and the
# second time this file had broken it.
def _literal_syntax_of(path: Path) -> str:
    try:
        from lang_registry_read import literal_syntax_for_path
    except ImportError:
        return ""
    try:
        return literal_syntax_for_path(str(path))
    except Exception:
        return ""


# Which files are ratcheted is the loaded packs' answer. The literal set this
# replaces named five extensions, so a project whose pack shipped a sixth got
# no regression guard at all while the doctrine advertised one. An empty set is
# the honest answer when no pack is loaded: ratcheting a file nobody claims
# would compare it against a baseline nothing else maintains.
#
# Placed below the regex constants on purpose. complexity is measured per
# function span, a span running from one def to the next, so a function
# inserted above CONTROL_WORDS takes the keyword alternation into its own span
# and scores 13 phantom decision points.
def supported_extensions() -> set:
    if lang_registry_read is None:
        return set()
    return lang_registry_read.known_extensions()


def _indent_of(line: str) -> int:
    return len(line) - len(line.lstrip())


def _body_end(lines, start: int, limit: int) -> int:
    """First line past the function body that opens at `start` (see the module docstring)."""
    opening, signature_end = _body_opening(lines, start, limit)
    if opening is not None:
        depth = sum(line.count("{") - line.count("}") for line in lines[start:opening + 1])
        return _brace_end(lines, opening, limit, depth)
    return _indent_end(lines, start, limit, signature_end)


# Where the body opens: the line whose `{` is not closed on it, found on the
# header, after a signature whose parentheses run over several lines, or alone
# on the line after it. PSR-12 puts a method's brace on its own line, and a
# finder that looked at the header only fell back to indentation and closed
# the method on that brace: every PSR-12 method measured complexity 0 over one
# line (CR-288). With no brace, the signature's last line is returned so the
# indentation scan starts past it, not on a continuation line.
def _body_opening(lines, start: int, limit: int):
    parens = 0
    for index in range(start, limit):
        line = lines[index]
        parens += line.count("(") - line.count(")")
        if line.count("{") > line.count("}"):
            return index, index
        if parens <= 0:
            following = index + 1
            if following < limit and lines[following].lstrip().startswith("{"):
                return following, index
            return None, index
    return None, start


def _brace_end(lines, start: int, limit: int, depth: int) -> int:
    for index in range(start + 1, limit):
        depth += lines[index].count("{") - lines[index].count("}")
        if depth <= 0:
            return index + 1
    return limit


def _indent_end(lines, start: int, limit: int, signature_end: int) -> int:
    base = _indent_of(lines[start])
    for index in range(signature_end + 1, limit):
        line = lines[index]
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if _indent_of(line) <= base:
            return index
    return limit


def _function_spans(lines) -> list:
    """Half-open [start, end) line ranges, one per function body."""
    starts = [index for index, line in enumerate(lines) if FN_RE.match(line)]
    if not starts:
        return [(0, len(lines))]
    bounds = starts + [len(lines)]
    return [
        (bounds[pos], _body_end(lines, bounds[pos], bounds[pos + 1]))
        for pos in range(len(starts))
    ]


def _decision_points(lines) -> int:
    return sum(len(BRANCH_RE.findall(line)) for line in lines)


def measure(path: Path) -> dict:
    """Structural fingerprint of one file: the ratcheted metrics, plus
    file_lines and fan_out for whoever reads `measure` (no mark records them).

    Four of the five are measured on the source with comments and string
    literals blanked, so a rename or a reworded message cannot move them.
    `ignores` is measured on the RAW source, because a craftsman-ignore marker
    lives in a comment by definition: blanking it first would count zero, every
    time, on every file, and the ratchet would stop noticing suppressions
    piling up.
    """
    raw = path.read_text(errors="ignore")
    code = blank(raw, SYNTAXES.get(_literal_syntax_of(path)))
    lines = code.split("\n")
    spans = _function_spans(lines)
    return {
        "path": str(path),
        "complexity": max(_decision_points(lines[start:end]) for start, end in spans),
        "file_lines": len(lines),
        "max_fn_lines": max(end - start for start, end in spans),
        "fan_out": sum(1 for line in lines if IMPORT_RE.match(line)),
        "ignores": sum(1 for line in raw.split("\n") if IGNORE_RE.search(line)),
    }


_PROJECT_ROOT = None


def set_project_root(path: Path) -> None:
    """Pin the anchor for the rest of this process.

    `--baseline path/to/file` names where the mark lives, so it also names what
    the keys inside it are relative to. Without this, a caller that passed an
    explicit baseline wrote keys against one root and read them back against
    another: `init` recorded `sub/deep/Deep.php`, the check looked up
    `deep/Deep.php`, and the ratchet reported nothing at all.
    """
    global _PROJECT_ROOT
    _PROJECT_ROOT = Path(path).resolve()


def _repository_of(start: Path):
    """The nearest `.git` at or above `start`, or None outside any repository."""
    for candidate in [start] + list(start.parents):
        if (candidate / ".git").exists():
            return candidate
    return None


def _nearest_baseline(start: Path, repository: Path):
    """The closest existing baseline between `start` and the repository root.

    Bounded by the repository on purpose. Searching for the baseline before
    finding the `.git` let a stray `.craftsman-baseline.json` in a workspace
    directory or in $HOME outrank the project: this repository's marks were
    written into another tree's file, keyed against an anchor outside it.
    """
    for candidate in [start] + list(start.parents):
        if (candidate / BASELINE_NAME).is_file():
            return candidate
        if candidate == repository:
            break
    return None


def project_root(start=None) -> Path:
    """The directory the baseline is anchored to (see the module docstring)."""
    if _PROJECT_ROOT is not None:
        return _PROJECT_ROOT
    override = os.environ.get("CRAFTSMAN_PROJECT_ROOT")
    if override and Path(override).is_dir():
        return Path(override)
    start = Path(start).resolve() if start is not None else Path.cwd().resolve()
    repository = _repository_of(start)
    if repository is None:
        return start
    return _nearest_baseline(start, repository) or repository


def _baseline_path(args, file_path=None) -> Path:
    if "--baseline" in args:
        explicit = Path(args[args.index("--baseline") + 1])
        set_project_root(explicit.resolve().parent)
        return explicit
    return _anchor_of(file_path) / BASELINE_NAME


# The anchor of one file, computed per file: pinning it with set_project_root
# would judge the second file of `check a b` against the first one's mark. A
# file outside any repository keeps the shell's directory as its anchor, the
# last resort it always was: started at the file, a pipeline run from an
# unversioned project root looked for the mark in `src/` and judged nothing.
def _anchor_of(file_path=None) -> Path:
    if file_path is None or _repository_of(file_path.resolve().parent) is None:
        return project_root()
    return project_root(file_path.resolve().parent)


def _flag_value(args, flag: str) -> str:
    if flag in args:
        position = args.index(flag) + 1
        if position < len(args):
            return args[position]
    return ""


def _flag_operands(args, baseline_file: Path) -> list:
    """Positional arguments, with flag values removed."""
    consumed = set()
    for flag in ("--baseline", "--reason"):
        if flag in args:
            consumed.add(args.index(flag) + 1)
    return [
        arg for position, arg in enumerate(args)
        if not arg.startswith("--")
        and position not in consumed
        and arg != str(baseline_file)
    ]


def _is_measurement(value) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _is_usable(entry) -> bool:
    """A poisoned metric must never reach the comparison in `check`: a string
    there raises TypeError, the caller reads the resulting exit 1 as a
    regression, and because stdout is empty it prints nothing and skips the
    update branch. The ratchet then no-ops forever on that path, silently.

    A missing metric stays legitimate: older baselines predate later metrics
    and `check` already defaults them to the current value.
    """
    if not isinstance(entry, dict) or not isinstance(entry.get("path"), str):
        return False
    return all(_is_measurement(entry[name]) for name in RATCHETED_METRICS if name in entry)


def load_baseline(path: Path) -> dict:
    """Entries keyed by project-relative path, malformed ones dropped one by one.

    Dropping the whole file on a single bad entry is what makes this dangerous
    rather than merely wrong: every touched file then looks new, and the next
    save rewrites the baseline with that one entry, erasing every other
    high-water mark in the repository.

    A symlinked baseline is refused outright, see save_baseline.
    """
    if path.is_symlink() or not path.is_file():
        return {}
    try:
        if path.stat().st_size > MAX_BASELINE_BYTES:
            return {}
        entries = json.loads(path.read_text())
    except (json.JSONDecodeError, OSError):
        return {}
    if not isinstance(entries, list):
        return {}
    return {entry["path"]: entry for entry in entries if _is_usable(entry)}


def save_baseline(path: Path, entries: dict) -> None:
    """One JSON object per line, sorted by path: diffs stay readable.

    Written to a sibling temp file and renamed over the target. A cloned
    repository can ship the baseline as a symlink, and `write_text` would
    follow it and overwrite whatever it points at (~/.claude/settings.json,
    .git/hooks/*, any file the developer can write) on the first edit after
    cloning. os.replace acts on the link itself, never on its target.
    """
    rendered = [
        json.dumps(entries[key], separators=(",", ":"), sort_keys=True)
        for key in sorted(entries)
    ]
    if path.is_symlink():
        print(f"ratchet: {path} is a symlink, replacing it with a regular file", file=sys.stderr)
    handle, temp_name = tempfile.mkstemp(dir=str(path.parent or Path(".")), prefix=".ratchet-")
    try:
        with os.fdopen(handle, "w") as stream:
            stream.write("[\n" + ",\n".join(rendered) + "\n]\n")
        os.replace(temp_name, path)
    except OSError:
        Path(temp_name).unlink(missing_ok=True)
        raise


def _relative(path: Path, anchor=None):
    """Anchor-relative path, or None when the file lives outside the project.

    Outside files are never recorded: an absolute path written into a committed
    baseline leaks local directory structure to everyone who clones the
    repository, and adds entries no teammate can act on. A file under another
    checkout nested below the anchor is outside it too (CR-429).
    """
    base = Path(anchor or project_root())
    try:
        relative = path.resolve().relative_to(base)
    except ValueError:
        return None
    if _crosses_checkout(base, relative.parts):
        return None
    return str(relative)


def _crosses_checkout(base: Path, parts: tuple) -> bool:
    """A `.git` strictly between the anchor and the file: another checkout.

    A worktree, a submodule or a nested clone keys its files against its own
    mark. The anchor itself and the directories above it are not tested.
    """
    return any((base.joinpath(*parts[:depth]) / ".git").exists() for depth in range(1, len(parts)))


def _current_entry(file_path: Path, anchor=None):
    """Measured entry keyed by project-relative path, or None when the file
    lives outside the project. Only the writing paths (check, update, init)
    consult this: `measure` stays a pure read with no project constraint."""
    relative = _relative(file_path, anchor)
    if relative is None:
        return None
    entry = {key: value for key, value in measure(file_path).items() if key not in RETIRED_METRICS}
    entry["path"] = relative
    entry["instrument"] = RATCHET_INSTRUMENT
    return entry


# Dependency and build trees are not the project's code. `ci/craftsman-ci.sh`
# prunes exactly these, and the two halves of one baseline file disagreed: a
# `vendor/acme/lib/Junk.php` carried a structural mark and no rule mark, which
# is a row nobody can act on and a diff nobody can read.
_NOT_THE_PROJECT = frozenset(
    {"vendor", "node_modules", ".git", "dist", "build", "var"}
)


# The prune applies to the path INSIDE the project, never to the absolute one.
# Matched against every segment of the absolute path, `var` skipped every file
# under /var/www, which is where a deployed PHP application lives, and every
# fixture under macOS's /var/folders temp directory: the ratchet measured
# nothing there and said nothing about it.
def _pruned(file_path: Path) -> bool:
    try:
        relative = file_path.resolve().relative_to(project_root(file_path.parent))
    except (ValueError, OSError):
        return False
    return bool(_NOT_THE_PROJECT.intersection(relative.parts[:-1]))


def _skipped(file_path: Path) -> bool:
    if _pruned(file_path):
        return True
    if not file_path.is_file() or file_path.suffix not in supported_extensions():
        return True
    # A size cap alone is not enough: os.path.getsize("/dev/zero") is 0, so a
    # symlink to a character device would sail past it and read forever. Only
    # regular, non-symlinked files are measured.
    if file_path.is_symlink():
        return True
    try:
        stat = file_path.stat()
    except OSError:
        return True
    from stat import S_ISREG
    return not S_ISREG(stat.st_mode) or stat.st_size > MAX_SOURCE_BYTES


def _cmd_measure(args) -> int:
    file_path = Path(args[0])
    if _skipped(file_path):
        return 0
    print(json.dumps(measure(file_path)))
    return 0


# The mark for a path, or None when there is none worth comparing against: a
# mark taken by an older instrument is re-taken, and says so on stderr rather
# than judging the present with a ruler that no longer exists.
def _current_mark_for(entries: dict, path: str):
    known = entries.get(path)
    if known is None:
        return None
    if _mark_is_current(known):
        return known
    print(
        "ratchet: mark for %s was taken by an older instrument, re-marked" % path,
        file=sys.stderr,
    )
    return None


# A renamed file keeps its mark. "Born clean" is right for a file that did
# not exist; a `git mv` is the same file under a new path, and photographing
# it as new adopted whatever state the first write after the rename left it
# in, which is the one loosening the ratchet is built to refuse. The rename is
# read from the index, where `git mv` puts it, so the old row moves to the new
# path and the comparison is made against it. A plain `mv` with no `git add`
# is not visible here and the file is born clean, as before. The repository is
# the file's own, and git's repository-relative paths are mapped back to the
# mark's keys: resolved from the row's key against the shell's directory, the
# rename was found only from the repository root (CR-403).
def _renamed_from(file_path: Path):
    resolved = file_path.resolve()
    repository = _repository_of(resolved.parent)
    if repository is None:
        return None
    try:
        listing = subprocess.run(
            ["git", "-C", str(repository), "diff", "--cached", "--name-status", "-M"],
            capture_output=True, text=True, check=False, timeout=5,
        ).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    target = resolved.relative_to(repository).as_posix()
    for line in listing.splitlines():
        fields = line.split("\t")
        if len(fields) == 3 and fields[0].startswith("R") and fields[2] == target:
            return _relative(repository / fields[1], _anchor_of(file_path))
    return None


# A path git ignores is not the project's code: a scratch directory, or a
# worktree nested in the checkout. Born clean would write its row into a
# tracked mark (issue 179). A question git cannot answer is not a yes: the file
# is then born clean, as before. Tracked files are never reported ignored.
def _ignored(file_path: Path) -> bool:
    resolved = file_path.resolve()
    repository = _repository_of(resolved.parent)
    if repository is None:
        return False
    try:
        verdict = subprocess.run(
            ["git", "-C", str(repository), "check-ignore", "-q", "--", str(resolved)],
            capture_output=True, check=False, timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    return verdict.returncode == 0


def _mark_moved_from_rename(entries: dict, path: str, file_path: Path):
    old_path = _renamed_from(file_path)
    if old_path is None or old_path not in entries:
        return None
    moved = dict(entries.pop(old_path))
    moved["path"] = path
    entries[path] = moved
    return _current_mark_for(entries, path)


# Inert until the project opts in: a new row for an unmarked file is right
# inside an existing mark (born clean), a new mark file is an opt-in nobody
# made. `check` used to create one next to the file, and the hooks hid that
# behind a gate on the shell's directory, which is how a hook fired from a
# subdirectory skipped the ratchet of a marked project entirely.
def _no_mark(baseline_file: Path) -> bool:
    return not baseline_file.is_file()


# The mark a check compares against when the path has no current row: the
# row of the path it was renamed from (moved), else none, in which case the
# file is born clean and its current measure becomes the row. Either way the
# entries changed, and the caller decides whether they are saved.
def _mark_moved_or_born(entries: dict, current: dict, file_path: Path):
    known = _mark_moved_from_rename(entries, current["path"], file_path)
    if known is None:
        entries[current["path"]] = _retaken(entries.get(current["path"]), current)
    return known


# A new ruler re-takes the numbers, never the rest of the row. Replacing the
# whole row dropped its reason and the rule baseline's `rules` counts, which
# share it: an instrument bump made every inherited rule finding block again.
def _retaken(previous, current: dict) -> dict:
    kept = {}
    if isinstance(previous, dict):
        kept = {
            key: value for key, value in previous.items()
            if key not in RATCHETED_METRICS and key not in RETIRED_METRICS
        }
    return {**kept, **current}


# Every path given is judged. `check a b` used to measure `a` and exit 0
# whatever `b` held, so a caller passing two files believed both were checked
# (CR-280). One file keeps its output as the hooks parse it; with several, each
# line names its file. Not _flag_operands: it drops an operand spelled like the
# mark, and the pipeline checks every changed file, the mark included.
def _cmd_check(args) -> int:
    values = {args.index("--baseline") + 1} if "--baseline" in args else set()
    paths = [arg for position, arg in enumerate(args) if not arg.startswith("--") and position not in values]
    if not paths:
        print(__doc__, file=sys.stderr)
        return 2
    prefix = len(paths) > 1
    return max(_check_file(Path(path), args, f"{path}: " if prefix else "") for path in paths)


def _check_file(file_path: Path, args, label: str) -> int:
    if _skipped(file_path):
        return 0
    baseline_file = _baseline_path(args, file_path)
    if _no_mark(baseline_file):
        return 0
    entries = load_baseline(baseline_file)
    current = _current_entry(file_path, _anchor_of(file_path))
    if current is None:
        return _unplaced(file_path, args, label)
    if current["path"] not in entries and _ignored(file_path):
        return 0
    known = _current_mark_for(entries, current["path"])
    if known is None:
        known = _mark_moved_or_born(entries, current, file_path)
        _save_unless_read_only(baseline_file, entries, args)
    if known is None:
        return _unmarked(current["path"]) if "--tight" in args else 0
    return _report_check(known, current, args, label)


# A file the anchor cannot place. The hook names no mark, and a write outside
# any project is none of its business. A caller that names the mark asks for a
# verdict against it, and a silent 0 there is how the release gate passed every
# file while it judged a copy of the mark in TMPDIR (CR-410).
def _unplaced(file_path: Path, args, label: str) -> int:
    if "--baseline" not in args:
        return 0
    baseline_file = Path(_flag_value(args, "--baseline"))
    print(f"{label}outside {file_path}: not under {project_root()}, the anchor of {baseline_file}")
    return 1


# The hook writes what a check learned: that is how a session marks a new file
# and moves a renamed one. A pipeline reads a checkout, and a row it writes
# there is a row nobody reviewed, in a tracked file (CR-403).
def _save_unless_read_only(baseline_file: Path, entries: dict, args) -> None:
    if "--read-only" not in args:
        save_baseline(baseline_file, entries)


def _report_check(known: dict, current: dict, args, label: str) -> int:
    regressions = [
        (name, known[name], current[name])
        for name in RATCHETED_METRICS
        if current[name] > known.get(name, current[name])
    ]
    for name, mark, value in regressions:
        print(f"{label}RATCHET001 {name} {mark} -> {value}")
    slack = _slack(known, current) if "--tight" in args else []
    for name, mark, value in slack:
        print(f"{label}slack {name} {mark} -> {value}: run python3 hooks/lib/ratchet.py update {current['path']}")
    return 1 if regressions or slack else 0


# Born clean is right for the hook, which writes the row it just took. A
# pipeline reads a checkout: the row it writes there is never committed, so
# the file stays unmarked on main and every later pull request is born clean
# again.
def _unmarked(path: str) -> int:
    print(f"unmarked {path}: run python3 hooks/lib/ratchet.py check {path} and commit .craftsman-baseline.json")
    return 1


# A mark looser than the file it measures: the improvement happened, the mark
# never heard of it, and the file can grow back to the old number unseen.
def _slack(known: dict, current: dict) -> list:
    return [
        (name, known[name], current[name])
        for name in RATCHETED_METRICS
        if name in known and known[name] > current[name]
    ]


# The tightened row. A mark from an older instrument is replaced, never
# tightened against: a min() between two rulers is a number neither of them
# measured. And the row starts from what it already said, then tightens:
# rebuilding from scratch and copying back the keys this function happens to
# know about is how `reason` was lost once, and how `rules` was lost the day
# it was added. A row carries more than this command owns, and the next key
# added by someone else must not need an edit here to survive.
def _tightened(known: dict, current: dict) -> dict:
    if not _mark_is_current(known):
        return _retaken(known, current)
    tightened = {key: value for key, value in known.items() if key != "path" and key not in RETIRED_METRICS}
    tightened["path"] = current["path"]
    tightened["instrument"] = RATCHET_INSTRUMENT
    for name in RATCHETED_METRICS:
        tightened[name] = min(known.get(name, current[name]), current[name])
    return tightened


def _cmd_update(args) -> int:
    file_path = Path(args[0])
    if _skipped(file_path):
        return 0
    baseline_file = _baseline_path(args, file_path)
    if _no_mark(baseline_file):
        return 0
    entries = load_baseline(baseline_file)
    current = _current_entry(file_path, _anchor_of(file_path))
    if current is None:
        return 0
    # Only `init` creates a row. `update` used to adopt the current measure as
    # the mark of a path that had none, which is how a `git mv` re-marked a
    # file at whatever state the first write after the rename left it in: the
    # one loosening the ratchet is built to refuse.
    known = entries.get(current["path"])
    if known is None:
        return 0
    entries[current["path"]] = _tightened(known, current)
    save_baseline(baseline_file, entries)
    return 0


def _sources_under(root: str) -> list:
    base = Path(root)
    candidates = [base] if base.is_file() else base.rglob("*")
    return [item for item in candidates if not _skipped(item)]


def _iter_sources(roots):
    for root in roots or ["."]:
        yield from _sources_under(root)


# A scoped init is the only way to loosen a budget, and one loosened without a
# stated reason is how a ratchet becomes a rubber stamp: the entry stores
# numbers only, so a reviewer reading the diff sees a figure go up and nothing
# about why. Refuse rather than record it silently. A whole-tree init is the
# adoption path and the --repair rebuild, not a loosening, so it needs none.
def _refuse_silent_loosening(roots) -> None:
    print(
        f"ratchet: refusing to re-photograph {', '.join(roots)} without "
        "--reason.\n"
        "  A scoped init raises budgets, and the entry records numbers only.\n"
        '  Example: ratchet.py init path/to/file.sh --reason "..."',
        file=sys.stderr,
    )


# A whole-tree photograph replaces the baseline: that is the adoption path and
# the --repair rebuild. Explicit paths re-photograph only what was named and
# keep every other row, because scoping a command must narrow what it writes,
# never widen what it deletes.
def _carry_over(entry: dict, previous) -> None:
    """Keep the keys of the previous row that this measure does not produce."""
    if not isinstance(previous, dict):
        return
    for key, value in previous.items():
        if key not in entry and key != "path" and key not in RETIRED_METRICS:
            entry[key] = value


def _photograph_into(entries: dict, roots: list, reason: str) -> int:
    """Overwrite the metrics of each row, keep everything else it carried.

    `init` re-measures on purpose: that is what taking a mark means. What it
    must not do is drop the keys it does not measure. `rules`, written by
    rule_baseline.py into the same row, was silently erased by a later `init`,
    and the only symptom was a gate that started refusing inherited debt again
    weeks after someone recorded it.
    """
    written = 0
    for source in _iter_sources(roots):
        entry = _current_entry(source)
        if entry is None:
            continue
        if reason:
            entry["reason"] = reason
        _carry_over(entry, entries.get(entry["path"]))
        entries[entry["path"]] = entry
        written += 1
    return written


def _cmd_init(args) -> int:
    baseline_file = _baseline_path(args)
    roots = _flag_operands(args, baseline_file)
    reason = _flag_value(args, "--reason").strip()

    # Naming a file re-photographs that one budget, which is the loosening
    # path. Naming a directory photographs a tree, which is adoption or
    # --repair. Only the first needs a stated reason: gating on "any argument"
    # would refuse `init .`, `init src` and `init deep`, the form three test
    # suites already use.
    named_files = [root for root in roots if Path(root).is_file()]
    if named_files and not reason:
        _refuse_silent_loosening(named_files)
        return 2

    entries = {} if not roots else load_baseline(baseline_file)
    written = _photograph_into(entries, roots, reason)
    save_baseline(baseline_file, entries)
    print(f"baseline: {written} files -> {baseline_file} ({len(entries)} rows)")
    return 0


COMMANDS = {
    "measure": _cmd_measure,
    "check": _cmd_check,
    "update": _cmd_update,
    "init": _cmd_init,
}


def main() -> int:
    argv = sys.argv[1:]
    if not argv or argv[0] not in COMMANDS:
        print(__doc__, file=sys.stderr)
        return 2
    command, args = argv[0], argv[1:]
    if command != "init" and not args:
        print(__doc__, file=sys.stderr)
        return 2
    return COMMANDS[command](args)


if __name__ == "__main__":
    sys.exit(main())
