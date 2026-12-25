"""Catch unintended GNU patch end-of-file anchors on hosts using BSD patch."""

from pathlib import Path
import re
import sys


def check(path):
    for file in re.split(r"(?m)^--- ", path.read_text())[1:]:
        hunks = re.split(r"(?m)(?=^@@ )", file)[1:]
        for index, hunk in enumerate(hunks):
            header, *lines = hunk.splitlines()
            edits = [i for i, line in enumerate(lines) if line.startswith(("+", "-"))]
            before = edits[0]
            after = len(lines) - edits[-1] - 1
            # GNU patch -F 0 anchors a shorter suffix to EOF. The final
            # change may intentionally reach EOF with no trailing context.
            if before > after and (after or index + 1 < len(hunks)):
                yield f"{path.name} {header} has {before} leading and {after} trailing context lines"


if __name__ == "__main__":
    patches = Path(__file__).resolve().parents[2] / "firmware/examples/doomgeneric/patches"
    errors = [error for path in sorted(patches.glob("*.patch")) for error in check(path)]
    if errors:
        sys.exit("\n".join(errors))
