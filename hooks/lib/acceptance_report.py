#!/usr/bin/env python3
"""Does a rule earn the severity it was given? The number nobody read (#44).

The correction loop records whether a user fixed a violation or suppressed it,
and until now nothing read that back. Measured on this repository's own
database over five months: PHP002 fixed 2 times and ignored 153, a 98.7%
rejection, while still blocking every write it fired on. A rule that is
always suppressed enforces nothing and still costs a round trip.

The other half is stated too: findings no outcome answered, split by
severity. An advisory finding gets `fixed`, `ignored` or `scoped` on the next
write of its file that drops it, and `open` (not acted on) when the session
ends with it still showing. A blocking finding with no verdict in the window is
the one a user can act on.

Written as a script rather than as rows for a model to add up, for the same
reason haiku_report.py is: this proposes a severity change, and a proposal that
relaxes a gate cannot depend on arithmetic done in prose.

Usage: acceptance_report.py <metrics.db> <project_hash> <days>
                            [--threshold PCT] [--min-occurrences N]

  acceptance = fixed / (fixed + ignored + open), per rule, over the window.
  A rule under --threshold (default 30) with at least --min-occurrences
  (default 20) outcomes is proposed for relaxation, with the line to write.

Verdicts (verdicts_by_rule). Acceptance says what users did; a verdict says
whether the rule was correct, and only the second justifies relaxing one. A
rule suppressed 153 times may be wrong 153 times or inconvenient 153 times, and
the first is a rule to fix while the second is a deadline. A verdict is about a
finding, not about an outcome, so it lives in its own table: written at the
moment of the decision when the suppression carries a reason (the ignore
marker followed by `(wrong: ...)` or `(debt: ...)`), or after the fact through
/craftsman:metrics. A database from before the table has no verdicts, which is
a fact and not a crash.

Directory scope (top_pattern_share). The one relaxation this repository has
recorded was a SCOPE, not a relaxation: 96 of PY002's 99 suppressions came from
two generator scripts, so the answer was a directory `.craft-rules.yml`, not
`PY002: warn`.

Recording gaps (recording_gaps.py). For whole periods the loop wrote its rows
wrong: recounted, or not written at all. The report names every declared gap
its window overlaps and the day its figures can be trusted from, and withholds
the proposal of a rule whose outcomes all come from a gap that affects it.
"""

import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import recording_gaps  # noqa: E402

DEFAULT_THRESHOLD = 30.0
DEFAULT_MIN_OCCURRENCES = 20
_ACTIONS = ("fixed", "ignored", "open")


_OPTIONS = {
    "--threshold": ("threshold", float),
    "--min-occurrences": ("min", int),
}


def _parse(argv: list) -> tuple:
    if len(argv) < 4:
        sys.stderr.write("usage: acceptance_report.py <metrics.db> <project_hash> <days> "
                         "[--threshold PCT] [--min-occurrences N]\n")
        sys.exit(1)
    options = {"threshold": DEFAULT_THRESHOLD, "min": DEFAULT_MIN_OCCURRENCES}
    rest = argv[4:]
    while rest:
        flag = rest.pop(0)
        value = rest.pop(0) if rest else ""
        if flag not in _OPTIONS:
            sys.stderr.write("acceptance_report: unknown option %s\n" % flag)
            sys.exit(1)
        name, kind = _OPTIONS[flag]
        options[name] = _number(value, flag.lstrip("-"), kind)
    days = _number(argv[3], "days", int)
    if days <= 0:
        sys.stderr.write("acceptance_report: days must be positive, got %d\n" % days)
        sys.exit(1)
    return argv[1], argv[2], days, options


def _number(raw, name, kind):
    try:
        return kind(raw)
    except ValueError:
        sys.stderr.write("acceptance_report: %s must be a number, got %r\n" % (name, raw))
        sys.exit(1)


def _open(db_path):
    # sqlite3.connect CREATES a missing file: "no database" and "nothing in
    # it" must not print the same sentence, nor leave an empty .db behind.
    if not os.path.isfile(db_path):
        print("acceptance: no metrics database at %s" % db_path)
        sys.exit(0)
    try:
        return sqlite3.connect(db_path)
    except sqlite3.Error:
        print("acceptance: the metrics database could not be opened")
        sys.exit(0)


def _rows(db, query, args):
    try:
        return db.execute(query, args).fetchall()
    except sqlite3.Error:
        return []


def acceptance_by_rule(db: sqlite3.Connection, project_hash: str, window: str) -> dict:
    """rule -> (fixed, ignored, open), the outcomes that say what the developer did.

    `open` is an advisory finding the session ended with still showing: not
    acted on, so it counts against acceptance. `overridden` and `scoped` are
    decisions about the rule's scope, not about one finding, and say nothing
    of whether the developer agreed with it. HAIKU_* rows are left out: the
    semantic layer closes its own loop, its `open` is a finding still waiting,
    and haiku_report.py already reports that layer.
    """
    counts = {}
    for rule, action, hits in _rows(db, """
        SELECT rule, action, COUNT(*) FROM corrections
        WHERE project_hash = ? AND timestamp > datetime('now', ?)
          AND action IN ('fixed', 'ignored', 'open') AND rule NOT LIKE 'HAIKU%'
        GROUP BY rule, action""", (project_hash, window)):
        tally = dict(zip(_ACTIONS, counts.get(rule, (0, 0, 0))))
        tally[action] += hits
        counts[rule] = tuple(tally[name] for name in _ACTIONS)
    return counts


def dated_outcomes(db: sqlite3.Connection, project_hash: str, window: str) -> list:
    """(rule, action, day, rows) of the `fixed` and `ignored` rows in the window, by UTC day."""
    return _rows(db, """
        SELECT rule, action, date(timestamp), COUNT(*) FROM corrections
        WHERE project_hash = ? AND timestamp > datetime('now', ?)
          AND action IN ('fixed', 'ignored') AND rule NOT LIKE 'HAIKU%'
        GROUP BY rule, action, date(timestamp)""", (project_hash, window))


def verdicts_by_rule(db: sqlite3.Connection, project_hash: str, window: str) -> dict:
    """rule -> (right, wrong), the findings a human judged (see the module docstring)."""
    counts = {}
    # _rows answers [] for a table that does not exist yet.
    for rule, verdict, hits in _rows(db, """
        SELECT rule, verdict, COUNT(*) FROM verdicts
        WHERE project_hash = ? AND timestamp > datetime('now', ?)
        GROUP BY rule, verdict""", (project_hash, window)):
        right, wrong = counts.get(rule, (0, 0))
        if verdict == "right":
            right += hits
        else:
            wrong += hits
        counts[rule] = (right, wrong)
    return counts


def blocked_by_rule(db: sqlite3.Connection, project_hash: str, window: str) -> dict:
    """rule -> blocking findings in the window, the most a rule can have been judged on.

    By severity, not by the `blocked` column: rows written before 4.6 carry
    blocked=1 on advisory findings (the `$((1 - ignored))` defect
    post-write-check.sh documents), and this count decides whether a proposal
    is even possible.
    """
    return dict(_rows(db, """
        SELECT rule, COUNT(*) FROM violations
        WHERE project_hash = ? AND timestamp > datetime('now', ?)
          AND severity = 'critical' AND ignored = 0
        GROUP BY rule""", (project_hash, window)))


def top_pattern_share(db: sqlite3.Connection, project_hash: str, window: str, rule: str) -> tuple:
    """(pattern, share) of the rule's rejections held by its most rejecting directory."""
    rows = _rows(db, """
        SELECT file_pattern, COUNT(*) FROM corrections
        WHERE project_hash = ? AND timestamp > datetime('now', ?)
          AND rule = ? AND action = 'ignored'
        GROUP BY file_pattern ORDER BY COUNT(*) DESC""", (project_hash, window, rule))
    total = sum(hits for _, hits in rows)
    if not rows or not total:
        return "", None
    return rows[0][0], 100.0 * rows[0][1] / total


# The two halves of this report use one definition of an outcome: a `fixed`,
# `ignored` or `open` row for the rule, in the window. An `overridden` row or a
# fix from a year ago used to satisfy the old NOT EXISTS and hide a rule from
# both halves at once.
#
# Split by severity. An advisory finding gets an outcome on the next write of
# its file that drops it, or `open` when the session ends with it still
# showing, so an advisory rule left here is a no_outcome or unregistered rule,
# a session not ended yet, or findings older than that instrument. The
# blocking bucket is the one a user can act on.
def no_verdict(db: sqlite3.Connection, project_hash: str, window: str) -> tuple:
    """Findings in the window that no verdict answered: (blocking rows, advisory rows, volume)."""
    rows = _rows(db, """
        SELECT v.rule, v.severity, COUNT(*) FROM violations v
        WHERE v.project_hash = ? AND v.timestamp > datetime('now', ?)
          AND NOT EXISTS (
              SELECT 1 FROM corrections c
              WHERE c.project_hash = v.project_hash AND c.rule = v.rule
                AND c.action IN ('fixed', 'ignored', 'open')
                AND c.timestamp > datetime('now', ?))
        GROUP BY v.rule, v.severity ORDER BY COUNT(*) DESC""", (project_hash, window, window))
    blocking = [(rule, hits) for rule, severity, hits in rows if severity == "critical"]
    advisory = [(rule, hits) for rule, severity, hits in rows if severity != "critical"]
    total = _rows(db, """
        SELECT COUNT(*) FROM violations
        WHERE project_hash = ? AND timestamp > datetime('now', ?)""", (project_hash, window))
    volume = total[0][0] if total else 0
    return blocking, advisory, volume


def pct(part: int, whole: int) -> "float | None":
    return None if not whole else 100.0 * part / whole


def fmt_pct(value) -> str:
    return "n/a" if value is None else "%.1f%%" % value


def _outcome_counts(fixed: int, ignored: int, left: int) -> str:
    """The counts in words, naming `open` only when there is one."""
    words = "%d fixed, %d ignored" % (fixed, ignored)
    return words if not left else words + ", %d not acted on" % left


def _print_ranked(counts: dict, verdicts: dict) -> list:
    """Lowest acceptance first, so the rule to look at is the first line.

    The judged rate is printed beside the accepted one wherever a human has
    ruled, because they answer different questions and only the first says a
    rule is wrong.
    """
    ranked = sorted(counts.items(),
                    key=lambda item: (pct(item[1][0], sum(item[1])) or 0.0, -sum(item[1])))
    for rule, (fixed, ignored, left) in ranked:
        line = ("rule %s: acceptance %s (%s)"
                % (rule, fmt_pct(pct(fixed, fixed + ignored + left)), _outcome_counts(fixed, ignored, left)))
        right, wrong = verdicts.get(rule, (0, 0))
        if right + wrong:
            line += (", judged wrong %s (%d of %d verdicts)"
                     % (fmt_pct(pct(wrong, right + wrong)), wrong, right + wrong))
        print(line)
    return ranked


def _passes_bar(fixed: int, ignored: int, options: dict) -> bool:
    return fixed + ignored >= options["min"] and (pct(fixed, fixed + ignored) or 0.0) < options["threshold"]


def _proposals(ranked: list, options: dict, blocked: dict, in_gaps: set) -> tuple:
    """(proposals, recounted, gapped): gapped are rules a recording gap holds.

    A `fixed` or `ignored` row is not a verdict on ONE finding: the hook records it from a
    session state keyed by directory glob, so every later write under that glob re-records the
    same outcome. Measured on a real database: PHP002 with 106 `ignored` rows from one pattern
    against 56 blocking findings. A rule whose outcomes outnumber the findings it could have
    been judged on is being recounted, and a proposal built on that would hand the user a
    `warn` for an artefact of the instrument. Refused, and the discrepancy printed, until the
    loop counts once per finding.
    """
    proposals, recounted, gapped = [], [], []
    for rule, (fixed, ignored, _left) in ranked:
        if not _passes_bar(fixed, ignored, options):
            continue
        if rule in in_gaps:
            gapped.append((rule, fixed + ignored))
            continue
        if fixed + ignored > blocked.get(rule, 0):
            recounted.append((rule, fixed + ignored, blocked.get(rule, 0)))
            continue
        proposals.append((rule, fixed, ignored))
    return proposals, recounted, gapped


def _print_withheld(gapped: list, recounted: list) -> None:
    for rule, outcomes in gapped:
        print("  %s: %d outcomes, all inside a recording gap that affects this rule, no proposal"
              % (rule, outcomes))
    for rule, outcomes, findings in recounted:
        print("  %s: %d outcomes for %d blocking finding(s), the loop recounts this rule; no proposal"
              % (rule, outcomes, findings))


def _print_proposals(db: sqlite3.Connection, project_hash: str, window: str,
                     ranked: list, options: dict) -> None:
    if options["gaps"] is None:
        print("proposed relaxations: none, the recording gap list could not be read")
        return
    if not ranked:
        print("proposed relaxations: none, no outcome recorded in the window")
        return
    blocked = blocked_by_rule(db, project_hash, window)
    in_gaps = recording_gaps.withheld(dated_outcomes(db, project_hash, window), options["gaps"], blocked)
    proposals, recounted, gapped = _proposals(ranked, options, blocked, in_gaps)
    _print_withheld(gapped, recounted)
    if not proposals:
        print("proposed relaxations: none (no rule under %.0f%% with %d+ outcomes)"
              % (options["threshold"], options["min"]))
        return
    _print_relaxations(db, project_hash, window, proposals, options)


def _print_relaxations(db: sqlite3.Connection, project_hash: str, window: str,
                       proposals: list, options: dict) -> None:
    print("proposed relaxations (acceptance under %.0f%% over %d+ outcomes), for .craft-rules.yml:"
          % (options["threshold"], options["min"]))
    print("  rules:")
    for rule, fixed, ignored in proposals:
        print("    %s: warn   # acceptance %s over %d outcomes; record the decision: in the owning manifest"
              % (rule, fmt_pct(pct(fixed, fixed + ignored)), fixed + ignored))
        pattern, share = top_pattern_share(db, project_hash, window, rule)
        if share is not None and share >= 50.0:
            print("    # %s of the rejections come from %s: a directory .craft-rules.yml there may be the "
                  "scope, not a relaxation" % (fmt_pct(share), pattern))


def _print_judged(verdicts: dict) -> None:
    """What the rules were judged on, or the fact that nothing was.

    Said out loud when empty, because an acceptance rate read without it is a
    measure of tolerance presented as a measure of correctness.
    """
    if not verdicts:
        print("rules judged right or wrong by a human: none. Acceptance below is what users DID "
              "with a finding, not whether the rule was correct. A verdict is written at the "
              "moment of the decision, `craftsman-ignore: RULE (wrong: why)` or `(debt: why)`, "
              "or after the fact with metrics_record_verdict <rule> right|wrong [file] [why].")
        return
    total_right = sum(right for right, _ in verdicts.values())
    total_wrong = sum(wrong for _, wrong in verdicts.values())
    print("rules judged by a human: %d rule(s), %d verdict(s), %s judged wrong"
          % (len(verdicts), total_right + total_wrong,
             fmt_pct(pct(total_wrong, total_right + total_wrong))))


def _print_no_verdict(db: sqlite3.Connection, project_hash: str, window: str) -> None:
    blocking, advisory, volume = no_verdict(db, project_hash, window)
    blocking_volume = sum(hits for _, hits in blocking)
    advisory_volume = sum(hits for _, hits in advisory)
    print("blocking findings with no verdict in the window: %d rule(s), %d finding(s), %s of the volume"
          % (len(blocking), blocking_volume, fmt_pct(pct(blocking_volume, volume))))
    for rule, hits in blocking[:6]:
        print("  %s: %d blocked, never fixed nor ignored in the window" % (rule, hits))
    print("advisory findings with no outcome in the window: %d rule(s), %d finding(s), %s of the volume. "
          "A warning gets one on the next write of its file or when the session ends with it still "
          "showing, so these come from no_outcome or unregistered rules, sessions not ended yet, or "
          "findings recorded before that."
          % (len(advisory), advisory_volume, fmt_pct(pct(advisory_volume, volume))))
    for rule, hits in advisory[:3]:
        print("  %s: %d advisory" % (rule, hits))


def _print_gaps(db: sqlite3.Connection, window: str) -> "list | None":
    """Print the declared gaps the window overlaps; None when the list cannot be read."""
    path = recording_gaps.list_path()
    gaps = recording_gaps.load(path)
    if gaps is None:
        print("recording gaps: the declared list at %s could not be read, no relaxation is proposed" % path)
        return None
    window_start, today = db.execute("SELECT date('now', ?), date('now')", (window,)).fetchone()
    overlap = recording_gaps.overlapping(gaps, window_start, today)
    for line in recording_gaps.report_lines(overlap):
        print(line)
    return overlap


def main() -> int:
    db_path, project_hash, days, options = _parse(sys.argv)
    db = _open(db_path)
    window = "-%d days" % days
    counts = acceptance_by_rule(db, project_hash, window)

    fixed, ignored, left = (sum(column) for column in zip((0, 0, 0), *counts.values()))
    print("acceptance window: %d days, %d outcome(s) recorded (%s)"
          % (days, fixed + ignored + left, _outcome_counts(fixed, ignored, left)))
    print("overall acceptance: %s" % fmt_pct(pct(fixed, fixed + ignored + left)))
    options["gaps"] = _print_gaps(db, window)
    verdicts = verdicts_by_rule(db, project_hash, window)
    ranked = _print_ranked(counts, verdicts)
    _print_judged(verdicts)
    _print_proposals(db, project_hash, window, ranked, options)
    _print_no_verdict(db, project_hash, window)
    return 0


if __name__ == "__main__":
    sys.exit(main())
