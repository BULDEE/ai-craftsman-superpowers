"""The periods when the correction loop wrote its rows wrong (#207).

acceptance_report.py computes acceptance over a window of days as a fact. For
whole periods it was not one: a finding could be recorded `ignored` several
times, a blocking finding refused before the write left no outcome, an advisory
finding had none, and a warning still showing at session end was not recorded
`open`. A rule whose outcomes all come from such a period is judged on nothing.

The periods are declared once, as data, in recording-gaps.json beside this
file (or the file CRAFTSMAN_RECORDING_GAPS names). Each entry holds exactly
`start` and `end` (inclusive UTC days, `YYYY-MM-DD`, or null), `affects` (one
of the AFFECTS_LABELS keys) and `reference`. A gap is known by date because a
corrections row carries no plugin version, so `end` is the release date of the
version that closed it.

An open gap has `"end": null`. The release that ships its fix replaces that
null with the date on its `## [x.y.z] - YYYY-MM-DD` heading in CHANGELOG.md,
and changes nothing else. A new gap is one more entry. Only declared gaps are
named: nothing here guesses one from the data.

A list that cannot be read is not an empty list: load answers None, and the
report then proposes no relaxation at all.
"""

import datetime
import json
import os
import re

AFFECTS_LABELS = {
    "ignored-recount": "ignored recount, one finding could be recorded ignored several times",
    "blocking": "blocking outcome missing, a finding refused before the write left no outcome",
    "advisory": "advisory outcome missing, an advisory finding had no outcome",
    "advisory-open": "advisory open missing, a warning still showing at session end was not recorded open",
}
_KEYS = {"start", "end", "affects", "reference"}
_DAY_SHAPE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$")


def list_path() -> str:
    """The list the environment names, else the one shipped beside this file."""
    declared = os.environ.get("CRAFTSMAN_RECORDING_GAPS", "")
    if declared:
        return declared
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "recording-gaps.json")


def load(path: str) -> "list | None":
    """The declared gaps, or None when the list cannot be read, never [] in its place."""
    try:
        with open(path, encoding="utf-8") as handle:
            gaps = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(gaps, list) or not all(_is_gap(entry) for entry in gaps):
        return None
    return gaps


def _is_gap(entry) -> bool:
    if not isinstance(entry, dict) or set(entry) != _KEYS:
        return False
    return (isinstance(entry["affects"], str) and entry["affects"] in AFFECTS_LABELS
            and isinstance(entry["reference"], str) and entry["reference"].strip() != ""
            and _is_day(entry["start"]) and _is_day(entry["end"]))


def _is_day(value) -> bool:
    if value is None:
        return True
    if not isinstance(value, str) or not _DAY_SHAPE.match(value):
        return False
    try:
        datetime.date.fromisoformat(value)
    except ValueError:
        return False
    return True


def overlapping(gaps: list, window_start: str, today: str) -> list:
    """The gaps sharing at least one day with [window_start, today], in list order."""
    return [gap for gap in gaps
            if (gap["end"] is None or gap["end"] >= window_start)
            and (gap["start"] is None or gap["start"] <= today)]


def _period(gap: dict) -> str:
    start, end = gap["start"], gap["end"]
    if start and end:
        return "%s to %s" % (start, end)
    if end:
        return "until %s" % end
    if start:
        return "since %s, not closed yet" % start
    return "until now, not closed yet"


def _trust_line(overlap: list) -> str:
    ends = [gap["end"] for gap in overlap]
    if None in ends:
        return "figures trusted from: none yet, a recording gap in the window is not closed"
    day_after = datetime.date.fromisoformat(max(ends)) + datetime.timedelta(days=1)
    return "figures trusted from: %s" % day_after.isoformat()


def report_lines(overlap: list) -> list:
    """One line per overlapping gap, then the day the figures can be trusted from."""
    if not overlap:
        return []
    lines = ["recording gap in the window, %s: %s (%s)"
             % (_period(gap), AFFECTS_LABELS[gap["affects"]], gap["reference"]) for gap in overlap]
    return lines + [_trust_line(overlap)]


def _affects(gap: dict, action: str, blocking: bool) -> bool:
    if gap["affects"] == "ignored-recount":
        return action == "ignored"
    if gap["affects"] == "blocking":
        return blocking
    return not blocking


def _inside(gap: dict, day: str) -> bool:
    return (gap["start"] is None or gap["start"] <= day) and (gap["end"] is None or day <= gap["end"])


def withheld(dated_outcomes: list, gaps: list, blocked: dict) -> set:
    """Rules whose `fixed` and `ignored` rows ALL lie inside gaps that affect them.

    dated_outcomes holds (rule, action, day, rows). A rule is blocking when
    blocked (rule -> blocking findings in the window) counts it, advisory
    otherwise: a recount gap reaches any rule's `ignored` rows, a blocking gap
    a blocking rule's rows, an advisory gap an advisory rule's rows.
    """
    seen, outside = set(), set()
    for rule, action, day, _rows in dated_outcomes:
        seen.add(rule)
        blocking = blocked.get(rule, 0) > 0
        if not any(_inside(gap, day) and _affects(gap, action, blocking) for gap in gaps):
            outside.add(rule)
    return seen - outside
