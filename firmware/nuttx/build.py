"""Build in the selected NuttX tree and publish only changed outputs."""

from pathlib import Path
import subprocess
import sys


sys.path.insert(0, str(Path(__file__).resolve().parent))
from configure import guest_environment
from stage import write_if_changed


def build(work, cmake, tools, target, *files):
    output = Path((work / "build.txt").read_text())
    subprocess.run(
        [cmake, "--build", output, "--target", target],
        env=guest_environment(tools),
        check=True,
    )
    for name in files:
        artifact = output / name
        write_if_changed(work / artifact.name, artifact.read_bytes())


if __name__ == "__main__":
    build(Path(sys.argv[1]), *sys.argv[2:])
