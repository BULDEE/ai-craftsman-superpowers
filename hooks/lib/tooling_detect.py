#!/usr/bin/env python3
"""Quality tooling detector: report what the project already declares, per language.

Usage: tooling_detect.py <repo_root> [--json]

The plugin is the action layer, not another analysis tool: when a project
already declares a quality or churn tool, the audit must consume its output
instead of computing a worse second opinion. When nothing is declared, the
report suggests the community-standard tool for the detected stack so the
user can opt in (never installed automatically).
"""
import itertools
import json
import os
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


def main() -> None:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    root = Path(sys.argv[1]).resolve()
    result = detect(root)
    if "--json" in sys.argv:
        json.dump(result, sys.stdout, indent=2)
        print()
        return
    print(render(result))


if __name__ == "__main__":
    main()
