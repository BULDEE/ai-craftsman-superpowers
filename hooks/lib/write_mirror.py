#!/usr/bin/env python3
"""Lay the content a write WOULD produce under a mirror of its workspace.

The one mechanism behind "judge the would-be file": the Claude Code pre-write
gate and the Hermes write gate both place the content here and run the pack
validators on the mirror, so there is one set of detectors and not a fork of
them (the fork read "App" where the pack reads composer.json's psr-4 root,
and an Acme\\ project passed pre-write while post-write refused it).

Reads the hook payload on stdin, prints one line for the shell half:

  MIRROR <relative path>   the would-be file is in the mirror, judge it
  GATE <relative path>     the write edits the gate's own configuration
  UNJUDGED <why>           a write this hook cannot judge and must not wave
  (nothing)                not a write this hook judges

Four payload shapes, three kinds of write. Hermes: `tool_name`
write_file|patch with `args` (plugin hook) or `tool_input` (shell hook),
`path`, `content` or `old_string`/`new_string`/`replace_all`, and `cwd`.
Claude Code: `tool_name` Write|Edit with `tool_input`, `file_path`, `content`
or `old_string`/`new_string`/`replace_all`. Grok 1.0.30: the same two shapes
under its own names, `write` and `search_replace`, the path relative to `cwd`
when the model wrote it so (tests/fixtures/hosts/grok). Codex: `tool_name` apply_patch with
the whole patch in `tool_input.command` (tests/fixtures/hosts/codex), one
patch naming any number of files: the lines above are printed once per file,
and a patch is judged as a whole by the shell half (one refused file refuses
the patch, since the host applies it atomically).

  --list   print one `<op>\t<path>[\t<new path>]` per change (absolute paths,
           op in add|update|delete|move) and nothing else. What the
           config gate and the post-write hook read to know which files a
           call touches without building a mirror.
  --rewrite <mirror> <relative>
           write stdin, byte for byte, over `<mirror>/<relative>`: exit 0
           written, 1 refused because the path would land outside the mirror
           (an absolute path, a `..` component, a link out of it). What the
           pre-write gate lays a fixer's content down with (CR-419).
  --hold <pid>
           create a private mirror under TMPDIR, lay the would-be file in
           it, print `HOLD <own pid> <mirror>`, the lines above and `END`,
           then hold the mirror until SIGTERM (the gate's verdict is in) or
           until process <pid> ends, remove it and print DROPPED. One
           interpreter start where the pre-write gate made three, to make,
           fill and drop one mirror (CR-472). The removal takes the mirror
           and nothing else: a link, or a name that is not a mirror's, is
           left alone. The gate's shell half writes no file itself (CR-422).

Every file this helper writes lands inside the mirror it was given, checked on
the resolved paths before anything is written (`_inside`).

Beside the file, the mirror carries what the engine reads for it: every
`.craft-config.yml`/`.craft-rules.yml` on the ancestor chain, the workspace's
`composer.json`/`package.json` (namespace root, language markers) and its
`.craftsman-baseline.json` (a mark the hook and CI honour must hold at write
time too, or the gate refuses what they let through).

Usage: write_mirror.py <mirror dir>  < payload.json
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import sys
import tempfile
import time

# Every host tool this gate judges, and the kind of write it is: `write`
# carries the whole file (`content`), `edit` carries `old_string`/`new_string`
# over the file on disk, `patch` carries a V4A body naming its own files. The
# name is the host's (a matcher alias in the host maps Claude's Write/Edit to
# it, but the hook receives the host's own name: Grok sent `write` and the
# gate exited 0 in silence, audit of 2026-09-15). Adding a host is one line
# here, never a branch in the shell half.
WRITE_TOOL_KINDS = {
    "Write": "write", "write_file": "write", "write": "write",
    "Edit": "edit", "patch": "edit", "search_replace": "edit",
    "apply_patch": "patch",
}
WRITE_TOOLS = tuple(WRITE_TOOL_KINDS)


def tool_kind(tool: str) -> str:
    """write | edit | patch, or "" for a tool this gate does not judge."""
    return WRITE_TOOL_KINDS.get(tool, "")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    import lang_registry_read
except ImportError:  # pragma: no cover - the helper ships next to this file
    lang_registry_read = None
import v4a_patch


def _pack_markers() -> tuple:
    """The entry markers every loaded pack declares, from the registry.

    A literal list here named five languages' markers and would have missed
    the sixth pack's; the registry is where a pack says what marks its root.
    """
    if lang_registry_read is None:
        return ()
    try:
        return tuple(sorted(lang_registry_read.entry_markers()))
    except Exception:  # noqa: BLE001 - a broken registry must not break the mirror
        return ()


ENGINE_MARKERS = (".git", ".craft-config.yml")
WORKSPACE_MARKERS = ENGINE_MARKERS + _pack_markers()
# The gate's own configuration, refused rather than judged. The names are the
# engine's; a host adds its own paths through CRAFTSMAN_GATE_OWN_PATHS (space
# separated, a trailing slash marks a directory), so this core helper names no
# adapter and the adapter's conclusion gate refuses the same set (its suite
# fails when the two drift). The Claude Code side has its own gate for these
# files (config-protection.sh).
GATE_OWN_NAMES = (".craft-rules.yml", ".craft-config.yml", ".craftsman-baseline.json")


def _host_gate_own() -> tuple:
    entries = os.environ.get("CRAFTSMAN_GATE_OWN_PATHS", "").split()
    paths = tuple(e for e in entries if not e.endswith("/"))
    prefixes = tuple(e for e in entries if e.endswith("/"))
    return paths, prefixes


def _payload() -> dict:
    try:
        payload = json.load(sys.stdin)
    except (ValueError, TypeError):
        return {}
    return payload if isinstance(payload, dict) else {}


def _arguments(payload: dict) -> dict:
    """`tool_input` on the shell wire, `args` from a plugin hook."""
    for key in ("tool_input", "args"):
        value = payload.get(key)
        if isinstance(value, dict):
            return value
    return {}


def _workspace_of(target: str, hint: str) -> str:
    """The nearest marker directory above the target, else the hint, else its own directory."""
    cursor = os.path.dirname(target)
    while True:
        if any(os.path.exists(os.path.join(cursor, marker)) for marker in WORKSPACE_MARKERS):
            return cursor
        parent = os.path.dirname(cursor)
        if parent == cursor:
            break
        cursor = parent
    if hint and os.path.isdir(hint) and (target == hint or target.startswith(hint + os.sep)):
        return hint
    # No marker anywhere above: mirror the whole absolute path, so a rule keyed
    # on a path segment (/Domain/, /Application/) still sees it. Mirroring the
    # file's own directory alone dropped every segment above the file.
    return os.path.abspath(os.sep)


def _touches_gate(relative: str) -> bool:
    if os.path.basename(relative) in GATE_OWN_NAMES:
        return True
    paths, prefixes = _host_gate_own()
    if relative in paths:
        return True
    return any(relative.startswith(prefix) for prefix in prefixes)


def _would_be_content(tool: str, args: dict, target: str) -> str | None:
    if tool_kind(tool) == "write":
        content = args.get("content")
        return content if isinstance(content, str) else None
    old, new = args.get("old_string"), args.get("new_string")
    if not isinstance(old, str) or not isinstance(new, str):
        return None
    try:
        with open(target, encoding="utf-8", errors="replace") as handle:
            current = handle.read()
    except OSError:
        current = ""
    if old and old in current:
        return current.replace(old, new) if args.get("replace_all") else current.replace(old, new, 1)
    # Hermes applies old_string through a chain of fuzzy strategies (whitespace,
    # indentation), so "not in the file" here does not mean "will not apply".
    # An unjudged mutation is not a pass: judge what the patch adds, which is
    # where a new import or a new literal can only be.
    return new


def _is_v4a(args: dict) -> bool:
    """`mode: patch` with a `patch` body: the V4A form the handler accepts from any model.

    Not parsed here. A V4A body can name several files and carries its own
    hunk grammar; reading it would duplicate Hermes's parser and diverge from
    it. An unread mutation is not a pass: the shell half refuses it and says
    which form to use instead.
    """
    return args.get("mode") == "patch" or isinstance(args.get("patch"), str)


# ---------------------------------------------------------------------------
# One call, many files: the change list every shape is read into
# ---------------------------------------------------------------------------

class Change:
    """One file the call would touch: op add|update|delete|move, its paths, its would-be content.

    `content` is None when the call cannot say what the file will hold (a
    delete, or an update whose hunks did not locate their context and whose
    added lines are judged instead). `judged` is the text the validators see.
    """

    __slots__ = ("op", "path", "new_path", "content")

    def __init__(self, op: str, path: str, new_path: str | None = None, content: str | None = None):
        self.op, self.path, self.new_path, self.content = op, path, new_path, content

    @property
    def destination(self) -> str:
        return self.new_path or self.path


def _absolute(path: str | None, cwd: str) -> str | None:
    if path is None:
        return None
    return path if os.path.isabs(path) or not cwd else os.path.join(cwd, path)


def _current_text(target: str) -> str:
    try:
        with open(target, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def _patch_change(entry: tuple, cwd: str) -> Change:
    """One (op, path, new_path, body) entry as the Change it amounts to.

    Raises ValueError for a hunk that cannot be placed: the caller refuses.
    """
    op, path, new_path, body = entry
    target, new_target = _absolute(path, cwd), _absolute(new_path, cwd)
    if op == "add":
        # Patch lines are lines: the file ends with a newline, and a validator
        # reading it with `while read` sees the last one too (review, F1).
        return Change("add", target, None, "\n".join(body) + "\n" if body else "")
    if op == "delete":
        return Change("delete", target)
    applied = v4a_patch.apply_hunks(_current_text(target), body)
    if applied is None:
        raise ValueError(f"a hunk of Update File {path} does not match the file as it is; re-read it and rewrite the patch")
    return Change(op, target, new_target, applied)


def _patch_changes(command: str, cwd: str) -> list:
    """Every file a Codex apply_patch would touch, with its would-be content."""
    return [_patch_change(entry, cwd) for entry in v4a_patch.parse(command)]


def _patch_paths(command: str, cwd: str) -> list:
    """The same files with no content: what a reader AFTER the write needs.
    Re-applying the hunks to the file they already changed failed and reported
    a landed, valid edit as "NOT validated" (independent verification,
    2026-09-15)."""
    return [Change(op, _absolute(path, cwd), _absolute(new_path, cwd))
            for op, path, new_path, _body in v4a_patch.parse(command)]


def _patch_changes_of(payload: dict, args: dict, paths_only: bool) -> list:
    command = args.get("command")
    if not isinstance(command, str):
        return []
    cwd = str(payload.get("cwd") or "")
    return _patch_paths(command, cwd) if paths_only else _patch_changes(command, cwd)


def _target_path(path: str, cwd: str) -> str:
    """A relative path is relative to the session's working directory, when it has one."""
    return path if os.path.isabs(path) or not cwd else os.path.join(cwd, path)


def changes_of(payload: dict, paths_only: bool = False) -> list:
    """The change list of any payload shape this helper reads; [] when it reads none.

    `paths_only` names the files without computing their would-be content:
    the post-write listing, where the files are already on disk.
    """
    args = _arguments(payload)
    tool = payload.get("tool_name") or ("Edit" if "old_string" in args else "Write")
    if not tool_kind(tool):
        return []
    if _is_v4a(args):
        # Hermes's `mode: patch` body is not read here; a lister that returned
        # nothing let the config gate pass it (independent verification, 2026-09-15).
        raise ValueError("a V4A patch (mode: patch / patch) is not read by the write gate; use write_file or a replace-mode patch")
    if tool_kind(tool) == "patch":
        return _patch_changes_of(payload, args, paths_only)
    path = args.get("path") or args.get("file_path")
    if not path:
        return []
    target = _target_path(str(path), str(payload.get("cwd") or ""))
    return [Change("update" if tool_kind(tool) == "edit" else "add", target, None, _would_be_content(tool, args, target))]


def _inside(mirror: str, relative: str) -> str | None:
    """`<mirror>/<relative>` resolved, or None when it would land anywhere else.

    The gate writes only inside the mirror it made. An absolute path, a `..`
    component, the mirror itself or a link resolving out of it is refused,
    never followed: the Claude plugin directory refuses a hook script that
    could write outside its own scratch space, its own file included (CR-419).
    """
    if not relative or os.path.isabs(relative) or os.pardir in relative.split(os.sep):
        return None
    root = os.path.realpath(mirror)
    destination = os.path.realpath(os.path.join(root, relative))
    if destination == root or os.path.commonpath([root, destination]) != root:
        return None
    return destination


def _place(mirror: str, workspace: str, relative: str, content: str) -> bool:
    """The would-be file, and every rule file the engine would read for it.

    `rules_severity_for_file` walks up from the file's own directory, so a
    directory `.craft-rules.yml` that relaxes a rule (differentiator 2) must
    be in the mirror too, or the write gate blocks what CI and the hooks let
    through: the exact disagreement the parity suite exists to refuse.
    False, with nothing written, for a file that would land outside the mirror.
    """
    destination = _inside(mirror, relative)
    if destination is None:
        return False
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    with open(destination, "w", encoding="utf-8") as handle:
        handle.write(content)
    for directory in _ancestors(os.path.dirname(relative)):
        _copy_rules(workspace, mirror, directory)
    _copy_roots(workspace, mirror)
    return True


def _rewrite(mirror: str, relative: str) -> int:
    """Stdin, byte for byte, over `<mirror>/<relative>`: 0 written, 1 refused."""
    destination = _inside(mirror, relative)
    if destination is None:
        sys.stderr.write(f"write_mirror: {relative!r} is not inside the mirror, nothing written\n")
        return 1
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    with open(destination, "wb") as handle:
        handle.write(sys.stdin.buffer.read())
    return 0


def _ancestors(directory: str) -> list:
    """The directory and every one above it up to the workspace root ("")."""
    chain = [directory]
    while directory:
        directory = os.path.dirname(directory)
        chain.append(directory)
    return chain


# What a validator or a mark reads at the root for any file under it: the
# packs' entry markers (a namespace root, a language marker) and the mark.
ROOT_FILES = _pack_markers() + (".craftsman-baseline.json",)


def _copy_roots(workspace: str, mirror: str) -> None:
    """The workspace files a validator or a mark reads for any file under it.

    A file the patch itself writes is the patch's version, not the workspace's:
    a patch moving the PSR-4 root in composer.json AND adding a Domain
    violation was judged with the old root (challenge review of e2acf22, F2).
    """
    for name in ROOT_FILES:
        source = os.path.join(workspace, name)
        destination = os.path.join(mirror, name)
        if os.path.isfile(source) and not os.path.exists(destination):
            shutil.copy(source, destination)


def _copy_rules(workspace: str, mirror: str, directory: str) -> None:
    for name in (".craft-config.yml", ".craft-rules.yml"):
        source = os.path.join(workspace, directory, name)
        destination = os.path.join(mirror, directory, name)
        if os.path.isfile(source) and not os.path.exists(destination):
            shutil.copy(source, destination)


def _resolve(path: str, hint: str) -> tuple:
    """(target, workspace, relative). A relative path with no cwd to resolve it against is refused.

    Never the process cwd: in gateway mode that is the Hermes process's
    directory, not the task's, and a mirror built there judges the wrong tree
    with the wrong project's rules.
    """
    if not os.path.isabs(path):
        if not hint:
            return None, None, None
        path = os.path.join(hint, path)
    target = os.path.realpath(path)
    workspace = _workspace_of(target, os.path.realpath(hint) if hint else "")
    return target, workspace, os.path.relpath(target, workspace)


UNJUDGED_RELATIVE = "UNJUDGED a relative path with no workspace to resolve it against; write an absolute path"
UNJUDGED_OUTSIDE = "UNJUDGED the would-be file resolves outside the gate's scratch copy, so it cannot be judged: "


def _tool_of(payload: dict, args: dict) -> str:
    tool = payload.get("tool_name") or ""
    if tool:
        return tool
    # A Claude Code payload with no tool name (the suites build them that
    # way): the fields say which write it is.
    return "Edit" if "old_string" in args else "Write"


def _changes_or_line(payload: dict, tool: str, args: dict, hint: str) -> tuple:
    """(changes, "") or ([], <line to print>) for a call the mirror cannot judge."""
    if _is_v4a(args):
        return [], "UNJUDGED a V4A patch (mode: patch) is not read by the write gate; use write_file or a replace-mode patch (old_string/new_string)"
    if tool_kind(tool) == "patch":
        try:
            return changes_of(payload), ""
        except ValueError as error:
            return [], f"UNJUDGED the apply_patch body could not be read ({error}); rewrite the patch"
    path = args.get("path") or args.get("file_path")
    if not path:
        return [], ""
    if not os.path.isabs(str(path)) and not hint:
        return [], UNJUDGED_RELATIVE
    return changes_of(payload), ""


def _mirror_roots(mirror: str, resolved: list) -> dict:
    """One mirror root per workspace. Two packages of a monorepo each holding
    src/example.ts landed on the same mirror path and the second overwrote the
    first (review, F5); a single workspace keeps the plain form the Hermes gate
    reads."""
    workspaces = sorted({workspace for _, _, workspace, _ in resolved})
    if len(workspaces) == 1:
        return {workspaces[0]: mirror}
    return {workspace: os.path.join(mirror, f"ws{number}") for number, workspace in enumerate(workspaces)}


def _resolved_changes(payload: dict) -> tuple:
    """(resolved, "") or ([], <line to print>): each change with its target, workspace and relative path."""
    args = _arguments(payload)
    tool = _tool_of(payload, args)
    if not tool_kind(tool):
        return [], ""
    hint = str(payload.get("cwd") or "")
    changes, line = _changes_or_line(payload, tool, args, hint)
    if line or not changes:
        return [], line
    resolved = []
    for change in changes:
        if not os.path.isabs(change.destination) and not hint:
            return [], UNJUDGED_RELATIVE
        resolved.append((change,) + _resolve(change.destination, hint))
    return resolved, ""


def _targets(payload: dict, mirror: str) -> str:
    """`<mirror path>\t<real file>` for each file the gate judged.

    A finding names a mirror path. The pre-write gate records a refused one
    against the real file, and a suffix match picked the wrong package when
    two workspaces of one patch held the same relative path (review CR-300).
    The same resolution as the placement, so the two never disagree.
    """
    resolved, _ = _resolved_changes(payload)
    roots = _mirror_roots(mirror, resolved)
    return "\n".join(
        os.path.relpath(os.path.join(roots[workspace], relative), mirror) + "\t" + target
        for change, target, workspace, relative in resolved
        if change.content is not None and not _touches_gate(relative))


def _placement(payload: dict, mirror: str) -> str:
    """The lines the shell half reads, or "" for a call this gate does not judge."""
    resolved, line = _resolved_changes(payload)
    if line or not resolved:
        return line
    roots = _mirror_roots(mirror, resolved)
    lines = []
    for change, target, workspace, relative in resolved:
        if _touches_gate(relative):
            lines.append("GATE " + relative)
            continue
        if change.content is None:
            continue
        if not _place(roots[workspace], workspace, relative, change.content):
            return UNJUDGED_OUTSIDE + relative
        lines.append("MIRROR " + os.path.relpath(os.path.join(roots[workspace], relative), mirror))
    return "\n".join(lines)


def _listing(payload: dict) -> str:
    try:
        changes = changes_of(payload, paths_only=True)
    except ValueError as error:
        return "UNREADABLE\t" + str(error)
    # Real paths: a symlink `alias.ts` pointing at .craft-rules.yml listed as
    # alias.ts, and the config gate read its basename and let the write
    # through it (challenge review of e2acf22, F1). The mirror already judges
    # the resolved target; the listing names it too.
    rows = []
    for change in changes:
        row = change.op + "\t" + os.path.realpath(change.path)
        if change.new_path:
            row += "\t" + os.path.realpath(change.new_path)
        rows.append(row)
    return "\n".join(rows)


MIRROR_PREFIX = "craftsman-pre-write."


# How often a holder looks whether the process it outlives is still there,
# for the one case no SIGTERM comes: a gate killed before its exit actions.
HOLD_POLL_SECONDS = 0.1


class _Released(Exception):
    """SIGTERM: the gate's verdict is in, the mirror can go."""


def _release(_signum, _frame) -> None:
    raise _Released


def _drop(mirror: str) -> None:
    if os.path.islink(mirror) or not os.path.basename(mirror).startswith(MIRROR_PREFIX):
        return
    shutil.rmtree(mirror, ignore_errors=True)


def _alive(pid: int) -> bool:
    """Whether the gate still runs, asked without a signal.

    Never os.kill(pid, 0): on Windows it does not probe, it ends the target
    through TerminateProcess, and the pid is bash's own, which names some other
    Windows process. getpgid sends nothing. Where it does not exist (Windows)
    the holder cannot ask, so it holds until the gate releases it.
    """
    probe = getattr(os, "getpgid", None)
    if probe is None:
        return True
    try:
        probe(pid)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    return True


def _place_and_hold(mirror: str, pid: int) -> None:
    lines = _placement(_payload(), mirror)
    print(f"HOLD {os.getpid()} {mirror}")
    if lines:
        print(lines)
    print("END", flush=True)
    while _alive(pid):
        time.sleep(HOLD_POLL_SECONDS)


def _say_dropped() -> None:
    try:
        print("DROPPED", flush=True)
    except BrokenPipeError:
        pass


def _hold(pid_text: str) -> int:
    if not pid_text.isdigit() or int(pid_text) < 2:
        return 2
    signal.signal(signal.SIGTERM, _release)
    mirror = ""
    try:
        mirror = tempfile.mkdtemp(prefix=MIRROR_PREFIX)
        _place_and_hold(mirror, int(pid_text))
    except _Released:
        pass
    finally:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        _drop(mirror)
    _say_dropped()
    return 0


# The commands that answer with their exit code alone, and how many arguments
# each takes after its flag. A wrong count exits 2.
_ACTIONS = {"--hold": (_hold, 1), "--rewrite": (_rewrite, 2)}


def _answer(args: list) -> str:
    if args[:1] == ["--list"]:
        return _listing(_payload())
    if args[:1] == ["--targets"] and len(args) > 1:
        return _targets(_payload(), args[1])
    return _placement(_payload(), args[0])


def main() -> int:
    args = sys.argv[1:]
    action, arity = _ACTIONS.get(args[0] if args else "", (None, 0))
    if action is not None:
        return action(*args[1:]) if len(args) == arity + 1 else 2
    line = _answer(args)
    if line:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
