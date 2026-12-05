#!/usr/bin/env python3
"""Fails if the launcher's user-facing text is not English.

The launcher, the touch controls and the system permission prompts are written in English in the
sources; a Cyrillic string would reach a player's screen untranslated. Test data (a Cyrillic name
that LocalAccount rejects) is outside ios/Horizon and is not checked.
"""

import pathlib
import re
import sys

CYRILLIC = re.compile("[\u0400-\u04ff]")
TEXT_SOURCES = ["ios/project.yml", "ios/altstore_source.py"]


def offenders():
    paths = sorted(pathlib.Path("ios/Horizon").rglob("*.swift"))
    paths += [pathlib.Path(p) for p in TEXT_SOURCES if pathlib.Path(p).exists()]
    for path in paths:
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if CYRILLIC.search(line):
                yield f"{path}:{number}: {line.strip()}"


def main():
    found = list(offenders())
    if found:
        print("\n".join(found))
        print(f"\n{len(found)} line(s) of Cyrillic reach the player's screen.", file=sys.stderr)
        return 1
    print("Launcher text is English.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
