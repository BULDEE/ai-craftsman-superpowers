"""The craftsman-factory entry point: `python3 packs/factory/scripts <command>`.

Run as a folder, Python puts this folder first on its import path, so the
package imports without a PYTHONPATH assembled at run time, which the Claude
directory reads as a command it cannot check (CR-422).
"""
import sys

from factorylib.cli import main

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
