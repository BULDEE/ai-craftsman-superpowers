#!/usr/bin/env python3
"""Instinct pipeline (ADR-0020): corrections -> candidates -> human review -> learned skills.

Subcommands:
  candidates <db> <project_hash>            refresh + list candidate instincts
  list <db> <project_hash> [status]         list instincts (default: all)
  pending-count <db> <project_hash>         print number of candidates awaiting review
  pending-summary <db> <project_hash>       print "<pending> <stale> <oldest_stale_days>"
  reject-stale <db> <project_hash>          reject every candidate waiting past STALE_AFTER_DAYS
  approve <db> <id> [skills_dir]            generate learned skill, mark approved
  reject <db> <id>                          mark rejected (re-proposed only on new evidence)
  global-candidates <db>                    rules approved in 2+ projects (promotion candidates)
  promote <db> <rule> [skills_dir]          generate a global learned skill for a rule
  refresh-skills <db> <project_hash> [skills_dir]
                                            rewrite the approved skills still on disk under
                                            their readable names (never automatic)
  approved-lines <db> <project_hash>        print one line per live approved instinct, in its
                                            rule's words, for SessionStart (reads only)

A skills_dir left out is the current host's, from hooks/host-capabilities.json.

Promotion is never automatic: `candidates` only records what a human may
approve. Generated skills carry provenance and are plain files the user
can edit or delete.
"""
# `str | None` in an annotation is PEP 604, evaluated at runtime from Python
# 3.10. /usr/bin/python3 on a Mac without homebrew is 3.9, where importing this
# module raised TypeError and the whole instinct pipeline was dead. Deferring
# annotation evaluation keeps the modern syntax and runs on 3.9.
from __future__ import annotations

import os
import sqlite3
import sys

# Loaded by path as well as run as a script (the 3.9 floor job imports every
# hook library by file): the sibling module is found from here, not from cwd.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from instinct_skills import (  # noqa: E402
    approve, approved_lines, counted_path, evidence_path, global_candidates, promote,
    refresh_skills, rule_label,
)

MIN_OCCURRENCES = 3
MIN_DISTINCT_FILES = 3
REPROPOSE_EVIDENCE_STEP = 3
# A candidate waiting longer than this is stale: SessionStart names it, and
# `reject-stale` clears it on the user's word. Never on its own (#45).
STALE_AFTER_DAYS = 14

SCHEMA = """
CREATE TABLE IF NOT EXISTS instincts (
    id INTEGER PRIMARY KEY,
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    pattern_summary TEXT,
    occurrences INTEGER NOT NULL DEFAULT 0,
    distinct_files INTEGER NOT NULL DEFAULT 0,
    ignored INTEGER NOT NULL DEFAULT 0,
    confidence REAL NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'candidate'
        CHECK (status IN ('candidate', 'approved', 'rejected')),
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    reviewed_at TEXT,
    candidate_since TEXT,
    UNIQUE(project_hash, rule)
)
"""

# Fixes AND rejections, per rule. The first version counted fixes alone, so a
# rule could become a candidate on its fixes while being rejected far more
# often: PHP003 was one, on 105 fixes against 167 suppressions, and promoting
# it would have taught the model a pattern users reject two times out of
# three (#45). A rule rejected as often as it is applied is not a lesson to
# teach, it is a rule to relax (#44), so the bar is strict: more fixes than
# rejections. `ignored` and `scoped` are both rejections of the finding, the
# second the deliberate kind (the rule is wrong in that context); `overridden`
# and `open` say nothing about whether the developer agreed.
# Every count reads evidence rows only (CR-479): `evidence_path` folds a
# worktree copy onto its project file and turns an outside or absolute path
# into NULL, so a fix in three worktrees is one file and a fix outside the
# project is neither an occurrence nor a rejection. `{files}` is the counted
# path `counted_path` chooses (instinct_skills.py). The body counts every rule
# of a project, the bar below decides which are candidates, and
# `recount_approved` reuses the body without the bar.
EVIDENCE_COUNTS = """
SELECT rule,
       SUM(CASE WHEN action = 'fixed' THEN 1 ELSE 0 END) AS occurrences,
       COUNT(DISTINCT CASE WHEN action = 'fixed' THEN evidence_path({files}) END) AS distinct_files,
       SUM(CASE WHEN action IN ('ignored', 'scoped') THEN 1 ELSE 0 END) AS ignored,
       MAX(CASE WHEN action = 'fixed' THEN COALESCE(context, '') END) AS sample_context
FROM corrections
WHERE project_hash = ? AND action IN ('fixed', 'ignored', 'scoped')
  AND evidence_path({files}) IS NOT NULL
GROUP BY rule
"""
CANDIDACY_BAR = "HAVING occurrences >= ? AND distinct_files >= ? AND occurrences > ignored\n"


def _counts_query(conn: sqlite3.Connection) -> str:
    return EVIDENCE_COUNTS.format(files=counted_path(conn))


def _candidate_query(conn: sqlite3.Connection) -> str:
    return _counts_query(conn) + CANDIDACY_BAR

# A column the first schema did not have, added in place on a database created
# before it. Guarded by the table's own catalogue, the way metrics-db.sh guards
# every ADD COLUMN, rather than by the wording of an error.
MIGRATIONS = (
    ("ignored", "ALTER TABLE instincts ADD COLUMN ignored INTEGER NOT NULL DEFAULT 0"),
    ("candidate_since", "ALTER TABLE instincts ADD COLUMN candidate_since TEXT"),
)


def _has_column(conn: sqlite3.Connection, column: str) -> bool:
    return any(row[1] == column for row in conn.execute("PRAGMA table_info(instincts)"))


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.create_function("evidence_path", 1, evidence_path, deterministic=True)
    conn.execute(SCHEMA)
    for column, statement in MIGRATIONS:
        if not _has_column(conn, column):
            conn.execute(statement)
    conn.commit()
    return conn


# Two statistics on purpose. The candidacy bar in CANDIDACY_BAR is the point
# estimate (more fixes than rejections): it states what a candidate IS, and a
# human can check it by counting. The bound below states how much evidence
# sits behind it and is only an ORDER: it must not be read as a bar, because
# 50 fixed against 50 rejected has a bound of 0.40 and would pass any bar that
# lets 3 fixed against none (0.44) through.
def _confidence(occurrences: int, ignored: int) -> float:
    """A score that ranks: the lower bound of the acceptance rate, given the evidence.

    The first formula was 0.5 + 0.05 x occurrences + 0.03 x files, capped at
    0.95. It saturated at nine occurrences, so seven of eight candidates sat at
    exactly 0.95, one with 101 corrections and one with 18, and a reviewer
    opening the list had no order to work with (#45). This is the Wilson
    lower bound at 95% on fixed / (fixed + rejected): a rule fixed 101 times
    and never rejected scores 0.96, fixed 18 times 0.82, fixed 3 times 0.44,
    and a rule rejected as often as it is fixed cannot reach 0.5 however many
    rows it has. Nothing caps it and nothing reaches the cap.
    """
    total = occurrences + ignored
    if total == 0:
        return 0.0
    z = 1.96
    rate = occurrences / total
    centre = rate + z * z / (2 * total)
    spread = z * ((rate * (1 - rate) + z * z / (4 * total)) / total) ** 0.5
    return round((centre - spread) / (1 + z * z / total), 2)


_INSERT_INSTINCT = (
    "INSERT INTO instincts (project_hash, rule, pattern_summary, occurrences,"
    " distinct_files, ignored, confidence, candidate_since)"
    " VALUES (?, ?, ?, ?, ?, ?, ?, datetime('now'))"
)
# `candidate_since` is when the current wait began: set when a rule becomes a
# candidate and when new evidence revives a rejected one, kept by a refresh.
# `created_at` stays the first time, so a revived rule does not read as stale
# the moment it returns.
_REFRESH_INSTINCT = (
    "UPDATE instincts SET status = 'candidate', occurrences = ?, distinct_files = ?,"
    " ignored = ?, confidence = ?, pattern_summary = ?, reviewed_at = NULL WHERE id = ?"
)
_REVIVE_INSTINCT = (
    "UPDATE instincts SET status = 'candidate', occurrences = ?, distinct_files = ?,"
    " ignored = ?, confidence = ?, pattern_summary = ?, reviewed_at = NULL,"
    " candidate_since = datetime('now') WHERE id = ?"
)
_REJECT_INSTINCT = (
    "UPDATE instincts SET status = 'rejected', reviewed_at = datetime('now')"
    " WHERE id = ? AND status = 'candidate'"
)
# A row from before the column has no `candidate_since` and waits from `created_at`.
_STALE_CANDIDATES = (
    "SELECT id, rule, julianday('now') - julianday(COALESCE(candidate_since, created_at))"
    " FROM instincts WHERE project_hash = ? AND status = 'candidate'"
    " AND julianday('now') - julianday(COALESCE(candidate_since, created_at)) > ?"
    " ORDER BY id"
)


def _upsert_candidate(conn: sqlite3.Connection, project_hash: str, row: tuple) -> None:
    rule, occurrences, distinct_files, ignored, sample_context = row
    confidence = _confidence(occurrences, ignored)
    summary = (sample_context or "").strip()[:200]
    existing = conn.execute(
        "SELECT id, status, occurrences FROM instincts WHERE project_hash = ? AND rule = ?",
        (project_hash, rule),
    ).fetchone()

    if existing is None:
        conn.execute(_INSERT_INSTINCT, (project_hash, rule, summary, occurrences, distinct_files, ignored, confidence))
        return

    instinct_id, status, known_occurrences = existing
    revive = status == "rejected" and occurrences >= known_occurrences + REPROPOSE_EVIDENCE_STEP
    params = (occurrences, distinct_files, ignored, confidence, summary, instinct_id)
    if status == "candidate":
        conn.execute(_REFRESH_INSTINCT, params)
    elif revive:
        conn.execute(_REVIVE_INSTINCT, params)


def _withdraw_lapsed(conn: sqlite3.Connection, project_hash: str, live: list) -> None:
    """A candidate the query no longer yields is withdrawn.

    Every criterion used to be monotonic on an append-only table (fixes and
    files only grow), so a candidate could never lapse and the upsert never
    had to remove one. The acceptance bar is the first criterion that can stop
    holding: a rule listed on three fixes and then rejected twelve times kept
    its row, its old score and `ignored=0`, stayed in the pending count and
    could be approved into a learned skill. A never-reviewed row carries no
    human decision, so dropping it loses nothing, and it returns when the
    evidence does. Approved and rejected rows are decisions and stay.
    """
    query = "DELETE FROM instincts WHERE project_hash = ? AND status = 'candidate'"
    params: list = [project_hash]
    if live:
        query += " AND rule NOT IN (%s)" % ",".join("?" * len(live))
        params.extend(live)
    conn.execute(query, params)


def refresh_candidates(conn: sqlite3.Connection, project_hash: str) -> None:
    rows = conn.execute(
        _candidate_query(conn), (project_hash, MIN_OCCURRENCES, MIN_DISTINCT_FILES)
    ).fetchall()
    for row in rows:
        _upsert_candidate(conn, project_hash, row)
    _withdraw_lapsed(conn, project_hash, [row[0] for row in rows])
    conn.commit()


_RECOUNT_APPROVED = (
    "UPDATE instincts SET occurrences = ?, distinct_files = ?, ignored = ?, confidence = ?"
    " WHERE project_hash = ? AND rule = ? AND status = 'approved'"
)


def recount_approved(conn: sqlite3.Connection, project_hash: str) -> None:
    """Recount the project's approved rows on evidence rows, before
    refresh-skills rewrites their skills (CR-479).

    An approval is a decision and its counts are statistics: the status, the
    approval date and the summary stay, and a rule with no evidence left is
    still approved, with zero counts. Only refresh-skills calls this, a command
    a human runs (ADR-0020): refresh_candidates runs at every session start and
    never changes an approved row.
    """
    counts = {row[0]: row[1:4] for row in conn.execute(_counts_query(conn), (project_hash,))}
    approved = conn.execute(
        "SELECT rule FROM instincts WHERE project_hash = ? AND status = 'approved'", (project_hash,)
    ).fetchall()
    for (rule,) in approved:
        occurrences, distinct_files, ignored = counts.get(rule, (0, 0, 0))
        confidence = _confidence(occurrences, ignored)
        conn.execute(_RECOUNT_APPROVED, (occurrences, distinct_files, ignored, confidence, project_hash, rule))
    conn.commit()


def list_instincts(conn: sqlite3.Connection, project_hash: str, status: str | None) -> None:
    query = (
        "SELECT id, rule, occurrences, distinct_files, ignored, confidence, status, pattern_summary "
        "FROM instincts WHERE project_hash = ?"
    )
    params: list[str] = [project_hash]
    if status:
        query += " AND status = ?"
        params.append(status)
    rows = conn.execute(query + " ORDER BY confidence DESC, occurrences DESC", params).fetchall()
    if not rows:
        print("no instincts")
        return
    for iid, rule, occ, files, ignored, conf, st, summary in rows:
        line = (f"#{iid} {rule_label(rule)} [{st}] confidence={conf} corrections={occ} "
                f"ignored={ignored} files={files}")
        print(line + (f" context={summary[:80]}" if summary else ""))


def reject(conn: sqlite3.Connection, instinct_id: int) -> None:
    changed = conn.execute(_REJECT_INSTINCT, (instinct_id,)).rowcount
    conn.commit()
    if changed == 0:
        print(f"error: no candidate instinct with id {instinct_id}", file=sys.stderr)
        sys.exit(1)
    print(f"rejected: #{instinct_id}")


def _cmd_global_candidates(conn: sqlite3.Connection, _args: list[str]) -> None:
    rows = global_candidates(conn)
    if not rows:
        print("no global candidates")
        return
    for rule, projects, occurrences, _summary in rows:
        print(f"{rule_label(rule)} [global-candidate] projects={projects} corrections={occurrences}")


def _cmd_promote(conn: sqlite3.Connection, args: list[str]) -> None:
    promote(conn, args[0], args[1] if len(args) > 1 else None)


def _cmd_candidates(conn: sqlite3.Connection, args: list[str]) -> None:
    refresh_candidates(conn, args[0])
    list_instincts(conn, args[0], "candidate")


def _pending_count(conn: sqlite3.Connection, project_hash: str) -> int:
    return conn.execute(
        "SELECT COUNT(*) FROM instincts WHERE project_hash = ? AND status = 'candidate'",
        (project_hash,),
    ).fetchone()[0]


def stale_candidates(conn: sqlite3.Connection, project_hash: str) -> list:
    return conn.execute(_STALE_CANDIDATES, (project_hash, STALE_AFTER_DAYS)).fetchall()


def _cmd_pending_count(conn: sqlite3.Connection, args: list[str]) -> None:
    refresh_candidates(conn, args[0])
    print(_pending_count(conn, args[0]))


def _cmd_pending_summary(conn: sqlite3.Connection, args: list[str]) -> None:
    refresh_candidates(conn, args[0])
    stale = stale_candidates(conn, args[0])
    oldest_days = int(max((wait for _id, _rule, wait in stale), default=0))
    print(f"{_pending_count(conn, args[0])} {len(stale)} {oldest_days}")


def _cmd_reject_stale(conn: sqlite3.Connection, args: list[str]) -> None:
    refresh_candidates(conn, args[0])
    rejected = []
    for instinct_id, rule, _wait in stale_candidates(conn, args[0]):
        if conn.execute(_REJECT_INSTINCT, (instinct_id,)).rowcount:
            rejected.append(f"rejected: #{instinct_id} {rule_label(rule)}")
    conn.commit()
    print("\n".join(rejected) if rejected else "no stale candidates")


def _cmd_list(conn: sqlite3.Connection, args: list[str]) -> None:
    list_instincts(conn, args[0], args[1] if len(args) > 1 else None)


def _cmd_approve(conn: sqlite3.Connection, args: list[str]) -> None:
    approve(conn, int(args[0]), args[1] if len(args) > 1 else None)


def _cmd_reject(conn: sqlite3.Connection, args: list[str]) -> None:
    reject(conn, int(args[0]))


def _cmd_refresh_skills(conn: sqlite3.Connection, args: list[str]) -> None:
    recount_approved(conn, args[0])
    refresh_skills(conn, args[0], args[1] if len(args) > 1 else None)


def _cmd_approved_lines(conn: sqlite3.Connection, args: list[str]) -> None:
    lines = approved_lines(conn, args[0])
    if lines:
        print("\n".join(lines))


COMMANDS = {
    "candidates": (_cmd_candidates, 1),
    "pending-count": (_cmd_pending_count, 1),
    "pending-summary": (_cmd_pending_summary, 1),
    "reject-stale": (_cmd_reject_stale, 1),
    "list": (_cmd_list, 1),
    "approve": (_cmd_approve, 1),
    "reject": (_cmd_reject, 1),
    "global-candidates": (_cmd_global_candidates, 0),
    "promote": (_cmd_promote, 1),
    "refresh-skills": (_cmd_refresh_skills, 1),
    "approved-lines": (_cmd_approved_lines, 1),
}


def main() -> None:
    if len(sys.argv) < 3 or sys.argv[1] not in COMMANDS:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    handler, min_args = COMMANDS[sys.argv[1]]
    args = sys.argv[3:]
    if len(args) < min_args:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    conn = _connect(sys.argv[2])
    try:
        handler(conn, args)
    finally:
        conn.close()


if __name__ == "__main__":
    main()
