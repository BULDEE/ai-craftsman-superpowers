#!/usr/bin/env python3
"""Quality tooling detector: report what the project already declares, per language.

Usage: tooling_detect.py <repo_root> [--json] [--prefer <key>=<tool> ...]
       tooling_detect.py --catalog [--json]
       tooling_detect.py --check-preferences --prefer <key>=<tool> ...

The plugin is the action layer, not another analysis tool: when a project
already declares a quality or churn tool, the audit must consume its output
instead of computing a worse second opinion. When nothing is declared, the
report suggests the community-standard tool for the detected stack so the
user can opt in (never installed automatically).
"""
import itertools
import json
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import lang_registry_read  # noqa: E402

# The pack-declared capabilities this detector reads (hooks/lib/lang_registry.py).
# A language declaring none of them is never reported. Security is never
# "already covered": its rows are suggested for every detected language,
# declared or not. ADR-0019: the detector suggests, the human decides, nothing
# is ever installed.
TOOLING_CAPABILITIES = (
    "quality_tooling",
    "quality_suggestions",
    "security_tooling",
    "quality_configs",
)

# How many directory entries the walk examines before it gives up, for a
# language found by its files rather than by a manifest.
WALK_LIMIT = 500

# The one preference key that is not a language: the cross-language catalog of
# every pack's security_tooling (CR-444).
SECURITY_KEY = "security"

UNACTED = "Recorded, nothing will act on it."

CHURN_TOOLS = [
    ("code-maat", "Churn/coupling analysis (Adam Tornhill): https://github.com/adamtornhill/code-maat"),
    ("git-of-theseus", "Long-range churn: https://github.com/erikbern/git-of-theseus"),
]


def _manifest_text(root: Path, manifest: str) -> str:
    path = root / manifest
    if not path.is_file():
        return ""
    try:
        return path.read_text(errors="ignore").lower()
    except OSError:
        return ""


def _tooled_languages() -> list[str]:
    return [
        language for language in lang_registry_read.languages()
        if any(lang_registry_read.values(language, name) for name in TOOLING_CAPABILITIES)
    ]


def _first_present(root: Path, names: list[str]) -> str:
    return next((name for name in names if (root / name).is_file()), "")


def _listing(folder: Path) -> list[Path]:
    try:
        return sorted(folder.iterdir())
    except OSError:
        return []


def _shallow_entries(root: Path):
    """The entries directly in root, then those directly in each visible subdirectory."""
    top = _listing(root)
    yield from top
    for folder in top:
        if folder.is_dir() and not folder.name.startswith("."):
            yield from _listing(folder)


def _walk_for(root: Path, suffixes: set[str]) -> str:
    for entry in itertools.islice(_shallow_entries(root), WALK_LIMIT):
        if entry.is_file() and entry.suffix.lstrip(".") in suffixes:
            return entry.relative_to(root).as_posix()
    return ""


def _presence(root: Path, language: str) -> tuple[str, str]:
    """The manifest to report, empty when absent, and the text to search for needles.

    A language with entry markers is present by the first one at the root. One
    without is present by a protected config at the root or by one of its files
    in a bounded walk, and has no manifest to search."""
    markers = lang_registry_read.values(language, "entry_markers")
    if markers:
        marker = _first_present(root, markers)
        return marker, _manifest_text(root, marker) if marker else ""
    config = _first_present(root, lang_registry_read.values(language, "protected_configs"))
    if config:
        return config, ""
    return _walk_for(root, set(lang_registry_read.extensions(language))), ""


def _by_needle(language: str, text: str) -> list[dict]:
    return [
        {"tool": label, "report_command": command}
        for needle, label, command in lang_registry_read.tooling(language, "quality_tooling")
        if needle.lower() in text
    ]


def _by_config(root: Path, language: str) -> list[dict]:
    return [
        {"tool": label, "report_command": command}
        for config, label, command in lang_registry_read.tooling(language, "quality_configs")
        if (root / config).is_file()
    ]


def _declared(root: Path, language: str, text: str) -> list[dict]:
    """The tools a needle names in the manifest, then those a config file at the root declares."""
    return _by_needle(language, text) + _by_config(root, language)


def _suggestions(language: str) -> list[dict]:
    return [
        {"tool": label, "install": how}
        for label, how in lang_registry_read.tooling(language, "quality_suggestions")
    ]


def _security(language: str) -> list[dict]:
    return [
        {"tool": tool, "command": command, "catches": catches}
        for tool, command, catches in lang_registry_read.tooling(language, "security_tooling")
    ]


def detect(root: Path) -> dict:
    result: dict = {"languages": {}, "churn": [], "suggestions": {}, "security": {}}
    for language in _tooled_languages():
        manifest, text = _presence(root, language)
        if not manifest:
            continue
        declared = _declared(root, language, text)
        result["languages"][language] = {"manifest": manifest, "declared": declared}
        if not declared:
            result["suggestions"][language] = _suggestions(language)
        result["security"][language] = _security(language)
    result["churn"] = [
        {"tool": label, "how": how} for label, how in CHURN_TOOLS
    ]
    return result


def catalog() -> dict:
    """Every pack's suggestion catalog, whatever repository this runs in."""
    return {
        language: {"suggestions": _suggestions(language), "security": _security(language)}
        for language in lang_registry_read.languages()
        if _suggestions(language) or _security(language)
    }


def _normal(label: str) -> str:
    """A label as a preference matches it: no trailing parenthetical, any case."""
    return re.sub(r"\s*\([^)]*\)\s*$", "", label).strip().lower()


def _security_offer(language: str, wanted: str) -> dict:
    return next((
        {"tool": entry["tool"], "install": entry["command"]}
        for entry in _security(language) if _normal(entry["tool"]) == wanted
    ), {})


def _language_offer(language: str, wanted: str, declared: set) -> dict:
    """A suggestion the project does not declare yet, else a security row."""
    for entry in _suggestions(language):
        if _normal(entry["tool"]) == wanted:
            return {} if wanted in declared else entry
    return _security_offer(language, wanted)


def _offer(key: str, language: str, tool: str, info: dict) -> dict:
    if key == SECURITY_KEY:
        return _security_offer(language, _normal(tool))
    if key != language:
        return {}
    declared = {_normal(entry["tool"]) for entry in info["declared"]}
    return _language_offer(language, _normal(tool), declared)


def _add_once(offers: list, offer: dict) -> None:
    if offer and offer not in offers:
        offers.append(offer)


def preferred(result: dict, pairs: list) -> dict:
    """Each preferred tool to offer a present language, from its catalog."""
    found: dict = {}
    for key, tool in pairs:
        for language, info in result["languages"].items():
            _add_once(found.setdefault(language, []), _offer(key, language, tool, info))
    return {language: offers for language, offers in found.items() if offers}


def _catalog_labels(language: str) -> set:
    return {_normal(entry["tool"]) for entry in _suggestions(language) + _security(language)}


def _unacted_security(tool: str, known: list) -> str:
    if any(_security_offer(language, _normal(tool)) for language in known):
        return ""
    return f"security: {tool} is not in any pack's security_tooling. {UNACTED}"


def _unacted(key: str, tool: str, known: list) -> str:
    """The line for a preference nothing will act on, empty when one will."""
    if key == SECURITY_KEY:
        return _unacted_security(tool, known)
    if key not in known:
        return f"{key}: no loaded pack declares this language. {UNACTED}"
    if _normal(tool) in _catalog_labels(key):
        return ""
    return f"{key}: {tool} is not in the {key} catalog. {UNACTED}"


def check_preferences(pairs: list) -> list:
    known = lang_registry_read.languages()
    lines: list = []
    for key, tool in pairs:
        line = _unacted(key, tool, known)
        if line and line not in lines:
            lines.append(line)
    return lines


def _render_language(lang: str, info: dict) -> list[str]:
    lines = [f"### {lang} ({info['manifest']})"]
    if info["declared"]:
        for entry in info["declared"]:
            lines.append(f"- {entry['tool']}: `{entry['report_command']}`")
    else:
        lines.append("- no quality tool declared")
    return lines


def _render_suggestions(suggestions: dict) -> list[str]:
    if not suggestions:
        return []
    lines = ["", "## Suggested (not installed - your call)"]
    for lang, entries in suggestions.items():
        for entry in entries:
            lines.append(f"- {lang}: {entry['tool']} -> `{entry['install']}`")
    return lines


def _render_security(security: dict) -> list[str]:
    if not security:
        return []
    lines = ["", "## Security (verify these run in CI)"]
    for lang, entries in security.items():
        for entry in entries:
            lines.append(
                f"- {lang}: {entry['tool']} -> `{entry['command']}` ({entry['catches']})"
            )
    lines.append("- doctrine: knowledge/security/secure-by-design.md (SEC001-SEC003)")
    return lines


def render(result: dict) -> str:
    lines = ["## Declared tooling"]
    if not result["languages"]:
        lines.append("- no supported manifest found (built-in churn ranking is the fallback)")
    for lang, info in result["languages"].items():
        lines.extend(_render_language(lang, info))
    lines.extend(_render_suggestions(result["suggestions"]))
    lines.extend(_render_security(result.get("security", {})))
    lines.append("")
    lines.append("## Churn (always available from git; dedicated tools optional)")
    for entry in result["churn"]:
        lines.append(f"- {entry['tool']}: {entry['how']}")
    return "\n".join(lines)


def render_catalog(entries: dict) -> str:
    lines = ["## Suggestion catalog (not installed - your call)"]
    for language, info in entries.items():
        for entry in info["suggestions"]:
            lines.append(f"- {language}: {entry['tool']} -> `{entry['install']}`")
        for entry in info["security"]:
            lines.append(f"- {language} (security): {entry['tool']} -> `{entry['command']}` ({entry['catches']})")
    return "\n".join(lines)


def _prefer_pairs(argv: list) -> list:
    """Each `--prefer <key>=<tool>`, split on the first `=`."""
    return [
        tuple(part.strip() for part in argv[index + 1].partition("=")[::2])
        for index, arg in enumerate(argv[:-1]) if arg == "--prefer"
    ]


def _emit(result: dict, text: str) -> None:
    if "--json" in sys.argv:
        json.dump(result, sys.stdout, indent=2)
        print()
        return
    print(text)


def _check_mode() -> None:
    for line in check_preferences(_prefer_pairs(sys.argv)):
        print(line)


def _catalog_mode() -> None:
    entries = catalog()
    _emit(entries, render_catalog(entries))


def _project_mode() -> None:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    result = detect(Path(sys.argv[1]).resolve())
    pairs = _prefer_pairs(sys.argv)
    if pairs:
        result["preferred"] = preferred(result, pairs)
    _emit(result, render(result))


# The modes that take no repository argument, by the flag that selects them.
ROOTLESS_MODES = (("--check-preferences", _check_mode), ("--catalog", _catalog_mode))


def main() -> None:
    next((run for flag, run in ROOTLESS_MODES if flag in sys.argv), _project_mode)()


if __name__ == "__main__":
    main()
