"""Simulate the exact mapped core and Liberty from a verified physical package."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
from zipfile import ZipFile

parser = argparse.ArgumentParser(description=__doc__)
for name in ("bundle", "provenance", "netlist", "liberty", "harness", "work", "yosys", "verilator"):
    parser.add_argument(name, type=Path)
args = parser.parse_args()
work = args.work.resolve()
work.mkdir(parents=True, exist_ok=True)
# The receipt contains both the mapped Verilog and routed DEF under distinct names.
hashes = dict(line.split("  ", 1)[::-1] for line in args.provenance.read_text().splitlines() if "  " in line)


def verify(name, contents):
    if hashlib.sha256(contents).hexdigest() != hashes.get(name):
        raise ValueError(f"{name} does not match physical provenance")


verify("risc_doom_core.v", args.netlist.read_bytes())
verify(args.liberty.name, args.liberty.read_bytes())
with ZipFile(args.bundle) as archive:
    for name in archive.namelist():
        verify(name, archive.read(name))
script = work / "cells.ys"
script.write_text(f'read_liberty -ignore_miss_func "{args.liberty.resolve()}"\nwrite_verilog -noattr cells.v\n')
subprocess.run([args.yosys.resolve(), "-Q", "-q", "-s", script], cwd=work, check=True)
environment = os.environ.copy()
if sys.platform == "darwin" and not environment.get("SDKROOT"):
    environment["SDKROOT"] = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
sdk_flags = []
if sys.platform == "darwin":
    sysroot = "-isysroot " + shlex.quote(environment["SDKROOT"])
    sdk_flags = ["-CFLAGS", sysroot, "-LDFLAGS", sysroot]
subprocess.run([args.verilator.resolve(), "--cc", "--exe", "--build", "-j", "4", "--trace-vcd", "--trace-underscore",
                "--trace-depth", "1", "--top-module", "risc_doom_core", "-Wno-fatal",
                "-CFLAGS", "-DCORE_CAPTURE_VCD=1 -DTEST_ICACHE=0 -DTEST_RD32IM=0 -std=c++17",
                *sdk_flags, args.netlist.resolve(), "cells.v", args.harness.resolve()], cwd=work, check=True, env=environment)
pending = work / "capture.tmp.vcd"
subprocess.run([work / "obj_dir/Vrisc_doom_core", pending], cwd=work, check=True)
pending.replace(work / "capture.vcd")
def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


receipt = {"bundle": digest(args.bundle), "vcd": digest(work / "capture.vcd"),
           "mapped": hashes["risc_doom_core.v"], "liberty": hashes[args.liberty.name]}
temporary = work / "capture-source.tmp.json"
temporary.write_text(json.dumps(receipt, indent=2) + "\n")
temporary.replace(work / "capture-source.json")
