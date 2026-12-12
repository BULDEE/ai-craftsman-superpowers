#!/usr/bin/env python3
"""The next step and the progress of a legacy zone (CR-440), read-only.

COMMAND-TIME ONLY. Never call this from a hook: it ranks hotspots over twelve
months of history and walks the git log of the zone's declaration. It backs
`/craftsman:legacy next`.

Usage:
  legacy_zone.py <directory> [--progress]

The zone is the rules engine's answer, never a second resolver: one bash
process sources rules-engine.sh and answers rules_zone_for_file and
rules_zone_source_for_file for paths it reads on stdin. The marks are the
ratchet's rows (.craftsman-baseline.json), the ranking is hotspot_analysis's,
and a clean threshold is printed only where the project declares one: the
language's debt_function_lines for max_fn_lines, zero for ignores and for
baselined rule findings, none at all for complexity.

"Then" is the baseline committed in the declaration commit: the oldest commit
of the newest unbroken run of versions of the declaring .craft-rules.yml that
say `zone: legacy`. Where git cannot answer, the output says why and prints no
number. Nothing is written: temporary copies of historic files live in a
temporary directory outside the repository, removed on exit.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import hotspot_analysis  # noqa: E402
import lang_registry_read  # noqa: E402
from ratchet import BASELINE_NAME, _repository_of, load_baseline, project_root  # noqa: E402

HERE = Path(__file__).resolve().parent
ENGINE = HERE / "rules-engine.sh"
YAML_PARSER = HERE / "yaml-parser.py"
TIMEOUT = 60
SELECTION = ("selection: files with a gap to a declared threshold, by hotspot rank "
             "(churn x complexity, 12 months), then complexity mark, then path")
NO_THRESHOLD = "no threshold declared"
NO_STEP = "no step: every marked file meets the declared thresholds (complexity has none)"
TEST_PATH_RE = re.compile(r"(^|/)(tests?|spec|__tests__|__mocks__|fixtures?|factories)(/|$)", re.IGNORECASE)
TEST_NAME_RE = re.compile(r"test|spec", re.IGNORECASE)
# The paths arrive on stdin, the engine and the root as positional arguments:
# no value is ever part of the script text.
ENGINE_SCRIPT = (
    'source "$1" && rules_init "$2" || exit 1\n'
    'while IFS= read -r probe; do\n'
    "    printf '%s\\t%s\\n' \"$(rules_zone_for_file \"$probe\")\" \"$(rules_zone_source_for_file \"$probe\")\"\n"
    'done\n'
)
TECHNIQUES = {
    "max_fn_lines": "Extract Function on the longest function",
    "ignores": "resolve one craftsman-ignore marker",
}


class Refusal(Exception):
    """A directory this command does not answer for, with the line that says why."""


class Zone(NamedTuple):
    argument: str
    root: Path
    repository: Path | None
    anchor: Path
    source: Path
    files: dict


# A committed file may hold any byte: decoding replaces what is not UTF-8
# rather than raising, and a zone line or a JSON mark is ASCII either way.
def _completed(command: list, stdin: str = "") -> subprocess.CompletedProcess | None:
    try:
        return subprocess.run(command, input=stdin, capture_output=True, text=True,
                              encoding="utf-8", errors="replace", check=False, timeout=TIMEOUT)
    except (OSError, subprocess.SubprocessError):
        return None


def _git_stdout(repository: Path, *arguments: str) -> str | None:
    result = _completed(["git", "-C", str(repository), *arguments])
    if result is None or result.returncode != 0:
        return None
    return result.stdout


def display(path: Path) -> str:
    relative = os.path.relpath(path)
    return str(path) if relative.startswith("..") else relative


def zones_of(root: Path, probes: list) -> list:
    """(zone, declaring file) per probe, as the rules engine answers them."""
    if not probes:
        return []
    result = _completed(["bash", "-c", ENGINE_SCRIPT, "legacy-zone", str(ENGINE), str(root)],
                        "".join(f"{probe}\n" for probe in probes))
    answers = result.stdout.splitlines() if result and result.returncode == 0 else []
    if len(answers) != len(probes):
        raise Refusal("refused: the rules engine gave no zone verdict")
    return [tuple((answer.split("\t", 1) + [""])[:2]) for answer in answers]


def declaring_file(argument: str, directory: Path, root: Path) -> Path:
    zone, source = zones_of(root, [directory / ".craft-rules.yml"])[0]
    if zone == "clean":
        raise Refusal(f"refused: {argument} is not a legacy zone "
                      f"(clean zone declared by {display(Path(source))})")
    if zone != "legacy":
        raise Refusal(f"refused: {argument} is not a legacy zone (no zone)")
    return Path(source)


def zone_files(directory: Path, anchor: Path, root: Path) -> dict:
    """The marked rows whose file exists under the directory, in the legacy zone."""
    present = {key: row for key, row in load_baseline(anchor / BASELINE_NAME).items()
               if (anchor / key).resolve().is_relative_to(directory)
               and (anchor / key).is_file()}
    probes = [(anchor / key).resolve() for key in present]
    verdicts = zones_of(root, probes)
    return {key: row for (key, row), (zone, _source) in zip(present.items(), verdicts)
            if zone == "legacy"}


def limit_of(key: str) -> int:
    return lang_registry_read.debt_function_lines(lang_registry_read.language_for_path(key))


def rule_counts(row: dict | None) -> dict:
    rules = (row or {}).get("rules")
    if not isinstance(rules, dict):
        return {}
    return {rule: count for rule, count in rules.items() if isinstance(count, int)}


def owed_metrics(key: str, row: dict) -> list:
    """The metrics over a declared threshold, in the fixed order of lowering."""
    found = []
    limit = limit_of(key)
    if limit and row.get("max_fn_lines", 0) > limit:
        found.append("max_fn_lines")
    if row.get("ignores", 0) > 0:
        found.append("ignores")
    owed = sorted((-count, rule) for rule, count in rule_counts(row).items() if count > 0)
    if owed:
        found.append(f"rules {owed[0][1]}")
    return found


def mark_of(row: dict, metric: str) -> int:
    if metric.startswith("rules "):
        return rule_counts(row).get(metric.split(" ", 1)[1], 0)
    return row.get(metric, 0)


def hotspot_ranks(root: Path) -> dict:
    rows = hotspot_analysis.analyze_repo(str(root), "12.month", None)
    return {(root / row["file"]).resolve(): rank for rank, row in enumerate(rows)}


def chosen_file(zone: Zone) -> str | None:
    candidates = [key for key, row in zone.files.items() if owed_metrics(key, row)]
    if not candidates:
        return None
    ranks = hotspot_ranks(zone.root)

    def order(key: str) -> tuple:
        rank = ranks.get((zone.anchor / key).resolve(), len(ranks))
        return rank, -zone.files[key].get("complexity", 0), key

    return min(candidates, key=order)


def normalized(text: str) -> str:
    return re.sub(r"[^a-z0-9]", "", text.lower())


def found_test(repository: Path | None, source: Path) -> str | None:
    listing = _git_stdout(repository, "ls-files", "-z") if repository else None
    if listing is None:
        return None
    own = source.resolve().relative_to(repository).as_posix()
    stem = normalized(source.stem)
    for name in listing.split("\0"):
        base = name.rsplit("/", 1)[-1]
        looks_like_test = TEST_PATH_RE.search(name) or TEST_NAME_RE.search(base)
        if name and name != own and looks_like_test and stem in normalized(base):
            return name
    return None


def zone_line(zone: Zone) -> str:
    return f"zone: {zone.argument} (legacy, declared by {display(zone.source)})"


def technique_of(metric: str) -> str:
    return TECHNIQUES.get(metric) or f"fix one baselined {metric.split(' ', 1)[1]} finding"


def next_step_report(zone: Zone) -> list:
    key = chosen_file(zone)
    if key is None:
        return [NO_STEP]
    row = zone.files[key]
    metric = owed_metrics(key, row)[0]
    lines = [zone_line(zone), SELECTION, f"next step: {key}"]
    test = found_test(zone.repository, zone.anchor / key)
    if test is None:
        return lines + [f"technique: characterization test first (/craftsman:legacy cover {key})",
                        f"expected: no mark moves, the next step lowers {metric}"]
    return lines + [f"test: {test}", f"technique: {technique_of(metric)}",
                    f"expected: {metric} below {mark_of(row, metric)}"]


def repository_path(zone: Zone, path: Path) -> str:
    return path.resolve().relative_to(zone.repository).as_posix()


def committed_copy(zone: Zone, revision: str, workdir: Path) -> Path | None:
    """The file as committed at `<commit>:<path>`, copied into the temporary directory."""
    text = _git_stdout(zone.repository, "show", revision)
    if text is None:
        return None
    handle, name = tempfile.mkstemp(dir=workdir)
    with os.fdopen(handle, "w", encoding="utf-8") as copy:
        copy.write(text)
    return Path(name)


def absent_at(zone: Zone, commit: str, path: str) -> bool:
    """True only when git answers that the commit's tree holds no such file."""
    return _git_stdout(zone.repository, "ls-tree", commit, "--", path) == ""


def zone_at(zone: Zone, commit: str, workdir: Path) -> str | None:
    """The zone a committed version declares, "" for none, None when it cannot be read."""
    relative = repository_path(zone, zone.source)
    copy = committed_copy(zone, f"{commit}:{relative}", workdir)
    if copy is None:
        return "" if absent_at(zone, commit, relative) else None
    parsed = _completed([sys.executable, str(YAML_PARSER), str(copy), "rules"])
    if parsed is None or parsed.returncode != 0:
        return None
    try:
        declared = json.loads(parsed.stdout)
    except json.JSONDecodeError:
        return None
    return declared.get("zone", "") if isinstance(declared, dict) else None


def declaration_commit(zone: Zone, workdir: Path) -> tuple:
    """(commit, short sha, date) of the declaration and None, or None and why it is unknown."""
    relative = repository_path(zone, zone.source)
    history = _git_stdout(zone.repository, "log", "--format=%H %h %cd", "--date=short", "--", relative)
    if history is None:
        return None, f"could not read the history of {relative}"
    declared = None
    for commit, short, date in (entry.split() for entry in history.splitlines() if entry):
        declared_zone = zone_at(zone, commit, workdir)
        if declared_zone is None:
            return None, f"could not read {relative} at {short}"
        if declared_zone != "legacy":
            break
        declared = (commit, short, date)
    return (declared, None) if declared else (None, "the zone declaration is not committed")


def baseline_then(zone: Zone, declared: tuple, workdir: Path) -> tuple:
    """The baseline committed with the declaration, or None and the line that says why."""
    commit, short, _date = declared
    relative = repository_path(zone, zone.anchor / BASELINE_NAME)
    copy = committed_copy(zone, f"{commit}:{relative}", workdir)
    if copy is not None:
        return strict_baseline(copy, short)
    if absent_at(zone, commit, relative):
        return None, f"then: unknown (no {BASELINE_NAME} at {short}, the baseline came after the zone)"
    return None, f"then: unknown (could not read {BASELINE_NAME} at {short})"


def strict_baseline(copy: Path, short: str) -> tuple:
    """The committed baseline, or None and the line that says it cannot be read.

    load_baseline reads a file that is not a JSON list as an empty mark, which
    here would print "then: no mark" for every file of a baseline that exists.
    """
    try:
        entries = json.loads(copy.read_text(encoding="utf-8"))
        loaded = load_baseline(copy) if isinstance(entries, list) else None
    except ValueError:
        loaded = None
    if loaded is None:
        return None, f"then: unknown (could not read {BASELINE_NAME} at {short})"
    return loaded, None


def declaration_lines(zone: Zone, workdir: Path) -> tuple:
    """The header lines on the declaration, and the baseline committed with it."""
    if zone.repository is None:
        return ["declared at: unknown (not a git repository)"], None
    declared, reason = declaration_commit(zone, workdir)
    if declared is None:
        return [f"declared at: unknown ({reason})"], None
    then_baseline, unknown = baseline_then(zone, declared, workdir)
    return [f"declared at: {declared[1]} {declared[2]}"] + ([unknown] if unknown else []), then_baseline


def then_row(then_baseline: dict | None, key: str, row: dict) -> tuple:
    """The row at the declaration, or None and the line that says why there is none."""
    if then_baseline is None:
        return None, None
    old = then_baseline.get(key)
    if old is None:
        return None, "then: no mark"
    if old.get("instrument") != row.get("instrument"):
        return None, f"then: not comparable (instrument {old.get('instrument')}, now {row.get('instrument')})"
    return old, None


def metric_line(label: str, values: tuple) -> str:
    then, now, clean = values
    shown = "-" if then is None else then
    return f"  {label}: then {shown}, now {now}, clean {clean}"


def over_limit(key: str, row: dict) -> bool:
    limit = limit_of(key)
    return bool(limit) and row.get("max_fn_lines", 0) > limit


def summed(rows: list | None, measure) -> int | None:
    return None if rows is None else sum(measure(row) for row in rows)


def coverage_lines(thens: dict) -> list:
    """The line that says the then totals leave files out, when they do."""
    excluded = sum(1 for _row, note in thens.values() if note)
    if not excluded:
        return []
    return [(f"  then column: {len(thens) - excluded} of {len(thens)} files, "
             "the others have no comparable mark at the declaration")]


def totals_lines(zone: Zone, thens: dict) -> list:
    keys = sorted(zone.files)
    compared = [key for key in keys if thens[key][0] is not None]
    then_rows = [thens[key][0] for key in compared] or None
    now_rows = [zone.files[key] for key in keys]
    judged = [key for key in keys if limit_of(key)]
    then_over = None if then_rows is None else sum(over_limit(key, thens[key][0]) for key in compared)
    unjudged = len(keys) - len(judged)
    lines = ["zone totals"] + coverage_lines(thens) + [
        metric_line("complexity", (summed(then_rows, lambda row: row.get("complexity", 0)),
                                   summed(now_rows, lambda row: row.get("complexity", 0)), NO_THRESHOLD)),
        metric_line("max_fn_lines files over the limit",
                    (then_over, sum(over_limit(key, zone.files[key]) for key in judged), 0))]
    if unjudged:
        lines.append(f"  max_fn_lines not judged: {unjudged} file{'' if unjudged == 1 else 's'}, "
                     "its language declares no debt_function_lines")
    return lines + [
        metric_line("ignores", (summed(then_rows, lambda row: row.get("ignores", 0)),
                                summed(now_rows, lambda row: row.get("ignores", 0)), 0)),
        metric_line("rules", (summed(then_rows, lambda row: sum(rule_counts(row).values())),
                              summed(now_rows, lambda row: sum(rule_counts(row).values())), 0)),
        ""]


def file_block(key: str, row: dict, then: tuple) -> list:
    old, note = then

    def before(measure) -> int | None:
        return None if old is None else measure(old)

    lines = [key] + ([f"  {note}"] if note else [])
    lines.append(metric_line("complexity", (before(lambda mark: mark.get("complexity", 0)),
                                            row.get("complexity", 0), NO_THRESHOLD)))
    lines.append(metric_line("max_fn_lines", (before(lambda mark: mark.get("max_fn_lines", 0)),
                                              row.get("max_fn_lines", 0), limit_of(key) or NO_THRESHOLD)))
    lines.append(metric_line("ignores", (before(lambda mark: mark.get("ignores", 0)), row.get("ignores", 0), 0)))
    lines.append(metric_line("rules", (before(lambda mark: sum(rule_counts(mark).values())),
                                       sum(rule_counts(row).values()), 0)))
    for rule in sorted(set(rule_counts(row)) | set(rule_counts(old))):
        then_count = None if old is None else rule_counts(old).get(rule, 0)
        lines.append(metric_line(f"rules {rule}", (then_count, rule_counts(row).get(rule, 0), 0)))
    return lines + [""]


def progress_report(zone: Zone) -> list:
    with tempfile.TemporaryDirectory(prefix="craftsman-legacy-zone-") as scratch:
        header, then_baseline = declaration_lines(zone, Path(scratch))
    lines = [zone_line(zone)] + header + ["columns: then, now, clean", ""]
    thens = {key: then_row(then_baseline, key, row) for key, row in zone.files.items()}
    lines += totals_lines(zone, thens)
    for key in sorted(zone.files):
        lines += file_block(key, zone.files[key], thens[key])
    return lines


def zone_report(argument: str, progress: bool) -> list:
    directory = Path(argument)
    if not directory.is_dir():
        raise Refusal(f"refused: {argument} is not a directory")
    directory = directory.resolve()
    repository = _repository_of(directory)
    root = repository or project_root(directory)
    source = declaring_file(argument, directory, root)
    anchor = project_root(directory)
    if not (anchor / BASELINE_NAME).is_file():
        return [f"no {BASELINE_NAME} at {display(anchor)}: nothing is marked, no step to propose"]
    files = zone_files(directory, anchor, root)
    if not files:
        return [f"no marked file in {argument}"]
    zone = Zone(argument, root, repository, anchor, source, files)
    return progress_report(zone) if progress else next_step_report(zone)


def main(argv: list) -> int:
    flags = [argument for argument in argv if argument.startswith("--")]
    operands = [argument for argument in argv if not argument.startswith("--")]
    if len(operands) != 1 or flags not in ([], ["--progress"]):
        print("usage: legacy_zone.py <directory> [--progress]", file=sys.stderr)
        return 2
    try:
        lines = zone_report(operands[0], flags == ["--progress"])
    except Refusal as refusal:
        print(refusal)
        return 2
    print("\n".join(lines).rstrip("\n"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
