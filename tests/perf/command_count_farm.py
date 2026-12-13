"""Build the stand-ins tests/perf/command-count.sh counts commands with (CR-472).

One stand-in script, and a link to it under the name of every executable on
the search path given. The stand-in appends the name it was called by to the
log, then execs the first real command of that name on the original search
path, leaving PATH alone so what the command starts is counted too.

Usage: command_count_farm.py <farm dir> <log file> <search path>
"""

from __future__ import annotations

import os
import shlex
import sys

STAND_IN = ".stand-in"


def _stand_in_text(log: str, directories: list) -> str:
    return "".join((
        "#!/bin/bash\n",
        'name="${0##*/}"\n',
        "printf '%%s\\n' \"$name\" >> %s\n" % shlex.quote(log),
        "for dir in %s; do\n" % " ".join(shlex.quote(entry) for entry in directories),
        '    [[ -f "$dir/$name" && -x "$dir/$name" ]] && exec "$dir/$name" "$@"\n',
        "done\nexit 127\n",
    ))


def _executables_in(directory: str) -> list:
    try:
        names = sorted(os.listdir(directory))
    except OSError:
        return []
    paths = ((name, os.path.join(directory, name)) for name in names if not name.startswith("."))
    return [name for name, path in paths if os.path.isfile(path) and os.access(path, os.X_OK)]


def _executables(directories: list) -> list:
    """Every executable name on the search path, the first of each name only."""
    seen = {}
    for directory in directories:
        seen.update({name: None for name in _executables_in(directory) if name not in seen})
    return list(seen)


def main() -> int:
    farm, log, search = sys.argv[1:4]
    os.makedirs(farm)
    directories = [entry for entry in search.split(os.pathsep)
                   if entry and os.path.abspath(entry) != os.path.abspath(farm)]
    stand_in = os.path.join(farm, STAND_IN)
    with open(stand_in, "w", encoding="utf-8") as script:
        script.write(_stand_in_text(log, directories))
    os.chmod(stand_in, 0o755)
    for name in _executables(directories):
        os.symlink(STAND_IN, os.path.join(farm, name))
    return 0


if __name__ == "__main__":
    sys.exit(main())
