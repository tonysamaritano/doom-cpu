"""Preserve the fork's bare-metal defaults when supplying a libc config path."""

import json
from pathlib import Path
import sys


def main() -> None:
    baremetal, rd32i, output = map(Path, sys.argv[1:])
    settings = json.loads(baremetal.read_text())
    for group, options in json.loads(rd32i.read_text()).items():
        settings.setdefault(group, {}).update(options)
    output.write_text(json.dumps(settings, indent=2) + "\n")


if __name__ == "__main__":
    main()
