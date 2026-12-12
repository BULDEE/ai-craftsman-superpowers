#!/usr/bin/env python3
"""
YAML parser for AI Craftsman Superpowers rules engine.

Replaces the 250+ line bash YAML parser with a robust Python implementation.
Supports two modes:
  - "config": Full .craft-config.yml parsing (strictness + rules + zones)
  - "rules":  Directory .craft-rules.yml parsing (rules section + zone)

Outputs JSON to stdout. Graceful degradation: works without PyYAML.
"""

from __future__ import annotations

import json
import os
import re
import sys


def parse_with_pyyaml(file_path: str) -> dict:
    """Parse YAML using PyYAML (preferred)."""
    import yaml
    with open(file_path, "r") as f:
        return yaml.safe_load(f) or {}


def _flush_rule(
    rules: dict, current_rule: str | None, current_rule_props: dict,
) -> None:
    if current_rule and current_rule_props:
        rules[current_rule] = current_rule_props


def _parse_top_level_line(
    stripped: str, result: dict, rules: dict,
    current_rule: str | None, current_rule_props: dict,
) -> tuple[bool, str | None, dict]:
    _flush_rule(rules, current_rule, current_rule_props)
    current_rule = None
    current_rule_props = {}

    if stripped.startswith("rules:"):
        return True, current_rule, current_rule_props

    scalar_match = re.match(r'^([A-Za-z_][A-Za-z0-9_]*):\s+(.+)$', stripped)
    if scalar_match:
        result[scalar_match.group(1)] = _unquote(scalar_match.group(2))
    return False, current_rule, current_rule_props


def _parse_rule_property(stripped: str, current_rule_props: dict) -> None:
    m_prop = re.match(r'^([a-z_]+):\s+(.+)$', stripped)
    if not m_prop:
        return

    key = m_prop.group(1)
    val = m_prop.group(2)

    if key in ("languages", "paths"):
        current_rule_props[key] = _parse_inline_array(val)
    elif key in ("pattern", "message"):
        current_rule_props[key] = _unescape_yaml_string(_unquote(val))
    else:
        current_rule_props[key] = _unquote(val)


def _parse_rule_definition(
    stripped: str, rules: dict,
    current_rule: str | None, current_rule_props: dict,
) -> tuple[str | None, dict]:
    m_short = re.match(
        r'^([A-Za-z_][A-Za-z0-9_]*):\s+(block|warn|ignore)\s*$', stripped,
    )
    m_long = re.match(r'^([A-Za-z_][A-Za-z0-9_]*):\s*$', stripped)

    if m_short:
        _flush_rule(rules, current_rule, current_rule_props)
        rules[m_short.group(1)] = m_short.group(2)
        return None, {}
    if m_long:
        _flush_rule(rules, current_rule, current_rule_props)
        return m_long.group(1), {}

    return current_rule, current_rule_props


def _dispatch_yaml_line(
    stripped: str, indent: int, in_rules: bool,
    result: dict, rules: dict,
    current_rule: str | None, current_rule_props: dict,
) -> tuple[bool, str | None, dict]:
    """Route a single YAML line to the appropriate handler."""
    if indent == 0:
        return _parse_top_level_line(
            stripped, result, rules, current_rule, current_rule_props,
        )
    if not in_rules:
        return in_rules, current_rule, current_rule_props
    if current_rule and indent >= 4:
        _parse_rule_property(stripped, current_rule_props)
        return in_rules, current_rule, current_rule_props
    new_rule, new_props = _parse_rule_definition(
        stripped, rules, current_rule, current_rule_props,
    )
    return in_rules, new_rule, new_props


def _content_lines(file_path: str):
    """Each line that carries content, with its indentation: blanks and comments are skipped."""
    with open(file_path, "r") as f:
        for raw_line in f:
            line = raw_line.rstrip("\n\r")
            stripped = line.lstrip()
            if stripped and not stripped.startswith("#"):
                yield stripped, len(line) - len(stripped)


def _parse_zone_line(line: tuple, profile: str, zones: dict) -> str:
    """One line inside `zones:`: a profile at indent 2, a short-form entry below it."""
    stripped, indent = line
    if indent == 2:
        opened = re.match(r'^([^:\s]+):\s*$', stripped)
        name = _unquote(opened.group(1)) if opened else ""
        if name:
            zones.setdefault(name, {})
        return name
    entry = re.match(r'^([^:\s]+):\s+(\S+)\s*$', stripped)
    if profile and indent >= 4 and entry:
        zones[profile][_unquote(entry.group(1))] = _unquote(entry.group(2))
    return profile


def _next_zone_state(line: tuple, profile: str | None, zones: dict) -> str | None:
    """None outside `zones:`, "" inside it before a profile, else the open profile."""
    stripped, indent = line
    if indent == 0:
        return "" if stripped.rstrip() == "zones:" else None
    if profile is None:
        return None
    return _parse_zone_line(line, profile, zones)


def parse_zones_line_by_line(file_path: str) -> dict:
    """The `zones:` section, read in its own pass so the `rules:` reader is untouched."""
    zones: dict = {}
    profile: str | None = None
    for line in _content_lines(file_path):
        profile = _next_zone_state(line, profile, zones)
    return zones


def parse_line_by_line(file_path: str) -> dict:
    """Fallback line-by-line parser when PyYAML is not available."""
    result: dict = {}
    rules: dict = {}
    in_rules = False
    current_rule: str | None = None
    current_rule_props: dict = {}

    for stripped, indent in _content_lines(file_path):
        in_rules, current_rule, current_rule_props = _dispatch_yaml_line(
            stripped, indent, in_rules, result, rules,
            current_rule, current_rule_props,
        )

    _flush_rule(rules, current_rule, current_rule_props)
    sections = {"rules": rules, "zones": parse_zones_line_by_line(file_path)}
    result.update({key: value for key, value in sections.items() if value})
    return result


def _unquote(val: str) -> str:
    """Strip surrounding quotes from a YAML value."""
    val = val.strip()
    if len(val) >= 2:
        if (val[0] == '"' and val[-1] == '"') or (
            val[0] == "'" and val[-1] == "'"
        ):
            return val[1:-1]
    return val


def _unescape_yaml_string(val: str) -> str:
    r"""Un-escape YAML double-quote sequences: \\ -> \, \n -> newline, etc."""
    # Only unescape double-backslash to single-backslash
    return val.replace("\\\\", "\\")


def _parse_inline_array(val: str) -> list[str]:
    """Parse YAML inline array: [php, typescript] -> ['php', 'typescript']."""
    val = val.strip()
    if val.startswith("[") and val.endswith("]"):
        inner = val[1:-1]
        if not inner.strip():
            return []
        items = []
        for item in inner.split(","):
            items.append(_unquote(item.strip()))
        return items
    return [_unquote(val)]


def _format_rule_entry(rule_id: str, value: str | dict) -> dict | None:
    if isinstance(value, str):
        return {"severity": value}
    if not isinstance(value, dict):
        return None

    entry: dict = {}
    for key in ("severity", "pattern", "message", "languages", "paths"):
        if key in value:
            entry[key] = value[key]
    return entry


def format_config(raw: dict) -> dict:
    """Format parsed YAML into config mode output."""
    output: dict = {}

    if "strictness" in raw:
        output["strictness"] = raw["strictness"]

    formatted_rules = _format_config_rules(raw.get("rules", {}))
    if formatted_rules:
        output["rules"] = formatted_rules

    zones = _format_zones(raw.get("zones"))
    if zones:
        output["zones"] = zones

    return output


def _format_config_rules(rules: dict) -> dict:
    formatted_rules: dict = {}
    for rule_id, value in rules.items():
        entry = _format_rule_entry(rule_id, value)
        if entry is not None:
            formatted_rules[rule_id] = entry
    return formatted_rules


def _format_zones(zones: object) -> dict:
    """Profile name to short-form entries. The engine validates every name and value."""
    if not isinstance(zones, dict):
        return {}
    return {
        str(profile): _short_form_entries(entries)
        for profile, entries in zones.items()
        if isinstance(entries, dict)
    }


def _short_form_entries(entries: dict) -> dict:
    return {
        str(rule_id): severity
        for rule_id, severity in entries.items()
        if isinstance(severity, str)
    }


def format_rules(raw: dict) -> dict:
    """Format parsed YAML into rules mode output (directory overrides)."""
    formatted = _format_dir_rules(raw.get("rules", {}))
    output: dict = {"rules": formatted} if formatted else {}
    # Passed through as text, whatever YAML typed it: `zone: 1` must reach the
    # engine to be refused aloud, and the engine is the one validator.
    if raw.get("zone") is not None:
        output["zone"] = str(raw["zone"])
    return output


def _format_dir_rules(rules: dict) -> dict:
    severities = {rule_id: _dir_rule_severity(value) for rule_id, value in rules.items()}
    return {rule_id: severity for rule_id, severity in severities.items() if severity is not None}


def _dir_rule_severity(value: object) -> str | None:
    if isinstance(value, str):
        return value
    if isinstance(value, dict):
        return value.get("severity")
    return None


def parse_yaml(file_path: str) -> dict:
    """Parse YAML file, trying PyYAML first, falling back to line parser."""
    try:
        return parse_with_pyyaml(file_path)
    except ImportError:
        return parse_line_by_line(file_path)
    except Exception as e:
        # PyYAML parse error - try fallback
        print(
            f"[yaml-parser] WARNING: PyYAML failed: {e}, trying fallback",
            file=sys.stderr,
        )
        try:
            return parse_line_by_line(file_path)
        except Exception as e2:
            print(
                f"[yaml-parser] WARNING: Fallback also failed: {e2}",
                file=sys.stderr,
            )
            return {}


def _parse_and_format(file_path: str, mode: str) -> dict | None:
    try:
        raw = parse_yaml(file_path)
    except Exception as e:
        print(f"[yaml-parser] WARNING: {e}", file=sys.stderr)
        return None

    if mode == "config":
        return format_config(raw)
    if mode == "rules":
        return format_rules(raw)

    print(f"[yaml-parser] WARNING: Unknown mode '{mode}'", file=sys.stderr)
    return None


def main() -> None:
    if len(sys.argv) < 3:
        print(
            "Usage: yaml-parser.py <file_path> <mode:config|rules>",
            file=sys.stderr,
        )
        print("{}")
        sys.exit(0)

    file_path = sys.argv[1]
    mode = sys.argv[2]

    if not os.path.isfile(file_path):
        print("{}")
        sys.exit(0)

    output = _parse_and_format(file_path, mode)
    print(json.dumps(output if output is not None else {}))


if __name__ == "__main__":
    main()
