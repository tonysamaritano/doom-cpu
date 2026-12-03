"""Run an OpenROAD Tcl script in an existing work directory."""

import argparse
from pathlib import Path

from runner import run_openroad


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--script", type=Path, required=True)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--threads", type=int, default=2)
    parser.add_argument("--openroad")
    args = parser.parse_args()
    run_openroad(args.work_dir, args.script, args.log, args.threads, executable=args.openroad)


if __name__ == "__main__":
    main()
