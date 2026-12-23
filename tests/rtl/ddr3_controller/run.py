"""Run the Arty wrapper against UberDDR3's pin models and Micron DDR3 model."""

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true", help="use the hardware power-up delays")
    parser.add_argument("tools", type=Path)
    parser.add_argument("source", type=Path)
    parser.add_argument("rtl", nargs="+", type=Path)
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    bench = args.source / "testbench"
    fast = int(not args.full)
    # SIM_MODEL selects behavioral Xilinx primitives. NO_TEST_MODEL omits
    # their optional side-by-side comparison against the vendor library.
    command = [
        args.tools / "iverilog",
        "-g2012",
        "-DSIM_MODEL",
        "-DNO_TEST_MODEL",
        "-I",
        bench,
        "-s",
        "controller_test",
        f"-Pcontroller_test.FAST_SIM={fast}",
        "-o",
        "controller.vvp",
        here / "controller_test.sv",
        *args.rtl,
        *sorted((bench / "models").glob("*_model.v")),
        bench / "ddr3.sv",
    ]
    with open("compile.log", "w") as log:
        build = subprocess.run(command, check=False, stdout=log, stderr=subprocess.STDOUT)
    if build.returncode:
        sys.exit(Path("compile.log").read_text())

    # Keep the model's sparse bank files private to this run. Some DDR3
    # timing violations are only printed by the model, with a zero exit code.
    with tempfile.TemporaryDirectory(dir=".") as banks:
        sim = subprocess.run(
            [args.tools / "vvp", "-N", "controller.vvp", f"+model_data+{banks}"],
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
    Path("simulation.log").write_text(sim.stdout)
    # This model omits auto self-refresh. The controller services periodic
    # REF commands itself. Only the short test accelerates power-up.
    allowed = ("Load Mode 2 Auto Self Refresh is not modeled",)
    if fast:
        allowed += (
            "200 us is required before RST_N goes inactive.",
            "500 us is required after RST_N goes inactive before CKE goes active.",
        )
    unexpected = any(
        "WARNING:" in line and not line.endswith(allowed) for line in sim.stdout.splitlines()
    )
    if (
        sim.returncode
        or unexpected
        or "ERROR:" in sim.stdout
        or f"MICRON_SIM = {fast}" not in sim.stdout
        or "DDR3 controller PASS" not in sim.stdout
    ):
        sys.exit(sim.stdout)
    print(sim.stdout)


if __name__ == "__main__":
    main()
