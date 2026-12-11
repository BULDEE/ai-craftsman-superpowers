#!/usr/bin/env bash
# =============================================================================
# Metrics Database Helper
# Shared by all hooks for recording violations and sessions.
#
# Usage:
#   source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/metrics-db.sh"
#   metrics_init
#   metrics_record_violation "PHP001" "src/Domain/**/*.php" "critical" 1 0
#   metrics_record_session 120 '["design","entity"]' '[]' 3 2
# =============================================================================

METRICS_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
# The violations queue flushes itself when the shell that opened it exits.
declare -F exit_actions_add >/dev/null || source "${METRICS_LIB_DIR}/exit-actions.sh"
if [[ "${_CRAFTSMAN_SESSION_DATA_DIR+x}" == x ]]; then
    METRICS_DB_DIR="$_CRAFTSMAN_SESSION_DATA_DIR"
else
    METRICS_DB_DIR=$(python3 "${METRICS_LIB_DIR}/runtime_paths.py" data 2>/dev/null) || METRICS_DB_DIR=""
fi
METRICS_DB="${METRICS_DB_DIR:+${METRICS_DB_DIR}/metrics.db}"

# DDL and reads used to require the sqlite3 binary while DML went through
# python, so a host without the CLI (the Hermes image, before its Docker layer
# added one) got an empty file and "no such table" on every insert, swallowed.
# Both now fall back to the same parameterized helper the DML uses.
# CRAFTSMAN_NO_SQLITE_CLI=1 forces the fallback so a test can exercise it on a
# machine that has the binary.
_metrics_has_cli() {
    [[ -z "${CRAFTSMAN_NO_SQLITE_CLI:-}" ]] && command -v sqlite3 >/dev/null 2>&1
}

# stdin: SQL script (DDL and migrations, no bind parameters).
_metrics_sql() {
    if _metrics_has_cli; then
        sqlite3 "$METRICS_DB"
    else
        python3 "${METRICS_LIB_DIR}/metrics-query.py" --script "$METRICS_DB" "$(cat)"
    fi
}

# $1: one read statement. Prints rows the way the sqlite3 CLI does: columns
# joined with |, nothing at all on an empty result.
_metrics_sql_read() {
    if _metrics_has_cli; then
        sqlite3 "$METRICS_DB" "$1" 2>/dev/null
    else
        python3 "${METRICS_LIB_DIR}/metrics-query.py" --raw "$METRICS_DB" "$1" 2>/dev/null
    fi
}

_metrics_create_core_tables() {
    _metrics_sql <<'SQL'
CREATE TABLE IF NOT EXISTS violations (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    file_pattern TEXT NOT NULL,
    severity TEXT NOT NULL CHECK (severity IN ('critical', 'warning', 'info')),
    blocked BOOLEAN NOT NULL DEFAULT 0,
    ignored BOOLEAN NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS sessions (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    duration_seconds INTEGER,
    skills_used TEXT,
    agents_spawned TEXT,
    violations_blocked INTEGER DEFAULT 0,
    violations_warned INTEGER DEFAULT 0,
    writes_count INTEGER DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_violations_project ON violations(project_hash, timestamp);
CREATE INDEX IF NOT EXISTS idx_sessions_project ON sessions(project_hash, timestamp);
SQL
}

# Every semantic verification, not only the ones that found something.
#
# The layer shelled out to a headless Haiku subprocess on every write and at
# every Stop, and recorded nothing at all: 19303 violations in five months and
# not one row from it. So "does Haiku catch what Level 1 misses" had no answer,
# and could not have one, in a plugin whose own doctrine is that a guardrail
# never seen red proves nothing.
#
# Findings go into `violations` with source='haiku', where they can be compared
# against Level 1 on the same file. This table holds the DENOMINATOR: a run
# that found nothing is the other half of any rate, and cost per finding cannot
# be computed from findings alone.
_metrics_create_haiku_runs_table() {
    _metrics_sql <<'SQL'
CREATE TABLE IF NOT EXISTS haiku_runs (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    hook TEXT NOT NULL,
    verdict TEXT NOT NULL CHECK (verdict IN ('clean', 'findings', 'unavailable')),
    findings INTEGER NOT NULL DEFAULT 0,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    file_pattern TEXT
);

CREATE INDEX IF NOT EXISTS idx_haiku_runs_project ON haiku_runs(project_hash, timestamp);
SQL
}

# One row per (session, event, handler): how often a hook handler ran, spoke
# to the host or blocked (CR-443). hooks/lib/hook-runs.sh appends the lines,
# SessionEnd folds them here, and `craftsman-helper mechanisms` names the
# handlers, skills and agents that stayed silent.
_metrics_create_hook_runs_table() {
    _metrics_sql <<'SQL'
CREATE TABLE IF NOT EXISTS hook_runs (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    session_id TEXT,
    host TEXT,
    event TEXT NOT NULL,
    handler TEXT NOT NULL,
    runs INTEGER NOT NULL DEFAULT 0,
    spoke INTEGER NOT NULL DEFAULT 0,
    blocked INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_hook_runs_handler ON hook_runs(event, handler, timestamp);
SQL
}

_metrics_create_corrections_table() {
    _metrics_sql <<'SQL'
CREATE TABLE IF NOT EXISTS corrections (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    file_pattern TEXT NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('fixed', 'ignored', 'overridden', 'scoped', 'open')),
    context TEXT
);

CREATE INDEX IF NOT EXISTS idx_corrections_project ON corrections(project_hash, timestamp);
SQL
}

# Two outcomes were unrecordable, and their absence is why the engine could not
# see its own failure. `scoped` is a rule relaxed for a path in .craft-rules.yml,
# which is the RIGHT answer for a rule wrong in context and was previously
# indistinguishable from giving up: 151 of PHP002's 153 suppressions came from
# entity directories one relaxation would have covered, and nothing could tell
# the difference. `open` is a verdict that reached the end of a session with no
# outcome at all, which is the actual shape of the problem: 12 rules fired 5624
# times in 30 days and produced no correction in either direction, so they read
# as healthy rules nobody had to fix.
# `source` arrives later, by ALTER, from _metrics_migrate_source_column.
# Rebuilding the table without asking would drop that column AND every value in
# it, and the later ALTER would silently re-add it empty. Rebuild what the table
# actually has, never what this file assumes it has.
_metrics_corrections_columns() {
    local column_list="id, timestamp, project_hash, rule, file_pattern, action, context"
    if _metrics_sql_read "PRAGMA table_info(corrections);" | grep -q '|source|'; then
        column_list="${column_list}, source"
    fi
    printf '%s' "$column_list"
}

# Named columns inside a transaction, mirroring the violations migration:
# SELECT * maps by position, so a drifted schema would shift every value one
# place instead of failing.
_metrics_corrections_rebuild_sql() {
    local column_list="$1" source_ddl="$2"
    cat <<MIGRATE
BEGIN IMMEDIATE;
ALTER TABLE corrections RENAME TO corrections_old;
CREATE TABLE corrections (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    file_pattern TEXT NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('fixed', 'ignored', 'overridden', 'scoped', 'open')),
    context TEXT${source_ddl}
);
INSERT INTO corrections (${column_list})
    SELECT ${column_list} FROM corrections_old;
DROP TABLE corrections_old;
CREATE INDEX IF NOT EXISTS idx_corrections_project ON corrections(project_hash, timestamp);
COMMIT;
MIGRATE
}

_metrics_migrate_correction_outcomes() {
    local existing_ddl column_list source_ddl=""
    existing_ddl=$(_metrics_sql_read "SELECT sql FROM sqlite_master WHERE name='corrections';")
    [[ -z "$existing_ddl" ]] && return 0
    echo "$existing_ddl" | grep -q "'scoped'" && return 0

    column_list=$(_metrics_corrections_columns)
    case "$column_list" in
        *source*) source_ddl=",
    source TEXT NOT NULL DEFAULT 'session'" ;;
    esac
    _metrics_sql <<< "$(_metrics_corrections_rebuild_sql "$column_list" "$source_ddl")"
}

_metrics_migrate_severity_info() {
    local has_info
    has_info=$(_metrics_sql_read "SELECT sql FROM sqlite_master WHERE name='violations';")
    if [[ -n "$has_info" ]] && ! echo "$has_info" | grep -q "'info'"; then
        # Wrapped in a transaction, and copying named columns rather than
        # SELECT *, which maps by position: a schema that had drifted by one
        # column would have silently shifted every value one place. A failure
        # midway used to leave violations empty and violations_old orphaned,
        # with no backup to restore from.
        _metrics_sql <<'MIGRATE'
BEGIN IMMEDIATE;
ALTER TABLE violations RENAME TO violations_old;
CREATE TABLE violations (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    file_pattern TEXT NOT NULL,
    severity TEXT NOT NULL CHECK (severity IN ('critical', 'warning', 'info')),
    blocked BOOLEAN NOT NULL DEFAULT 0,
    ignored BOOLEAN NOT NULL DEFAULT 0
);
INSERT INTO violations (id, timestamp, project_hash, rule, file_pattern, severity, blocked, ignored)
    SELECT id, timestamp, project_hash, rule, file_pattern, severity, blocked, ignored FROM violations_old;
DROP TABLE violations_old;
CREATE INDEX IF NOT EXISTS idx_violations_project ON violations(project_hash, timestamp);
COMMIT;
MIGRATE
    fi
}

# Add writes_count to sessions tables created before the column existed.
# ALTER TABLE ADD COLUMN is idempotent-guarded via pragma inspection.
_metrics_migrate_writes_count() {
    local has_col
    has_col=$(_metrics_sql_read "SELECT COUNT(*) FROM pragma_table_info('sessions') WHERE name='writes_count';")
    if [[ "$has_col" == "0" ]]; then
        _metrics_sql <<< "ALTER TABLE sessions ADD COLUMN writes_count INTEGER DEFAULT 0;" 2>/dev/null
    fi
}

# v4: when CLAUDE_PLUGIN_DATA points somewhere new, adopt the legacy DB by
# copy (never delete the original) so history survives the move (ADR-0023).
#
# Adopted at most once, recorded by a marker. The legacy path is also the
# fallback this file uses whenever CLAUDE_PLUGIN_DATA is unset, so it collects
# whatever runs outside the marketplace environment. Without the marker, every
# such run recreated the legacy database and the next init pulled it back in,
# which is how test fixtures kept reappearing in the real one after a cleanup.
_metrics_migrate_legacy_location() {
    local legacy_db="${HOME}/.claude/plugins/data/craftsman/metrics.db"
    local marker="${METRICS_DB_DIR}/.legacy-adopted"
    [[ "$METRICS_DB" == "$legacy_db" ]] && return 0
    [[ -f "$marker" ]] && return 0

    # Nothing to adopt is a settled answer, so it is recorded once.
    if [[ -f "$METRICS_DB" || ! -f "$legacy_db" ]]; then
        : > "$marker" 2>/dev/null || true
        return 0
    fi

    [[ "$(python3 "${METRICS_LIB_DIR}/runtime_paths.py" host 2>/dev/null)" == claude-code ]] || return 0

    # A failed copy is not a settled answer. Writing the marker anyway meant a
    # full disk or a refused permission discarded the history for good, in
    # silence, and the adoption never retried.
    if cp "$legacy_db" "$METRICS_DB" 2>/dev/null; then
        : > "$marker" 2>/dev/null || true
        return 0
    fi
    echo "craftsman: could not adopt the previous metrics database, retrying next session" >&2
    return 0
}

# Where a row came from. Four months of test fixtures were indistinguishable
# from real violations once written, so a cleanup meant guessing at file
# patterns instead of filtering a column. Harnesses set CRAFTSMAN_METRICS_SOURCE
# so the next such incident is a DELETE rather than an archaeology exercise.
metrics_source() {
    printf '%s' "${CRAFTSMAN_METRICS_SOURCE:-session}"
}

# The exact file, beside the pattern, because they answer different questions.
#
# `file_pattern` is a DIRECTORY bucket: every .php under src/Domain/ maps to
# `src/Domain/**/*.php`, which is what a trend wants and is useless as a join
# key. "Did Level 1 see THIS file" was answered with it anyway, so a Haiku
# finding on Order.php counted as seen because Level 1 had fired on Customer.php
# next door, and the same query reported 100% novelty whenever the two layers
# spelled a path differently. Rows written before this column exists carry NULL,
# and every query that joins on it says so rather than treating NULL as a match.
_metrics_migrate_file_path_column() {
    local table
    for table in violations corrections; do
        if ! _metrics_sql_read "PRAGMA table_info(${table});" | grep -q '|file_path|'; then
            _metrics_sql <<< "ALTER TABLE ${table} ADD COLUMN file_path TEXT;" 2>/dev/null
        fi
    done
}

# What the finding DESERVED, beside what the user did with it.
#
# `corrections.action` records the user's move (fixed, ignored): it measures
# tolerance, not correctness, and a rule can be suppressed because it is wrong
# or because the deadline is tomorrow. A loop that records the outcome and
# never the ideal answer is a mirror of current behaviour. A verdict is that
# other half, and it is about a FINDING, not about an outcome: the 321
# blocked writes with no outcome in a month, and every advisory finding, are
# exactly the population a column on `corrections` could never judge. So a
# table of its own, keyed by rule and file, with the moment it was written:
#   inline   the developer wrote the reason into the suppression itself,
#            the ignore marker followed by `(wrong: Doctrine proxies subclass
#            entities)`, and the hook transcribed it at the moment of the
#            decision, when the context was in front of them
#   review   /craftsman:metrics, a human looking at a rule after the fact
# No path writes a verdict the developer did not spell out: a loop that
# grades itself measures its own agreement.
_metrics_create_verdicts_table() {
    _metrics_sql <<'SQL'
CREATE TABLE IF NOT EXISTS verdicts (
    id INTEGER PRIMARY KEY,
    timestamp TEXT NOT NULL DEFAULT (datetime('now')),
    project_hash TEXT NOT NULL,
    rule TEXT NOT NULL,
    file_path TEXT,
    verdict TEXT NOT NULL CHECK (verdict IN ('right', 'wrong')),
    reason TEXT,
    source TEXT NOT NULL CHECK (source IN ('inline', 'review'))
);
CREATE INDEX IF NOT EXISTS idx_verdicts_project ON verdicts(project_hash, rule, timestamp);
SQL
}

# Which session wrote a row, on which host, through which entrypoint (CR-342).
# Without them an audit could not tell an interactive run from the plugin's own
# headless reviewers, which are 98% of the transcripts, nor isolate a session.
_metrics_migrate_session_tags() {
    local table column
    for table in violations sessions; do
        for column in session_id host entrypoint; do
            if ! _metrics_sql_read "PRAGMA table_info(${table});" | grep -q "|${column}|"; then
                _metrics_sql <<< "ALTER TABLE ${table} ADD COLUMN ${column} TEXT;" 2>/dev/null
            fi
        done
    done
}

# The tags of this hook's session, joined by 0x1f. Read from what
# session_files_bind already resolved, so no process is started for them.
# CLAUDE_CODE_ENTRYPOINT is kept for Claude Code only: a Codex session started
# from a Claude Code Bash tool inherits that variable from its parent.
metrics_session_tags() {
    local host="${CRAFTSMAN_SESSION_HOST:-}" entrypoint=""
    if [[ "$host" == claude-code && "${CLAUDE_CODE_ENTRYPOINT:-}" =~ ^[a-z][a-z0-9-]{0,31}$ ]]; then
        entrypoint="$CLAUDE_CODE_ENTRYPOINT"
    fi
    printf '%s\037%s\037%s' "${CRAFTSMAN_SESSION_ID:-}" "$host" "$entrypoint"
}

_metrics_migrate_source_column() {
    local table
    for table in violations corrections; do
        if ! _metrics_sql_read "PRAGMA table_info(${table});" | grep -q '|source|'; then
            _metrics_sql <<< "ALTER TABLE ${table} ADD COLUMN source TEXT NOT NULL DEFAULT 'session';" 2>/dev/null
        fi
    done
}

# Everything now routes through _metrics_sql, so a missing CLI degrades to
# the python fallback instead of an empty file and swallowed inserts.
metrics_init() {
    [[ -z "$METRICS_DB" ]] && return 0
    if ! _metrics_has_cli; then
        echo "craftsman: sqlite3 CLI not found, metrics use the python fallback" >&2
    fi
    mkdir -p "$METRICS_DB_DIR"
    _metrics_migrate_legacy_location
    _metrics_create_core_tables
    _metrics_create_corrections_table
    _metrics_create_haiku_runs_table
    _metrics_create_hook_runs_table
    _metrics_migrate_severity_info
    _metrics_migrate_writes_count
    _metrics_migrate_correction_outcomes
    _metrics_migrate_source_column
    _metrics_migrate_file_path_column
    _metrics_migrate_session_tags
    _metrics_create_verdicts_table
    _metrics_migrate_haiku_content_hash
    _metrics_stamp_schema
}

# The schema stamp. metrics_init probes the schema 14 times to find which
# migrations a database still needs, and post-write ran it on every Write to
# rediscover what SessionStart had already migrated (CR-278). PRAGMA
# user_version holds a checksum of this file: a database stamped by this
# library costs one read, and any edit here runs the migrations again once.
_metrics_schema_stamp() {
    local sum
    sum=$(cksum < "${METRICS_LIB_DIR}/metrics-db.sh" 2>/dev/null) || return 1
    printf '%s' "$(( ${sum%% *} % 2147483647 + 1 ))"
}

_metrics_stamp_schema() {
    local stamp
    stamp=$(_metrics_schema_stamp) || return 0
    printf 'PRAGMA user_version = %s;\n' "$stamp" | _metrics_sql >/dev/null 2>&1 || true
}

# metrics_init for a hook that only writes rows: one read when the stamp is
# current, the whole migration otherwise (missing database included).
metrics_init_once() {
    [[ -z "$METRICS_DB" ]] && return 0
    local stamp stored=""
    stamp=$(_metrics_schema_stamp) || { metrics_init; return; }
    [[ -f "$METRICS_DB" ]] && stored=$(_metrics_sql_read "PRAGMA user_version;")
    [[ "$stored" == "$stamp" ]] && return 0
    metrics_init
}

# What the file looked like when the verifier last judged it. A CLEAN on the
# SAME content that carried a finding is the model changing its mind, not the
# developer fixing anything: measured by two reviewers, a stub answering a
# refusal or nothing closed every earlier finding as "fixed". Closing is
# allowed only when the content moved between the two verdicts.
_metrics_migrate_haiku_content_hash() {
    if ! _metrics_sql_read "PRAGMA table_info(haiku_runs);" | grep -q '|content_hash|'; then
        _metrics_sql <<< "ALTER TABLE haiku_runs ADD COLUMN content_hash TEXT;" 2>/dev/null
    fi
    if ! _metrics_sql_read "PRAGMA table_info(haiku_runs);" | grep -q '|backend|'; then
        _metrics_sql <<< "ALTER TABLE haiku_runs ADD COLUMN backend TEXT;" 2>/dev/null
    fi
    # The witness belongs to ONE file. Looked up by the directory bucket, a run
    # on B.php supplied the hash for A.php next door, and an unchanged A was
    # closed as fixed (review of main eb54d13, CR-173). Rows written before
    # this column carry NULL and are never anybody's witness.
    if ! _metrics_sql_read "PRAGMA table_info(haiku_runs);" | grep -q '|file_path|'; then
        _metrics_sql <<< "ALTER TABLE haiku_runs ADD COLUMN file_path TEXT;" 2>/dev/null
    fi
}

# metrics_content_hash <file>: sha256 of the content, empty when unreadable.
metrics_content_hash() {
    [[ -n "${1:-}" && -f "$1" ]] || return 0
    shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1
}

# The identity of a project is its git toplevel, not the directory the session
# happened to start in. Hashing $PWD filed the same repository under a
# different project for every subdirectory worked from, quietly splitting one
# history into several and truncating every trend built on it.
_METRICS_PROJECT_ROOT=""
_METRICS_PROJECT_ROOT_FOR=""
_METRICS_PROJECT_COMMON=""
# metrics_project_resolve: resolves the root in THIS shell. Every reader asks
# through $(...), a subshell that keeps nothing it computes, so the git call
# ran four times per write (CR-278). A hook calls this once; the subshells
# inherit the answer.
metrics_project_resolve() {
    # Keyed on $PWD rather than computed once: a hook is one process and would
    # not notice, but a long-lived shell that changes directory would keep
    # answering for the project it started in.
    if [[ "$_METRICS_PROJECT_ROOT_FOR" != "$PWD" ]]; then
        _METRICS_PROJECT_ROOT_FOR="$PWD"
        _METRICS_PROJECT_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")
        _METRICS_PROJECT_COMMON=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
    fi
}

# The checkout a file belongs to, when it is the project's or another worktree
# of the same repository, empty otherwise. Sessions that edit in a sibling
# worktree (`git worktree add ../shop-wt-x`) filed every row under
# <outside-project> with no file: 93.2% of a month of rows (CR-342). Same
# repository means the same git common directory, so a foreign checkout is
# still refused and its path never reaches a database meant to be shared.
# The physical form of a path whose last directories may not exist yet: a
# refusal before write names a file in a directory not created yet. Resolved
# from the nearest existing ancestor, the rest put back.
_metrics_physical_path() {
    local directory="${1%/*}" rest="${1##*/}"
    while [[ -n "$directory" && ! -d "$directory" ]]; do
        rest="${directory##*/}/${rest}"
        directory="${directory%/*}"
    done
    [[ -n "$directory" ]] || return 1
    directory=$(cd "$directory" 2>/dev/null && pwd -P) || return 1
    printf '%s/%s' "$directory" "$rest"
}

_metrics_checkout_for() {
    local file="$1" project_root answer top
    project_root=$(_metrics_project_root)
    [[ "$file" == "$project_root"/* ]] && { printf '%s' "$project_root"; return 0; }
    [[ -n "${_METRICS_PROJECT_COMMON:-}" && "$file" == /* ]] || return 0
    file=$(_metrics_physical_path "$file") || return 0
    # One process for both answers: this runs for the pattern and the path of
    # every finding outside the session's own checkout.
    answer=$(git -C "${file%/*}" rev-parse --show-toplevel --path-format=absolute --git-common-dir 2>/dev/null) \
        || answer=$(_metrics_git_from_ancestor "$file") || return 0
    top="${answer%%$'\n'*}"
    [[ "${answer#*$'\n'}" == "$_METRICS_PROJECT_COMMON" && "$file" == "$top"/* ]] || return 0
    printf '%s' "$top"
}

_metrics_git_from_ancestor() {
    local directory="${1%/*}"
    while [[ -n "$directory" && ! -d "$directory" ]]; do directory="${directory%/*}"; done
    [[ -n "$directory" ]] || return 1
    git -C "$directory" rev-parse --show-toplevel --path-format=absolute --git-common-dir 2>/dev/null
}

_metrics_project_root() {
    metrics_project_resolve
    printf '%s' "$_METRICS_PROJECT_ROOT"
}

metrics_project_hash() {
    _metrics_project_root | tr -d '\n' | shasum -a 256 | cut -d' ' -f1
}

metrics_file_pattern() {
    local file="$1" project_root directory
    project_root=$(_metrics_project_root)
    # Both sides in the same form before comparing. `git rev-parse
    # --show-toplevel` answers with the PHYSICAL path, and a session started
    # through a symlinked directory (/tmp on macOS is /private/tmp, and a
    # worktree under a symlinked home is the everyday case) hands this function
    # the logical one: the prefix test then failed for files that are plainly
    # inside the project, and every one of them was filed under
    # <outside-project>, which is the column every trend groups by.
    if [[ "$file" == /* && "$file" != "$project_root"/* ]]; then
        directory="${file%/*}"
        if [[ -d "$directory" ]]; then
            directory=$(cd "$directory" 2>/dev/null && pwd -P) || directory=""
            [[ -n "$directory" ]] && file="${directory}/${file##*/}"
        fi
    fi
    # A prefix strip is not a containment check: an outside file silently kept
    # its absolute path, so the developer's home directory was recorded into a
    # database consolidate-metrics.sh is built to share. An outside file has no
    # project-relative meaning to record in the first place.
    project_root=$(_metrics_checkout_for "$file")
    if [[ -z "$project_root" ]]; then
        printf '%s\n' "<outside-project>"
        return 0
    fi
    # Any extension, not just php|ts|tsx: the narrow list left every .py and
    # .sh violation carrying a full path through the branch above.
    echo "${file#"$project_root"/}" | sed -E 's/\/[^\/]+\.([A-Za-z0-9]+)$/\/**\/*.\1/'
}

# A rule id is an identifier. 21 rows hold source fragments such as
# "// Start...')" because the id was taken from whatever the caller passed,
# and a validator that mis-parses a line then writes that line into the
# column every trend groups by.
_metrics_rule_is_valid() {
    [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_-]{1,39}$ ]]
}

# The project-relative path of a file, or empty when it is not inside the
# project. Physical on both sides before comparing, for the same reason
# metrics_file_pattern resolves: `git rev-parse --show-toplevel` answers with
# the physical path, and a session started through a symlinked directory hands
# this the logical one.
metrics_relative_path() {
    local file="$1" project_root directory
    [[ -z "$file" ]] && return 0
    project_root=$(_metrics_project_root)
    if [[ "$file" != /* ]]; then
        file="$PWD/$file"
    fi
    directory="${file%/*}"
    if [[ -d "$directory" ]]; then
        directory=$(cd "$directory" 2>/dev/null && pwd -P) || directory=""
        [[ -n "$directory" ]] && file="${directory}/${file##*/}"
    fi
    # Containment, not a prefix strip: a verdict naming
    # `../../../../.ssh/config` must not write a path outside the project into
    # a database consolidate-metrics.sh shares between machines.
    project_root=$(_metrics_checkout_for "$file")
    [[ -n "$project_root" ]] || return 0
    printf '%s' "${file#"$project_root"/}"
}

# One interpreter start per WRITE, not per finding.
#
# A front-end that reports several findings on one file opens a queue with
# `metrics_violations_queue_open` and closes it with
# `metrics_violations_queue_flush`; between the two, every row is appended to
# a file and inserted together in one python3 start. Measured on a write with
# five findings: five interpreter starts of ~40ms each, the largest single
# cost left on that path (tests/perf/test-hook-latency.sh, the "3 violations"
# row). A caller that never opened a queue inserts immediately, exactly as
# before, so a validator, a gate or a test that records one row keeps working
# with no flush to remember.
#
# Rows are delimited by the unit separator (0x1f) and newline, both of which a
# rule id, a severity and a project-relative path cannot carry: the rule id is
# validated, the hook refuses a path with a newline, and 0x1f is not a
# character anyone types into a file name. metrics-query.py --batch refuses a
# row with the wrong shape rather than guessing where a field ended.
_METRICS_VIOLATIONS_QUEUE=""
_METRICS_PROJECT_HASH=""

# A mktemp name, never one built from $$: a queue a killed process left under
# the same id was truncated by the next process to get it, or flushed as its
# own rows (CR-414). The flush is registered here, so every exit path of the
# shell that opened the queue inserts its rows and removes the file.
metrics_violations_queue_open() {
    [[ -z "$METRICS_DB" ]] && return 0
    _METRICS_VIOLATIONS_QUEUE=$(mktemp "${METRICS_DB_DIR}/violations-queue.XXXXXX" 2>/dev/null) \
        || { _METRICS_VIOLATIONS_QUEUE=""; return 0; }
    exit_actions_add metrics_violations_queue_flush
}

metrics_violations_queue_flush() {
    [[ -z "$METRICS_DB" ]] && return 0
    local queue="$_METRICS_VIOLATIONS_QUEUE"
    _METRICS_VIOLATIONS_QUEUE=""
    [[ -n "$queue" && -s "$queue" ]] || { rm -f "$queue" 2>/dev/null; return 0; }
    python3 "${METRICS_LIB_DIR}/metrics-query.py" --batch "$METRICS_DB" \
        "INSERT INTO violations (project_hash, rule, file_pattern, severity, blocked, ignored, source, file_path, session_id, host, entrypoint) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" \
        < "$queue"
    rm -f "$queue" 2>/dev/null || true
}

metrics_record_violation() {
    [[ -z "$METRICS_DB" ]] && return 0
    local rule="$1"
    local file_pattern="$2"
    local severity="$3"
    local blocked="${4:-0}"
    local ignored="${5:-0}"
    local file="${6:-}"
    _metrics_rule_is_valid "$rule" || return 0
    # The hash is a property of the project, not of the finding: four forks
    # (root, tr, shasum, cut) once per hook rather than once per row.
    [[ -n "$_METRICS_PROJECT_HASH" ]] || _METRICS_PROJECT_HASH=$(metrics_project_hash)
    local relative
    relative=$(metrics_relative_path "$file")
    if [[ -n "$_METRICS_VIOLATIONS_QUEUE" ]]; then
        printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' \
            "$_METRICS_PROJECT_HASH" "$rule" "$file_pattern" "$severity" "$blocked" "$ignored" "$(metrics_source)" "$relative" "$(metrics_session_tags)" \
            >> "$_METRICS_VIOLATIONS_QUEUE"
    else
        python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
            "INSERT INTO violations (project_hash, rule, file_pattern, severity, blocked, ignored, source, file_path, session_id, host, entrypoint) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" \
            "$_METRICS_PROJECT_HASH" "$rule" "$file_pattern" "$severity" "$blocked" "$ignored" "$(metrics_source)" "$relative" \
            "${CRAFTSMAN_SESSION_ID:-}" "${CRAFTSMAN_SESSION_HOST:-}" "$(metrics_session_tags | cut -d $'\037' -f3)"
    fi
    _metrics_tally_session "$blocked" "$ignored"
}

# One line per finding for THIS session, read at SessionEnd. It used to derive
# its counters by re-querying this table over a window of the session's own
# duration, which counts every other session's rows on the same project: 236
# sessions in one day reported 16236 warnings against 1353 actually recorded.
# It lives here rather than in the caller because the pack validators record
# straight through this function and would otherwise go uncounted.
_metrics_tally_session() {
    local blocked="$1" ignored="$2" kind="warned"
    [[ "$blocked" == "1" ]] && kind="blocked"
    [[ "$ignored" == "1" ]] && kind="ignored"
    local tally="${METRICS_DB_DIR}/session-violations"
    if type session_file >/dev/null 2>&1; then
        tally=$(session_file session-violations)
    elif [[ -n "${CRAFTSMAN_SESSION_ID:-${CODEX_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}}" ]]; then
        tally="${METRICS_DB_DIR}/session-violations-$(printf '%s' "${CRAFTSMAN_SESSION_ID:-${CODEX_SESSION_ID:-$CLAUDE_CODE_SESSION_ID}}" | tr -cd 'A-Za-z0-9_-' | cut -c1-64)"
    fi
    echo "$kind" >> "$tally" 2>/dev/null || true
}

# metrics_record_haiku_run <hook> <verdict> <findings> <duration_ms> [file]
metrics_record_haiku_run() {
    [[ -z "$METRICS_DB" ]] && return 0
    local hook="$1" verdict="$2" findings="${3:-0}" duration_ms="${4:-0}" file="${5:-}"
    case "$verdict" in
        clean|findings|unavailable) ;;
        *)
            # Loud, not silent. A verdict this function does not know is a
            # caller bug, and returning 0 with no row written is the exact
            # "recorded nothing while reporting success" shape this whole
            # feature exists to remove.
            echo "craftsman: metrics_record_haiku_run refused an unknown verdict '${verdict}'" >&2
            return 0
            ;;
    esac
    [[ "$findings" =~ ^[0-9]+$ ]] || findings=0
    [[ "$duration_ms" =~ ^[0-9]+$ ]] || duration_ms=0
    local project_hash pattern="" content_hash="" relative=""
    project_hash=$(metrics_project_hash)
    [[ -n "$file" ]] && pattern=$(metrics_file_pattern "$file")
    [[ -n "$file" ]] && content_hash=$(metrics_content_hash "$file")
    [[ -n "$file" ]] && relative=$(metrics_relative_path "$file")
    # The backend that answered (claude-cli, codex-cli, or none for an
    # unavailable run): a review Claude answered from a Codex session is not a
    # Claude Code session, and the two are told apart here, not by the host.
    python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
        "INSERT INTO haiku_runs (project_hash, hook, verdict, findings, duration_ms, file_pattern, content_hash, backend, file_path) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)" \
        "$project_hash" "$hook" "$verdict" "$findings" "$duration_ms" "$pattern" "$content_hash" "${SEMANTIC_BACKEND_USED:-none}" "$relative"
}

# metrics_haiku_last_finding_hash <file>: the content hash recorded with the
# most recent run that reported findings on this exact file, empty when none.
metrics_haiku_last_finding_hash() {
    [[ -z "$METRICS_DB" ]] && return 0
    local file="$1"
    local project_hash relative
    project_hash=$(metrics_project_hash)
    relative=$(metrics_relative_path "$file")
    [[ -z "$relative" ]] && return 0
    python3 "${METRICS_LIB_DIR}/metrics-query.py" --raw "$METRICS_DB" \
        "SELECT COALESCE(content_hash, '') FROM haiku_runs
         WHERE project_hash=? AND file_path=? AND verdict='findings'
         ORDER BY id DESC LIMIT 1" \
        "$project_hash" "$relative" 2>/dev/null || true
}

# The rules this layer last recorded for one file, from its most recent run.
#
# The layer has to close its own loop. The correction learning loop cannot do
# it: it keys on the DIRECTORY bucket and treats "absent from this write's
# findings" as fixed, so a HAIKU rule fed into it would be marked fixed by the
# next write to any file in the same directory, whether or not anything was
# fixed. A rate built that way would read 100% forever. The verifier runs again
# on the same file, so the honest comparison is against its own previous
# verdict.
metrics_haiku_previous_rules() {
    [[ -z "$METRICS_DB" ]] && return 0
    local file="$1"
    local project_hash relative
    project_hash=$(metrics_project_hash)
    relative=$(metrics_relative_path "$file")
    [[ -z "$relative" ]] && return 0
    python3 "${METRICS_LIB_DIR}/metrics-query.py" --raw "$METRICS_DB" \
        "SELECT DISTINCT rule FROM violations
         WHERE project_hash=? AND source='haiku' AND file_path=?
           AND timestamp=(SELECT MAX(timestamp) FROM violations
                          WHERE project_hash=? AND source='haiku' AND file_path=?)" \
        "$project_hash" "$relative" "$project_hash" "$relative" 2>/dev/null || true
}

metrics_record_session() {
    [[ -z "$METRICS_DB" ]] && return 0
    local duration="$1"
    local skills="$2"
    local agents="$3"
    local blocked="$4"
    local warned="$5"
    local writes="${6:-0}"
    local project_hash
    project_hash=$(metrics_project_hash)
    python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
        "INSERT INTO sessions (project_hash, duration_seconds, skills_used, agents_spawned, violations_blocked, violations_warned, writes_count, session_id, host, entrypoint) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" \
        "$project_hash" "$duration" "$skills" "$agents" "$blocked" "$warned" "$writes" \
        "${CRAFTSMAN_SESSION_ID:-}" "${CRAFTSMAN_SESSION_HOST:-}" "$(metrics_session_tags | cut -d $'\037' -f3)"
}

metrics_record_correction() {
    [[ -z "$METRICS_DB" ]] && return 0
    local rule="$1"
    local file_pattern="$2"
    local action="$3"
    local context="${4:-}"
    local file="${5:-}"
    local project_hash relative
    project_hash=$(metrics_project_hash)
    relative=$(metrics_relative_path "$file")
    python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
        "INSERT INTO corrections (project_hash, rule, file_pattern, action, context, source, file_path) VALUES (?, ?, ?, ?, ?, ?, ?)" \
        "$project_hash" "$rule" "$file_pattern" "$action" "$context" "$(metrics_source)" "$relative"
}

# metrics_record_corrections_batch <action> <context>: one correction per
# `<rule>\t<file>` line on stdin, all inserted by one python3 start. SessionEnd
# closes every advisory finding still pending at once, under a 1.5 s budget
# that one interpreter per finding would spend. Same rows, same separator and
# same refusal of a malformed id as the violations queue above.
metrics_record_corrections_batch() {
    [[ -z "$METRICS_DB" ]] && return 0
    local action="$1" context="$2" rule file rows=""
    [[ -n "$_METRICS_PROJECT_HASH" ]] || _METRICS_PROJECT_HASH=$(metrics_project_hash)
    while IFS=$'\t' read -r rule file; do
        _metrics_rule_is_valid "$rule" || continue
        rows+=$(printf '%s\037%s\037%s\037%s\037%s\037%s\037%s' "$_METRICS_PROJECT_HASH" "$rule" \
            "$(metrics_file_pattern "$file")" "$action" "$context" "$(metrics_source)" "$(metrics_relative_path "$file")")$'\n'
    done
    [[ -n "$rows" ]] || return 0
    printf '%s' "$rows" | python3 "${METRICS_LIB_DIR}/metrics-query.py" --batch "$METRICS_DB" \
        "INSERT INTO corrections (project_hash, rule, file_pattern, action, context, source, file_path) VALUES (?, ?, ?, ?, ?, ?, ?)"
}

# metrics_record_hook_runs <runs file>: the session's hook-runs lines, one
# `<event>\t<handler>\t<outcome>` per run, folded into one row per (event,
# handler) and inserted by one python3 start. A line that is not three fields,
# or whose outcome is not silent, spoke or blocked, is skipped.
metrics_record_hook_runs() {
    [[ -n "$METRICS_DB" && -s "${1:-}" ]] || return 0
    local tags hash="${_METRICS_PROJECT_HASH:-$(metrics_project_hash)}"
    tags=$(metrics_session_tags)
    # The prefix through the environment: awk -v reads a backslash as an escape.
    HOOK_RUNS_PREFIX="${hash}"$'\037'"${tags%$'\037'*}" awk -F'\t' '
        NF == 3 && $1 ~ /^[A-Za-z]+$/ && $2 ~ /^[A-Za-z0-9_-]+$/ && $3 ~ /^(silent|spoke|blocked)$/ {
            key = $1 "\037" $2; runs[key]++
            spoke[key] += ($3 == "spoke"); blocked[key] += ($3 == "blocked")
        }
        END { for (key in runs) printf "%s\037%s\037%d\037%d\037%d\n", ENVIRON["HOOK_RUNS_PREFIX"], key, runs[key], spoke[key], blocked[key] }
    ' "$1" 2>/dev/null | python3 "${METRICS_LIB_DIR}/metrics-query.py" --batch "$METRICS_DB" \
        "INSERT INTO hook_runs (project_hash, session_id, host, event, handler, runs, spoke, blocked) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
}

# The three numbers the semantic layer has to earn its place with.
#
# Written as one query script rather than as rows for a model to add up: this
# decides whether a paid layer stays on by default, and a decision that opens
# or closes a gate cannot depend on arithmetic done in prose.
#
#   1. share of Haiku findings with no Level 1 finding on the same file
#      pattern in the window. Only that share justifies a second layer.
#   2. the fixed rate of Haiku findings, comparable to Level 1's own.
#   3. Haiku seconds spent per accepted finding.
metrics_haiku_report() {
    [[ -z "$METRICS_DB" ]] && return 0
    local days="${1:-30}"
    local project_hash
    project_hash=$(metrics_project_hash)
    python3 "${METRICS_LIB_DIR}/haiku_report.py" "$METRICS_DB" "$project_hash" "$days"
}

# metrics_record_verdict <rule> <right|wrong> [file] [note]
#
# A human says whether a finding was correct. The only writer of the `verdict`
# column, and the reason the acceptance report can tell "this rule is wrong"
# from "this rule is inconvenient". Refuses anything but the two words: a
# verdict column that accepts free text stops being a measurement.
metrics_record_verdict() {
    [[ -z "$METRICS_DB" ]] && return 0
    local rule="$1" verdict="$2" file="${3:-}" reason="${4:-}" source="${5:-review}" project_hash relative
    _metrics_rule_is_valid "$rule" || return 0
    case "$verdict" in
        right|wrong) ;;
        *)
            echo "craftsman: metrics_record_verdict takes right or wrong, not '${verdict}'" >&2
            return 0
            ;;
    esac
    case "$source" in
        inline|review) ;;
        *) echo "craftsman: metrics_record_verdict source is inline or review, not '${source}'" >&2; return 0 ;;
    esac
    # A file that does not exist is a typo, and a verdict filed under a typo
    # is a row nobody will ever find again. Refused by name, not written.
    if [[ -n "$file" && ! -f "$file" ]]; then
        echo "craftsman: metrics_record_verdict: no such file '${file}', verdict not recorded" >&2
        return 0
    fi
    project_hash=$(metrics_project_hash)
    relative=$(metrics_relative_path "$file")
    python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
        "INSERT INTO verdicts (project_hash, rule, file_path, verdict, reason, source) VALUES (?, ?, ?, ?, ?, ?)" \
        "$project_hash" "$rule" "$relative" "$verdict" "$reason" "$source" || return 0
    # Said on stderr and only for a review: a hook's stdout is its JSON.
    [[ "$source" == "review" ]] && echo "craftsman: verdict recorded, ${rule} ${verdict}${relative:+ on ${relative}}" >&2
    return 0
}

# metrics_ignore_verdict <file> <rule>: "wrong|reason" or "right|reason" when
# the suppression on that rule carries a reason in the grammar the developer
# is offered at block time, nothing otherwise. The marker, the rule, then
# `(wrong: Doctrine proxies subclass entities)` or `(debt: shipping Friday,
# fix in #123)`.
#
# `debt` is a verdict of right (the rule is correct, the code is not, and it
# is being carried on purpose). A bare marker says nothing about the rule,
# and records nothing: that is the loop refusing to guess.
metrics_ignore_verdict() {
    local file="$1" rule="$2" match
    match=$(grep -oE "craftsman-ignore:[^(]*\b${rule}\b[^(]*\((wrong|right|debt):[^)]*\)" "$file" 2>/dev/null | head -1) || true
    [[ -n "$match" ]] || return 1
    local keyword reason
    keyword=${match##*\(}; keyword=${keyword%%:*}
    reason=${match#*\(${keyword}: }; reason=${reason%)}
    # `(debt: why, until: trigger)`: the trigger retires the debt, it is not
    # the reason (CR-352).
    reason=${reason%%, until:*}
    case "$keyword" in
        wrong) echo "wrong|${reason}" ;;
        *) echo "right|${reason}" ;;
    esac
}

# Acceptance per rule, fixed / (fixed + ignored), and the share of violations
# with no recorded outcome (#44). A script, not rows for a model to add up:
# it proposes relaxing a gate.
metrics_acceptance_report() {
    [[ -z "$METRICS_DB" ]] && return 0
    # The day count is optional and comes first; `--threshold 40` alone must
    # not read 40 as the day count.
    local days=90
    [[ $# -gt 0 && "$1" != --* ]] && { days="$1"; shift; }
    local project_hash
    project_hash=$(metrics_project_hash)
    python3 "${METRICS_LIB_DIR}/acceptance_report.py" "$METRICS_DB" "$project_hash" "$days" "$@"
}

metrics_corrections_30d() {
    [[ -z "$METRICS_DB" ]] && return 0
    local project_hash
    project_hash=$(metrics_project_hash)
    python3 "${METRICS_LIB_DIR}/metrics-query.py" "$METRICS_DB" \
        "SELECT rule, action, COUNT(*) as count FROM corrections WHERE project_hash=? AND timestamp > datetime('now','-30 days') GROUP BY rule, action ORDER BY count DESC" \
        "$project_hash"
}

# Correction learning summary for SessionStart injection
metrics_correction_trends() {
    [[ -z "$METRICS_DB" ]] && return 0
    local project_hash
    project_hash=$(metrics_project_hash)
    python3 -c "
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
ph = sys.argv[2]
# Top fixed rules (7 days)
fixed = db.execute('''
    SELECT rule, COUNT(*) as c FROM corrections
    WHERE project_hash=? AND action='fixed' AND timestamp > datetime('now','-7 days')
    GROUP BY rule ORDER BY c DESC LIMIT 5
''', (ph,)).fetchall()
# Top still-violated rules (7 days)
violated = db.execute('''
    SELECT rule, COUNT(*) as c FROM violations
    WHERE project_hash=? AND blocked=1 AND timestamp > datetime('now','-7 days')
    GROUP BY rule ORDER BY c DESC LIMIT 5
''', (ph,)).fetchall()
parts = []
if fixed:
    parts.append('Recently fixed: ' + ', '.join(f'{r}({c}x)' for r,c in fixed))
if violated:
    parts.append('Recurring violations: ' + ', '.join(f'{r}({c}x)' for r,c in violated))
if parts:
    print(' | '.join(parts))
db.close()
" "$METRICS_DB" "$project_hash" 2>/dev/null || true
}

# Machine-wide variant of metrics_correction_trends: same shape, no project
# filter. The Hermes gateway process does not live in any workspace, so a
# project-scoped query from its cwd returns nothing; habits are per machine
# anyway (ADR-0029 inject).
metrics_correction_trends_global() {
    [[ -z "$METRICS_DB" ]] && return 0
    python3 -c "
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
fixed = db.execute('SELECT rule, COUNT(*) as c FROM corrections '
    \"WHERE action='fixed' AND timestamp > datetime('now','-7 days') \"
    'GROUP BY rule ORDER BY c DESC LIMIT 5').fetchall()
violated = db.execute('SELECT rule, COUNT(*) as c FROM violations '
    \"WHERE blocked=1 AND timestamp > datetime('now','-7 days') \"
    'GROUP BY rule ORDER BY c DESC LIMIT 5').fetchall()
parts = []
if fixed:
    parts.append('Recently fixed: ' + ', '.join(f'{r}({c}x)' for r, c in fixed))
if violated:
    parts.append('Recurring violations: ' + ', '.join(f'{r}({c}x)' for r, c in violated))
if parts:
    print(' | '.join(parts))
db.close()
" "$METRICS_DB" 2>/dev/null || true
}
