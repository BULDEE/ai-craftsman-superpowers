#!/usr/bin/env python3
"""Which plugin mechanisms stayed silent over a period (CR-443).

Every mechanism the plugin declares gets a row, whether or not it has data:
one per (event, script) handler in hooks/hooks.json, one per skill, one per
agent, and the instinct queue. A mechanism that never ran in the period is
silent, and the queue is silent when no decision fell in it. The figures are
machine-wide: every project the database holds. Read-only, no model call.

A handler whose script reads `config_agent_hooks_enabled` is switched off by
configuration while the agent hooks are off (CR-432): with no run in the
period it reads `off by configuration`, never silent (CR-457).

Usage: mechanisms_report.py <metrics.db> <plugin root> <days> [--silent] [--agent-hooks-off]
  --silent           one line `<enabled handlers that never ran>\t<enabled
                     handlers>`, for the healthcheck: no name, and no skill,
                     agent or queue in either number
  --agent-hooks-off  the agent hooks are off, so their handlers are switched
                     off by configuration
"""
from __future__ import annotations

import json
from pathlib import Path
import re
import sqlite3
import sys

SCRIPT_STEM = re.compile(r'/hooks/([A-Za-z0-9_-]+)\.sh')


def declared_handlers(root: Path) -> list[tuple[str, str]]:
    """(event, script stem) once each, in the order hooks.json declares them."""
    declared = json.loads((root / 'hooks' / 'hooks.json').read_text())
    pairs = [(event, str(hook.get('command', '')))
             for event, groups in declared.get('hooks', {}).items()
             for group in groups for hook in group.get('hooks', [])]
    handlers: list[tuple[str, str]] = []
    for event, command in pairs:
        found = SCRIPT_STEM.search(command)
        if found and (event, found.group(1)) not in handlers:
            handlers.append((event, found.group(1)))
    return handlers


def agent_hook_gated(root: Path, stem: str) -> bool:
    """The handler's script runs only when the agent hooks are on."""
    script = root / 'hooks' / (stem + '.sh')
    return script.is_file() and 'config_agent_hooks_enabled' in script.read_text()


def declared_skills(root: Path) -> list[str]:
    return sorted(path.parent.name for path in (root / 'skills').glob('*/SKILL.md'))


def declared_agents(root: Path) -> list[str]:
    return sorted(path.stem for path in (root / 'agents').glob('*.md'))


def rows_of(conn: sqlite3.Connection, sql: str, params: tuple) -> list:
    """The rows, or none when the table does not exist in this database yet."""
    try:
        return conn.execute(sql, params).fetchall()
    except sqlite3.OperationalError:
        return []


def handler_figures(conn: sqlite3.Connection, window: str) -> dict:
    found = rows_of(conn, """
        SELECT event, handler, SUM(runs), SUM(spoke), SUM(blocked), MAX(timestamp)
        FROM hook_runs WHERE timestamp > datetime('now', ?) GROUP BY event, handler""", (window,))
    return {(event, handler): (runs, spoke, blocked, last) for event, handler, runs, spoke, blocked, last in found}


def _names_in(raw: str | None) -> list[str]:
    try:
        names = json.loads(raw or '[]')
    except ValueError:
        return []
    return [name for name in names if isinstance(name, str)] if isinstance(names, list) else []


def session_uses(conn: sqlite3.Connection, window: str, column: str) -> dict:
    """name -> (sessions naming it, last of them), from one sessions column."""
    uses: dict = {}
    found = rows_of(conn, 'SELECT timestamp, ' + column + " FROM sessions WHERE timestamp > datetime('now', ?)", (window,))
    for stamp, raw in found:
        for name in set(_names_in(raw)):
            count, last = uses.get(name, (0, ''))
            uses[name] = (count + 1, max(last, stamp or ''))
    return uses


def agent_use(uses: dict, stem: str) -> tuple:
    plain, prefixed = uses.get(stem, (0, '')), uses.get('craftsman:' + stem, (0, ''))
    return plain[0] + prefixed[0], max(plain[1], prefixed[1])


def handler_row(name: str, figures: tuple | None, switched_off: bool) -> tuple:
    if not figures:
        return (name, 'handler', '0', '0', '0', 'never', 'off by configuration' if switched_off else 'never ran')
    runs, spoke, blocked, last = figures
    state = 'spoke' if spoke or blocked else 'ran, silent'
    return (name, 'handler', str(runs), str(spoke), str(blocked), last, state)


def use_row(name: str, kind: str, use: tuple) -> tuple:
    count, last = use
    return (name, kind, str(count), '-', '-', last or 'never', 'ran' if count else 'never ran')


def queue_row(conn: sqlite3.Connection, window: str) -> tuple:
    waiting = rows_of(conn, "SELECT COUNT(*) FROM instincts WHERE status = 'candidate'", ())
    decided = rows_of(conn, "SELECT COUNT(*) FROM instincts WHERE reviewed_at > datetime('now', ?)", (window,))
    last = rows_of(conn, 'SELECT MAX(reviewed_at) FROM instincts', ())
    waiting_count = waiting[0][0] if waiting else 0
    decided_count = decided[0][0] if decided else 0
    last_decision = (last[0][0] if last else None) or 'never'
    summary = 'waiting %d, %d decision(s), last decision %s' % (waiting_count, decided_count, last_decision)
    return ('instinct-queue', 'queue', summary, decided_count and 'active' or 'silent')


def mechanism_rows(conn: sqlite3.Connection, root: Path, window: str, agent_hooks_off: bool) -> list[tuple]:
    figures = handler_figures(conn, window)
    rows = [handler_row(stem + '@' + event, figures.get((event, stem)), agent_hooks_off and agent_hook_gated(root, stem))
            for event, stem in declared_handlers(root)]
    skills = session_uses(conn, window, 'skills_used')
    rows += [use_row('craftsman:' + name, 'skill', skills.get('craftsman:' + name, (0, ''))) for name in declared_skills(root)]
    agents = session_uses(conn, window, 'agents_spawned')
    rows += [use_row(stem, 'agent', agent_use(agents, stem)) for stem in declared_agents(root)]
    return rows + [queue_row(conn, window)]


def silent_names(rows: list[tuple]) -> list[str]:
    return [row[0] for row in rows if row[-1] in ('never ran', 'silent')]


def silent_handlers(rows: list[tuple]) -> str:
    """`<enabled handlers that never ran>\t<enabled handlers>`."""
    enabled = [row for row in rows if row[1] == 'handler' and row[-1] != 'off by configuration']
    return '%d\t%d' % (sum(1 for row in enabled if row[-1] == 'never ran'), len(enabled))


def recording_since(conn: sqlite3.Connection) -> str:
    oldest = rows_of(conn, 'SELECT MIN(timestamp) FROM hook_runs', ())
    if not oldest or not oldest[0][0]:
        return 'no handler run recorded yet'
    return 'handler runs recorded since ' + str(oldest[0][0])[:10]


def render_table(rows: list[tuple], days: int, since: str) -> str:
    lines = ['Mechanisms over the last %d days, every project (%s)' % (days, since), '']
    width = max(len(row[0]) for row in rows)
    lines.append('%-*s  %-7s  %6s  %6s  %7s  %-19s  %s' % (width, 'mechanism', 'kind', 'runs', 'spoke', 'blocked', 'last run', 'state'))
    for row in rows:
        if row[1] == 'queue':
            lines.append('%-*s  %-7s  %-60s  %s' % (width, row[0], row[1], row[2], row[3]))
            continue
        lines.append('%-*s  %-7s  %6s  %6s  %7s  %-19s  %s' % ((width,) + row))
    silent = silent_names(rows)
    lines += ['', 'Silent: %d of %d mechanisms' % (len(silent), len(rows))]
    return '\n'.join(lines + ['  ' + name for name in silent])


def open_read_only(db_path: str) -> sqlite3.Connection:
    return sqlite3.connect(Path(db_path).resolve().as_uri() + '?mode=ro', uri=True)


def main(arguments: list[str]) -> int:
    db_path, root, days = arguments[0], Path(arguments[1]), int(arguments[2])
    if not Path(db_path).is_file():
        print('no metrics database at %s' % db_path)
        return 0
    conn = open_read_only(db_path)
    rows = mechanism_rows(conn, root, '-%d days' % days, '--agent-hooks-off' in arguments[3:])
    if '--silent' in arguments[3:]:
        print(silent_handlers(rows))
        return 0
    print(render_table(rows, days, recording_since(conn)))
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 4:
        print('usage: mechanisms_report.py <metrics.db> <plugin root> <days> [--silent] [--agent-hooks-off]', file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1:]))
