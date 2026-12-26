"""Catch unintended GNU patch EOF anchors in the renderer and DDR controller."""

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
    root = Path(__file__).resolve().parents[2]
    patches = sorted((root / "firmware/examples/doomgeneric/patches").glob("*.patch"))
    if not patches:
        sys.exit("No Doom renderer patches found")
    patches.append(root / "cmake/designs/xc7-ddr3-refresh.patch")
    errors = [error for path in patches for error in check(path)]
    if errors:
        sys.exit("\n".join(errors))
