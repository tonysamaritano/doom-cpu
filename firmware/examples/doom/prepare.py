"""Prepare doom_tiny's RD32IM source tree under the build directory."""

import argparse
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

import engine
import platform_port
import renderer


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("upstream", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=args.output.parent) as temporary:
        tree = Path(temporary)
        shutil.copytree(args.upstream / "src", tree / "src")
        for port in (engine, renderer, platform_port):
            port.prepare(tree)
        shutil.copytree(tree, args.output, dirs_exist_ok=True)


if __name__ == "__main__":
    main()
