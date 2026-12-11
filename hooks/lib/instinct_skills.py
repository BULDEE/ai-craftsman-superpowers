"""Codification (ADR-0020): an approved instinct becomes a skill on disk.

Split from instincts.py, which extracts and lists candidates: everything here
writes a file a host loads into the model's context, so every input is treated
as untrusted, every destination is validated, and Approve and the review
preview share one builder (ADR-0031).
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runtime_paths  # noqa: E402


def _slugify(rule: str) -> str:
    return "".join(char.lower() if char.isalnum() else "-" for char in rule).strip("-")


# A skill's `name` follows the Agent Skills format (agentskills.io/specification,
# which the Codex skills page, developers.openai.com/codex/skills, defers to,
# while code.claude.com/docs/en/skills states no other limit): 1 to 64 characters,
# lowercase a-z, 0-9 and single hyphens, no hyphen at either end. The code leads
# the name, so two rules that share a wording stay two skills, and the code-only
# skill an earlier version wrote is found from it (CR-434).
_NAME_MAX = 64
_PREFIX = {"project": "learned-", "global": "learned-global-"}


def _code_only_name(rule: str, scope: str) -> str:
    return _PREFIX[scope] + _slugify(rule)


def skill_name(rule: str, scope: str = "project") -> str:
    """learned-<code>-<words> from the registry wording, cut on a hyphen at
    the format's cap. The code-only name when the wording slugs to nothing."""
    code_only = _code_only_name(rule, scope)
    words = re.sub(r"[^a-z0-9]+", "-", _rule_info(rule)["rule_text"].lower()).strip("-")
    if not words:
        return code_only
    name = re.sub(r"-+", "-", f"{code_only}-{words}")
    return name if len(name) <= _NAME_MAX else name[:_NAME_MAX + 1].rsplit("-", 1)[0]


def rule_label(rule: str) -> str:
    """The rule as a person deciding on it reads it: its code, then its wording."""
    wording = _rule_info(rule)["rule_text"]
    return f"{rule} ({wording})" if wording else rule


# How the description and the title name the rule: with its wording when the
# registry has one, by its code alone otherwise, which is the text every skill
# carried before CR-434.
def _labels(rule: str) -> tuple[str, str]:
    wording = _rule_info(rule)["rule_text"]
    if not wording:
        return rule, rule
    return f"{rule}: {wording}", f"{wording} ({rule})"


def _today() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%d")


# A generated skill is loaded into the model's context as background knowledge,
# so every field interpolated into it is an instruction channel. Two of them are
# not plugin-controlled: pattern_summary comes from a correction's context, and
# the evidence lines carry file_pattern, which is a path out of the audited
# repository. A newline in either one closes the markdown body and lets the rest
# of the string read as fresh instructions - or, at the top of the file, as more
# YAML frontmatter. Collapse to a single line, drop the characters that would
# terminate the inline-code fence, and cap the length.
_UNTRUSTED_MAX = 200


def _untrusted(text: str, limit: int = _UNTRUSTED_MAX) -> str:
    collapsed = " ".join(str(text or "").split())
    stripped = "".join(char for char in collapsed if char.isprintable() and char != "`")
    if len(stripped) > limit:
        stripped = stripped[:limit] + "..."
    return stripped


# metrics-db.sh validates a rule id before it writes one, but this module is a
# second front door: it reads rows a previous version wrote, and rows written by
# anything else pointed at the same database. Validating here keeps the
# guarantee local instead of borrowing it from a caller three files away.
_RULE_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_-]{1,39}$")


def _safe_rule(rule: str) -> str:
    if not _RULE_RE.match(str(rule or "")):
        print(f"error: refusing to generate a skill for malformed rule id: {rule!r}",
              file=sys.stderr)
        sys.exit(1)
    return rule


# skills_dir is raw argv. _slugify already prevents the rule from walking out of
# it, but nothing stopped the directory itself from pointing anywhere writable.
# A generated skill only means something inside the project or the user's own
# Claude configuration; anywhere else is a write primitive, not a feature.
# The directories a host reads project and user skills from, and from nowhere
# deeper, as hooks/host-capabilities.json declares them (`skills_dir` under the
# project, `user_skills_dir` under $HOME). Claude Code: .claude/skills, measured
# with `claude -p --debug` (a skill one level deeper was never loaded; four
# releases of approvals went there). Codex: .agents/skills, documented at
# learn.chatgpt.com/docs/build-skills and listed by `codex debug prompt-input`
# on 0.154.0 (audit CR-117, C5). This module kept its own list of the first two,
# so on Grok `approve` refused .grok/skills, the one directory the matrix says
# Grok reads. A destination the consumer will never read is refused, not
# written; one the matrix does not declare is not guessed.
_MATRIX = Path(__file__).resolve().parents[1] / "host-capabilities.json"


def _host_dirs() -> dict:
    hosts = json.loads(_MATRIX.read_text()).get("hosts", {})
    return {name: (caps["skills_dir"], caps.get("user_skills_dir"))
            for name, caps in hosts.items() if caps.get("skills_dir")}


def _allowed_dirs() -> list[Path]:
    project = Path.cwd().resolve()
    allowed = []
    for skills_dir, user_dir in _host_dirs().values():
        allowed.append(project / skills_dir)
        if user_dir:
            allowed.append(Path(user_dir).expanduser().resolve())
    return allowed


def default_skills_dir(scope: str) -> str:
    """The current host's skills directory: the project's, or the user's for
    `global`. A host whose user directory is not measured gets none."""
    host = runtime_paths.host()
    skills_dir, user_dir = _host_dirs().get(host, (None, None))
    chosen = user_dir if scope == "global" else skills_dir and str(Path.cwd() / skills_dir)
    if not chosen:
        print(f"error: hooks/host-capabilities.json declares no {scope} skills directory for "
              f"{host}; pass the directory explicitly once it is measured", file=sys.stderr)
        sys.exit(1)
    return chosen


def _resolve_skills_dir(skills_dir: str | None, scope: str = "project") -> Path:
    target = Path(skills_dir or default_skills_dir(scope)).expanduser().resolve()
    # Exactly the declared directories, not "anything named .claude/skills": a
    # nested project/x/.agents/skills passed the name test and is a place no
    # host reads (review of ff99dd5, F4).
    allowed = _allowed_dirs()
    if target not in allowed:
        listed = ", ".join(f"{path}/<name>/SKILL.md" for path in allowed)
        print(f"error: no host loads a skill from {target}; a host loads one of {listed}",
              file=sys.stderr)
        sys.exit(1)
    return target


def _own_skill_dir(skills_dir: Path, name: str) -> Path:
    """The skill's directory, created, and neither it nor its SKILL.md a
    symlink: the directory under the validated root could be a link placed
    there beforehand, and the write followed it out of the project
    (independent verification, 2026-09-15)."""
    skill_dir = skills_dir / name
    skill_dir.mkdir(parents=True, exist_ok=True)
    target = skill_dir / "SKILL.md"
    if skill_dir.is_symlink() or target.is_symlink() or skill_dir.resolve() != skill_dir:
        print(f"error: {skill_dir} is a symlink; refusing to write a skill through it", file=sys.stderr)
        sys.exit(1)
    return skill_dir


# The description is pack text once a registry names the rule, so it is written
# as a JSON string, which is a YAML double-quoted scalar: no wording can close
# the frontmatter or add a key to it. The name is slug characters only.
SKILL_DESCRIPTION = ("Learned instinct for rule {head}. Holds the rule, its wording, and how often and where"
                     " this project fixed it ({occurrences} times across {distinct_files} files)."
                     " Follow that rule when writing matching code.")

SKILL_TEMPLATE = """---
name: {name}
description: {description}
user-invocable: false
---

# Learned Instinct: {title}

This project repeatedly fixed **{rule}**. This skill holds the rule, its wording, and how often and where it was fixed. Follow that rule when writing matching code.

## Pattern

{pattern}

## Evidence

{evidence}

## Provenance

- Source: {occurrences} recorded corrections across {distinct_files} files (confidence {confidence})
- Approved by human review on {today} via /craftsman:metrics
- Delete this file or run /craftsman:metrics to retire the instinct
"""


def _render_skill(candidate: tuple, contexts: list[tuple], approved_on: str) -> str:
    rule, summary, occurrences, distinct_files, confidence = candidate
    rule = _safe_rule(rule)
    head, title = _labels(rule)
    evidence = "\n".join(
        f"- `{_untrusted(fp, 120)}`: {_untrusted(ctx, 120)}" if ctx
        else f"- `{_untrusted(fp, 120)}`"
        for ctx, fp in contexts
    ) or "- (contexts not recorded)"
    description = SKILL_DESCRIPTION.format(head=head, occurrences=occurrences, distinct_files=distinct_files)
    return SKILL_TEMPLATE.format(
        name=skill_name(rule),
        description=json.dumps(description, ensure_ascii=True),
        title=title,
        rule=rule,
        occurrences=occurrences,
        distinct_files=distinct_files,
        confidence=confidence,
        pattern=_pattern_for(rule, summary),
        evidence=evidence,
        today=approved_on,
    )


def _load_candidate(conn: sqlite3.Connection, instinct_id: int) -> tuple:
    row = conn.execute(
        "SELECT project_hash, rule, pattern_summary, occurrences, distinct_files, confidence"
        " FROM instincts WHERE id = ? AND status = 'candidate'",
        (instinct_id,),
    ).fetchone()
    if row is None:
        print(f"error: no candidate instinct with id {instinct_id}", file=sys.stderr)
        sys.exit(1)
    return row


def _evidence_contexts(conn: sqlite3.Connection, project_hash: str, rule: str) -> list[tuple]:
    return conn.execute(
        "SELECT DISTINCT COALESCE(context, ''), file_pattern FROM corrections"
        " WHERE project_hash = ? AND rule = ? AND action = 'fixed'"
        " ORDER BY timestamp DESC LIMIT 3",
        (project_hash, rule),
    ).fetchall()


def approve(conn: sqlite3.Connection, instinct_id: int, skills_dir: str | None = None) -> None:
    project_hash, rule, summary, occurrences, distinct_files, confidence = _load_candidate(
        conn, instinct_id
    )
    root = _resolve_skills_dir(skills_dir)
    skill_dir = _own_skill_dir(root, skill_name(_safe_rule(rule)))
    content = _skill_for(conn, project_hash, (rule, summary, occurrences, distinct_files, confidence))
    (skill_dir / "SKILL.md").write_text(content)
    conn.execute(
        "UPDATE instincts SET status = 'approved', reviewed_at = datetime('now') WHERE id = ?",
        (instinct_id,),
    )
    conn.commit()
    print(f"approved: {skill_dir / 'SKILL.md'}")
    _retire_code_only(root, rule, "project")


_APPROVED_SKILLS = (
    "SELECT rule, pattern_summary, occurrences, distinct_files, confidence, reviewed_at"
    " FROM instincts WHERE project_hash = ? AND status = 'approved' ORDER BY rule"
)


def refresh_skills(conn: sqlite3.Connection, project_hash: str, skills_dir: str | None = None) -> None:
    """Rewrite the project's approved skills under their readable names, dated
    by their approval. Human-run only (ADR-0020), and a skill the user deleted
    stays retired: deleting it is how an instinct is retired."""
    root = _resolve_skills_dir(skills_dir)
    rows = conn.execute(_APPROVED_SKILLS, (project_hash,)).fetchall()
    if not rows:
        print("no approved instincts")
    for row in rows:
        rule = _safe_rule(row[0])
        if not _on_disk(root, rule):
            print(f"skipped: {rule} (no skill on disk)")
            continue
        skill_dir = _own_skill_dir(root, skill_name(rule))
        (skill_dir / "SKILL.md").write_text(_skill_for(conn, project_hash, row[:5] + ((row[5] or "")[:10],)))
        print(f"refreshed: {skill_dir / 'SKILL.md'}")
        _retire_code_only(root, rule, "project")


def _on_disk(root: Path, rule: str) -> bool:
    names = (skill_name(rule), _code_only_name(rule, "project"))
    return any(os.path.lexists(root / name) for name in names)


# The line that marks a skill the code-only template generated, by scope.
_CODE_ONLY_TITLE = {"project": "# Learned Instinct: {rule}", "global": "# Global Learned Instinct: {rule}"}


def _frontmatter(lines: list[str]) -> list[str]:
    if lines[:1] != ["---"] or "---" not in lines[1:]:
        return []
    return lines[1:lines.index("---", 1)]


# Why a code-only directory must stay, or "" when it is provably a skill the
# code-only template generated and holds nothing else. Nothing is followed
# through a symlink, and nothing the user may have written is judged ours.
def _keep_reason(code_only: Path, rule: str, scope: str) -> str:
    if code_only.is_symlink() or (code_only / "SKILL.md").is_symlink():
        return "symlink"
    if code_only.is_dir() and os.listdir(code_only) not in ([], ["SKILL.md"]):
        return "holds other files"
    return "" if _template_wrote(code_only, rule, scope) else "not a generated learned skill"


def _template_wrote(code_only: Path, rule: str, scope: str) -> bool:
    skill = code_only / "SKILL.md"
    try:
        lines = skill.read_text(errors="replace").splitlines() if skill.is_file() else []
    except OSError:
        lines = []
    return (f"name: {code_only.name}" in _frontmatter(lines)
            and _CODE_ONLY_TITLE[scope].format(rule=rule) in lines)


def _retire_code_only(root: Path, rule: str, scope: str) -> None:
    """Remove the code-only skill a readable one replaces, one file and one
    empty directory, never recursively. Name what stays and why."""
    code_only = root / _code_only_name(rule, scope)
    if code_only.name == skill_name(rule, scope) or not os.path.lexists(code_only):
        return
    reason = _keep_reason(code_only, rule, scope)
    if reason:
        print(f"kept: {code_only} ({reason})")
        return
    (code_only / "SKILL.md").unlink()
    code_only.rmdir()
    print(f"removed: {code_only}")


GLOBAL_DESCRIPTION = ("Cross-project learned instinct for rule {head}. Holds the rule, its wording, and how often"
                      " it was fixed, confirmed in {project_count} independent projects."
                      " Follow that rule when writing matching code.")

GLOBAL_TEMPLATE = """---
name: {name}
description: {description}
user-invocable: false
---

# Global Learned Instinct: {title}

This rule was approved independently in **{project_count} projects**, so it reflects how you work rather than one codebase's quirk. This skill holds the rule, its wording, and how often and in how many projects it was fixed. Follow that rule when writing matching code.

## Pattern

{pattern}

## Provenance

- Confirmed in {project_count} projects ({occurrences} corrections total)
- Promoted from project scope by human review on {today} via /craftsman:metrics
- Delete this file to retire the instinct globally
"""


def global_candidates(conn: sqlite3.Connection) -> list[tuple]:
    """Rules approved in 2+ distinct projects and not yet promoted globally."""
    return conn.execute(
        "SELECT rule, COUNT(DISTINCT project_hash) AS projects, SUM(occurrences),"
        " MAX(COALESCE(pattern_summary, ''))"
        " FROM instincts WHERE status = 'approved'"
        " GROUP BY rule HAVING projects >= 2"
    ).fetchall()


def promote(conn: sqlite3.Connection, rule: str, skills_dir: str | None = None) -> None:
    """Promote a rule to global scope. Human-invoked only, never automatic."""
    match = [row for row in global_candidates(conn) if row[0] == rule]
    if not match:
        print(f"error: {rule} is not approved in 2+ projects", file=sys.stderr)
        sys.exit(1)
    rule = _safe_rule(rule)
    root = _resolve_skills_dir(skills_dir, "global")
    skill_dir = _own_skill_dir(root, skill_name(rule, "global"))
    (skill_dir / "SKILL.md").write_text(_render_global(match[0]))
    print(f"promoted: {skill_dir / 'SKILL.md'}")
    _retire_code_only(root, rule, "global")


def _render_global(candidate: tuple) -> str:
    rule, projects, occurrences, summary = candidate
    head, title = _labels(rule)
    description = GLOBAL_DESCRIPTION.format(head=head, project_count=projects)
    return GLOBAL_TEMPLATE.format(
        name=skill_name(rule, "global"),
        description=json.dumps(description, ensure_ascii=True),
        title=title,
        project_count=projects,
        occurrences=occurrences,
        pattern=_pattern_for(rule, summary),
        today=_today(),
    )


# The rule's wording, owner and default severity, from the registry the hooks
# compile out of the pack manifests (CRAFTSMAN_RULE_REGISTRY, exported by
# rule_registry_init). Absent, the fields are empty: the queue still answers.
# An external pack writes these columns, so they are filtered like any text
# out of a repository.
_NO_RULE_INFO = {"rule_text": "", "rule_group": "", "rule_owner": "", "default_severity": ""}


def _rule_info(rule: str) -> dict:
    registry = os.environ.get("CRAFTSMAN_RULE_REGISTRY", "")
    try:
        rows = Path(registry).read_text().splitlines() if registry else []
    except OSError:
        rows = []
    for row in rows:
        columns = row.split("\t")
        if len(columns) >= 5 and columns[0] == rule:
            return {"rule_text": _untrusted(columns[4]), "rule_group": _untrusted(columns[1], 40),
                    "rule_owner": _untrusted(columns[3], 40), "default_severity": _untrusted(columns[2], 10)}
    return dict(_NO_RULE_INFO)


# hooks/post-write-check.sh records this context for every resolved advisory
# finding. It says the fix was advisory, not what the fix was, so it is no
# recorded context: a rename there is a rename here.
_UNINFORMATIVE_CONTEXTS = frozenset({"advisory finding resolved"})


def informative_context(context: str) -> str:
    """The recorded context, or "" when it says nothing about the fix."""
    text = str(context or "")
    return "" if " ".join(text.split()) in _UNINFORMATIVE_CONTEXTS else text


# The `## Pattern` body of every learned skill, project or global: the rule's
# wording first, then the recorded context when it says something. Each part is
# filtered once here (the wording by _rule_info), never the composed text, which
# would collapse the blank line between them. "See the rule definition" is left
# for a rule the registry does not know and nothing was recorded for.
def _pattern_for(rule: str, summary: str) -> str:
    wording = _rule_info(rule)["rule_text"]
    context = _untrusted(informative_context(summary))
    parts = [f"{rule}: {wording}."] if wording else []
    if context:
        parts.append(f"Recorded context: {context}")
    return "\n\n".join(parts) or f"See the {rule} rule definition in the active pack validators."


# One builder for the skill Approve writes and the preview the review shows,
# so the pane can promise what lands on disk. A sixth element, the approval
# date refresh-skills carries, dates the Provenance line, today otherwise.
def _skill_for(conn: sqlite3.Connection, project_hash: str, candidate: tuple) -> str:
    approved_on = candidate[5] if len(candidate) > 5 and candidate[5] else _today()
    contexts = _evidence_contexts(conn, project_hash, candidate[0])
    return _render_skill(candidate[:5], contexts, approved_on)
