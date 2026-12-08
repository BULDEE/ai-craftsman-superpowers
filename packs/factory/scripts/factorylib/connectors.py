"""Queue connectors: one manifest per tracker, and the engine names none.

A connector is `packs/factory/connectors/<name>.yml` (shipped) or
`.craftsman-factory/connectors/<name>.yml` (the project's own, which replaces a
shipped one of the same name). It declares its transport, the link lines a
pull request carries, the label behind each signal, and for a courier the
profile the `factory-fetch` agent follows.

Manifests use a fixed subset of YAML, read here the same way on every machine:
`key: value`, `key:` opening a map one level deep, bare or single-quoted values.
Placeholders (`{ref}`, `{label}`, `{team}`) are replaced with `str.replace`, so
manifest text is never a template.
"""
from __future__ import annotations

import importlib.util
import inspect
import re
from dataclasses import dataclass
from pathlib import Path

from .base import PACK_ROOT, Refused, state_dir

SHIPPED = PACK_ROOT / 'connectors'
NAME = re.compile(r'^[a-z0-9][a-z0-9-]*$')
TOP_LINE = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*):(?: (.*))?$')
MAP_LINE = re.compile(r'^([ \t]+)([A-Za-z_][A-Za-z0-9_.-]*):(?: (.*))?$')
QUOTED = re.compile(r"^'((?:[^']|'')*)'$")
UNREAD_STARTS = ('"', '|', '>', '[', '{', '&', '*', '!')
TOP_KEYS = ('transport', 'class', 'section', 'default', 'links', 'signals', 'profile', 'boundary')
LINK_KEYS = ('closes', 'references')
SIGNAL_KEYS = {'queued': 'label', 'needs_info': 'needs_info_label', 'needs_human': 'needs_human_label'}


@dataclass(frozen=True)
class Connector:
    name: str
    path: Path
    transport: str
    class_name: str
    section: str
    default: bool
    links: dict
    signals: dict
    profile: dict
    boundary: str


class ConnectedQueue:
    """What every queue shares: its connector, its settings, the link lines its manifest declares."""

    def __init__(self, repo: Path, connector: Connector, settings: dict) -> None:
        self.repo = repo
        self.connector = connector
        self.settings = settings

    @property
    def kind(self) -> str:
        return self.connector.name

    def closing_line(self, ref: str) -> str:
        return self.connector.links['closes'].replace('{ref}', ref)

    def reference_line(self, ref: str) -> str:
        return self.connector.links['references'].replace('{ref}', ref)


# -- the subset reader ------------------------------------------------------

def _scalar(raw: str, where: str) -> str:
    if raw.startswith("'"):
        quoted = QUOTED.match(raw)
        if not quoted:
            raise Refused(f"{where}: a single-quoted value must close, with '' as its only escape")
        return quoted.group(1).replace("''", "'")
    if raw.startswith(UNREAD_STARTS):
        raise Refused(f'{where}: a value is bare or single-quoted, nothing else')
    return raw


class _Subset:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.tree: dict = {}
        self.open: dict | None = None
        self.indent = ''

    def read(self) -> dict:
        for number, line in enumerate(self.path.read_text().splitlines(), 1):
            if line.strip() and not line.lstrip().startswith('#'):
                self._line(line, f'{self.path}:{number}')
        return self.tree

    def _line(self, line: str, where: str) -> None:
        if line[0] in ' \t':
            self._entry(line, where)
            return
        matched = TOP_LINE.match(line)
        if not matched:
            raise Refused(f'{where}: not a `key: value` or a `key:` line')
        key, raw = matched.group(1), (matched.group(2) or '').strip()
        _unique(self.tree, key, where)
        self.open = None if raw else {}
        self.indent = ''
        self.tree[key] = _scalar(raw, where) if raw else self.open

    def _entry(self, line: str, where: str) -> None:
        matched = MAP_LINE.match(line)
        if self.open is None or not matched:
            raise Refused(f'{where}: an indented line is a `subkey: value` inside a map')
        indent, key, raw = matched.group(1), matched.group(2), (matched.group(3) or '').strip()
        self.indent = self.indent or indent
        if indent != self.indent or not raw:
            raise Refused(f'{where}: a map is one level deep only')
        _unique(self.open, key, where)
        self.open[key] = _scalar(raw, where)


def _unique(tree: dict, key: str, where: str) -> None:
    if key in tree:
        raise Refused(f'{where}: `{key}` is declared twice')


# -- the keys ---------------------------------------------------------------

def _text(value: object, key: str, path: Path) -> str:
    if value is None:
        raise Refused(f'{path}: `{key}` is required')
    if not isinstance(value, str):
        raise Refused(f'{path}: `{key}` is a value, not a map')
    return value


def _map(value: object, key: str, path: Path) -> dict:
    if value is None:
        return {}
    if not isinstance(value, dict):
        raise Refused(f'{path}: `{key}` is a map')
    return value


def _only(mapping: dict, allowed: tuple, where: str) -> dict:
    unknown = sorted(set(mapping) - set(allowed))
    if unknown:
        raise Refused(f'{where}: unknown key {", ".join(unknown)}')
    return mapping


def script_classes() -> dict:
    """The queue classes the script modules define, and nothing they merely import.

    `linear_api.py` reads an API key from the environment, so the Claude
    directory's install leaves it out (CR-422): a Linear queue there goes
    through the Linear tools the user connected (`linear-mcp`).
    """
    from . import trackers
    modules = [trackers]
    if importlib.util.find_spec(f'{__package__}.linear_api') is not None:
        from . import linear_api
        modules.append(linear_api)
    return {name: value for module in modules for name, value in vars(module).items()
            if inspect.isclass(value) and value.__module__ == module.__name__}


def _class_name(tree: dict, transport: str, path: Path) -> str:
    if transport == 'courier':
        if 'class' in tree:
            raise Refused(f'{path}: a courier connector names no `class`')
        return ''
    name = _text(tree.get('class'), 'class', path)
    if name not in script_classes():
        raise Refused(f'{path}: class {name!r} is not a queue class this install carries '
                      '(factorylib/trackers.py, or linear_api.py where the install keeps it)')
    return name


def _links(tree: dict, path: Path) -> dict:
    if 'links' not in tree:
        raise Refused(f'{path}: `links` is required')
    links = _only(_map(tree['links'], 'links', path), LINK_KEYS, f'{path}: links')
    for key in LINK_KEYS:
        if links.get(key, '').count('{ref}') != 1:
            raise Refused(f'{path}: links.{key} must hold {{ref}} exactly once')
    return links


def _signals(tree: dict, path: Path) -> dict:
    return _only(_map(tree.get('signals'), 'signals', path), tuple(SIGNAL_KEYS), f'{path}: signals')


def _profile(tree: dict, transport: str, path: Path) -> dict:
    if transport == 'script':
        if 'profile' in tree:
            raise Refused(f'{path}: a script connector declares no `profile`')
        return {}
    profile = _map(tree.get('profile'), 'profile', path)
    if 'queued' not in profile:
        raise Refused(f'{path}: a courier connector declares profile.queued')
    return profile


def _default(tree: dict, shipped: bool, path: Path) -> bool:
    if 'default' not in tree:
        return False
    if not shipped:
        raise Refused(f'{path}: `default` is declared by a shipped connector only')
    value = _text(tree['default'], 'default', path)
    if value not in ('true', 'false'):
        raise Refused(f'{path}: `default` is true or false, not {value!r}')
    return value == 'true'


def _transport(tree: dict, path: Path) -> str:
    _only(tree, TOP_KEYS, str(path))
    transport = _text(tree.get('transport'), 'transport', path)
    if transport not in ('script', 'courier'):
        raise Refused(f'{path}: transport {transport!r} is neither script nor courier')
    return transport


def load(path: Path, shipped: bool) -> Connector:
    if not NAME.match(path.stem):
        raise Refused(f'{path}: a connector name is lowercase letters, digits and dashes')
    tree = _Subset(path).read()
    transport = _transport(tree, path)
    return Connector(
        name=path.stem, path=path, transport=transport, class_name=_class_name(tree, transport, path),
        section=_text(tree.get('section', path.stem), 'section', path), default=_default(tree, shipped, path),
        links=_links(tree, path), signals=_signals(tree, path),
        profile=_profile(tree, transport, path), boundary=_text(tree.get('boundary', ''), 'boundary', path))


# -- finding and resolving --------------------------------------------------

def _manifests(folder: Path) -> list:
    return sorted(folder.glob('*.yml')) if folder.is_dir() else []


def find(repo: Path) -> dict:
    """Every connector by name: the shipped ones, then the project's, which win a clash."""
    found = {path.stem: load(path, shipped=True) for path in _manifests(SHIPPED)}
    found.update({path.stem: load(path, shipped=False) for path in _manifests(state_dir(repo) / 'connectors')})
    return dict(sorted(found.items()))


def default_name() -> str:
    defaults = [path.stem for path in _manifests(SHIPPED) if load(path, shipped=True).default]
    if len(defaults) != 1:
        raise Refused(f'{len(defaults)} shipped connectors declare `default: true`, exactly one must')
    return defaults[0]


def named(found: dict, name: object) -> Connector:
    if not isinstance(name, str) or name not in found:
        raise Refused(f'unknown queue connector {name!r}: found {", ".join(found)}')
    return found[name]


def resolve(repo: Path, config: dict) -> Connector:
    """The connector `queue.kind` names, or its `<kind>-<transport>` variant when one exists."""
    queue = config.get('queue') or {}
    found = find(repo)
    name = queue.get('kind') or default_name()
    section = queue.get(name) if isinstance(name, str) else None
    transport = section.get('transport') if isinstance(section, dict) else None
    variant = f'{name}-{transport}' if transport else ''
    return named(found, variant if variant in found else name)


def settings_for(config: dict, connector: Connector) -> dict:
    settings = (config.get('queue') or {}).get(connector.section)
    return settings if isinstance(settings, dict) else {}


def apply_signals(config: dict, connector: Connector) -> None:
    """A signal the manifest declares replaces the config key the engine reads."""
    for signal, label in connector.signals.items():
        config['queue'][SIGNAL_KEYS[signal]] = label


def courier_prompt(repo: Path, config: dict, mission: str) -> str:
    """The one line `factory-fetch` receives as its prompt."""
    connector = resolve(repo, config)
    if connector.transport != 'courier':
        raise Refused(f"connector '{connector.name}' is not reached through a courier")
    label = str(config['queue']['label'])
    team = str(settings_for(config, connector).get('team') or 'none')
    profile = ' | '.join(f'{key}: ' + value.replace('{label}', label).replace('{team}', team)
                         for key, value in connector.profile.items())
    line = (f'State folder: {state_dir(repo).resolve()}. Connector: {connector.name}. Mission: {mission}. '
            f'Label: {label}. Profile: {profile}')
    return line.replace('\t', ' ').replace('\r', ' ').replace('\n', ' ')
