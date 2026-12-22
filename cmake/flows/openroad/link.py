"""Link a mapped netlist with OpenROAD and check the timing models."""

import argparse
from pathlib import Path
import shutil
import tempfile

from runner import HERE, run_openroad


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--top", required=True)
    parser.add_argument("--netlist", type=Path, required=True)
    parser.add_argument("--liberty", type=Path, nargs="+", required=True)
    parser.add_argument("--lefs", type=Path, nargs="+", required=True)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--openroad")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="openroad-link-", dir=args.log.parent) as directory:
        work_dir = Path(directory)
        script = work_dir / "link.tcl"
        shutil.copyfile(HERE / script.name, script)
        netlist = "mapped.v"
        shutil.copyfile(args.netlist, work_dir / netlist)
        libraries = []
        for index, source in enumerate(args.liberty):
            name = f"library-{index}.lib"
            shutil.copyfile(source, work_dir / name)
            libraries.append(name)
        lefs = []
        for index, source in enumerate(args.lefs):
            lef = f"technology-{index}.lef"
            shutil.copyfile(source, work_dir / lef)
            lefs.append(lef)
        environment = {
            "DESIGN_TOP": args.top,
            "MAPPED_NETLIST": netlist,
            "LIBERTY_FILE": "\n".join(libraries),
            "LEF_FILES": "\n".join(lefs),
        }
        run_openroad(
            work_dir, script, args.log, threads=1, executable=args.openroad, environment=environment
        )


if __name__ == "__main__":
    main()
