"""Prepare doom_tiny's RD32IM source tree under the build directory."""

import argparse
import filecmp
import os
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
    parser.add_argument("files", type=Path, nargs="+")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=args.output.parent) as temporary:
        tree = Path(temporary) / "source"
        for relative in args.files:
            path = tree / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(args.upstream / relative, path)
        for port in (engine, renderer, platform_port):
            port.prepare(tree)

        # Preserve the modification times of identical files so that Ninja
        # recompiles only the sources that use changed inputs.
        for relative in args.files:
            path = tree / relative
            previous = args.output / relative
            if previous.is_file() and filecmp.cmp(path, previous, shallow=False):
                times = previous.stat()
                os.utime(path, ns=(times.st_atime_ns, times.st_mtime_ns))
            else:
                path.touch()

        previous_tree = Path(temporary) / "previous"
        if args.output.exists():
            args.output.rename(previous_tree)
        try:
            tree.rename(args.output)
        except OSError:
            if previous_tree.exists():
                previous_tree.rename(args.output)
            raise


if __name__ == "__main__":
    main()
