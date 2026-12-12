#!/usr/bin/env python3
"""The practices a project already follows, and the rules it could be held to.

Reads three inputs practices.sh prepares, and writes nothing:

    practices.py <report.json> <rules.tsv> <languages.tsv> [--json]

report.json    the gate's own scan (`craftsman-ci --format json`): the
               per-language file count and every finding with its language.
rules.tsv      <id> <owner> <current severity> <no_outcome yes|no> <text>
languages.tsv  <language> <pack that declares it>

A rule is measured in each language of the pack that owns it. It is proposed
at `block` only when every measured language follows it in SHARE_THRESHOLD of
its files, with MIN_FILES files in at least one of them. A proposal raises or
confirms, never lowers: lowering stays the strictness question of setup.
"""

import json
import sys
from typing import NamedTuple, Optional

SHARE_THRESHOLD = 0.95
MIN_FILES = 10
CORE_OWNER = "core"
UNREADABLE = "conventions practices: nothing was measured, the scan printed no report with a scanned file."

PLAIN_VERDICTS = {
    "confirm": "proposed, confirm it at block (it already blocks)",
    "raise": "proposed, raise it from warn to block",
    "broken": f"not proposed, a language is under {SHARE_THRESHOLD:.0%} of files following it",
    "too_few_files": f"not proposed, no language has {MIN_FILES} files or more",
    "ignored": "not measured, the rule is ignored here, so the scan cannot see it broken",
}


class Scan(NamedTuple):
    """What the scan saw: files per language, their packs, the breaking files."""

    counts: dict
    packs: dict
    breaking: dict


def read_report(path: str) -> Optional[dict]:
    """The scan's report, or None when it has no scanned file to measure."""
    try:
        with open(path, encoding="utf-8") as handle:
            report = json.load(handle)
        scanned = report["summary"]["files_scanned"]
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return report if scanned else None


def _tsv_rows(path: str) -> list:
    with open(path, encoding="utf-8") as handle:
        return [line.rstrip("\n").split("\t") for line in handle if line.strip()]


def read_rules(path: str) -> list:
    """The rules a pack owns whose finding cannot vanish without a fix."""
    rules = []
    for row in _tsv_rows(path):
        rule, owner, current, no_outcome = row[:4]
        if owner == CORE_OWNER or no_outcome == "yes":
            continue
        text = row[4] if len(row) > 4 else ""
        rules.append({"rule": rule, "owner": owner, "current": current, "text": text})
    return rules


def read_languages(path: str) -> dict:
    return {row[0]: row[1] for row in _tsv_rows(path) if len(row) > 1}


def breaking_files(violations: list) -> dict:
    """(rule, language) -> the distinct files holding at least one finding."""
    breaking = {}
    for finding in violations:
        key = (finding.get("rule"), finding.get("language"))
        breaking.setdefault(key, set()).add(finding.get("file"))
    return breaking


def measure_languages(rule: dict, scan: Scan) -> list:
    entries = []
    for language in sorted(scan.counts):
        files = scan.counts[language]
        if scan.packs.get(language) != rule["owner"] or files < 1:
            continue
        following = files - len(scan.breaking.get((rule["rule"], language), ()))
        entries.append({"language": language, "files": files,
                        "following": following, "share": following / files})
    return entries


def verdict_of(current: str, entries: list) -> tuple:
    """(verdict, key, value): the action when proposed, the reason otherwise."""
    if current == "ignore":
        return "not_measured", "reason", "ignored"
    if max(entry["files"] for entry in entries) < MIN_FILES:
        return "not_proposed", "reason", "too_few_files"
    if any(entry["share"] < SHARE_THRESHOLD for entry in entries):
        return "not_proposed", "reason", "broken"
    return "proposed", "action", "confirm" if current == "block" else "raise"


def measure_practices(report: dict, rules: list, packs: dict) -> dict:
    counts = report["summary"].get("files_by_language") or {}
    scan = Scan(counts, packs, breaking_files(report.get("violations") or []))
    measured = []
    for rule in sorted(rules, key=lambda entry: entry["rule"]):
        entries = measure_languages(rule, scan)
        if not entries:
            continue
        verdict, key, value = verdict_of(rule["current"], entries)
        measured.append({"rule": rule["rule"], "text": rule["text"], "current": rule["current"],
                         "languages": entries, "verdict": verdict, key: value})
    proposal = {entry["rule"]: "block" for entry in measured if entry["verdict"] == "proposed"}
    return {"thresholds": {"share": SHARE_THRESHOLD, "min_files": MIN_FILES},
            "files_by_language": counts, "rules": measured, "proposal": proposal}


def render_rule(entry: dict) -> list:
    lines = [f"{entry['rule']}  {entry['text']}"]
    for language in entry["languages"]:
        lines.append(f"  {language['language']}: {language['following']}/{language['files']} files"
                     f" follow it ({language['share'] * 100:.1f}%)")
    plain = PLAIN_VERDICTS[entry.get("action") or entry.get("reason")]
    lines.append(f"  current: {entry['current']}. Verdict: {plain}.")
    return lines


def render_text(result: dict) -> str:
    lines = []
    for entry in result["rules"]:
        lines.extend(render_rule(entry))
    lines.append("")
    if result["proposal"]:
        lines.append("Proposed rules (not applied, nothing was written):")
        lines.append("rules:")
        lines.extend(f"  {rule}: block" for rule in result["proposal"])
    else:
        lines.append("No rule proposed.")
    lines.append("")
    lines.append("Not measured by this command: the rules the engine owns across languages,"
                 " and the rules whose finding can vanish without a fix (no_outcome).")
    return "\n".join(lines)


def main(argv: list) -> int:
    arguments = [argument for argument in argv if argument != "--json"]
    if len(arguments) != 3:
        sys.stderr.write("Usage: practices.py <report.json> <rules.tsv> <languages.tsv> [--json]\n")
        return 2
    report = read_report(arguments[0])
    if report is None:
        sys.stderr.write(UNREADABLE + "\n")
        return 1
    result = measure_practices(report, read_rules(arguments[1]), read_languages(arguments[2]))
    print(json.dumps(result, indent=2) if "--json" in argv else render_text(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
