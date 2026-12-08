"""The real path of the one path given: every symlink followed, `..` folded.

config-protection.sh resolves a write's target here when the shell cannot:
a final symlink, or a parent directory that does not exist yet. A script
file rather than an inline program, so a reader of the hook can follow it
(CR-422).
"""
import os
import sys


def main() -> int:
    if len(sys.argv) != 2:
        return 2
    print(os.path.realpath(sys.argv[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
