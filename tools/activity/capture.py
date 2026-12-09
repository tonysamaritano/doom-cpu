"""Simulate the exact mapped core and Liberty from a verified physical package."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile


def digest(stream):
    result = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        result.update(chunk)
    return result.hexdigest()


def file_digest(path):
    with path.open("rb") as stream:
        return digest(stream)


def run_inputs(args, work):
    inputs = []
    for arg in args:
        path = work / arg
        if path.is_file():
            inputs.append({"file": path.name, "sha256": file_digest(path)})
        else:
            inputs.append({"value": arg})
    return inputs


def capture(args, work):
    hashes = dict(line.split("  ", 1)[::-1] for line in args.provenance.read_text().splitlines() if "  " in line)

    def verify(name, stream):
        if digest(stream) != hashes.get(name):
            raise ValueError(f"{name} does not match physical provenance")

    with args.netlist.open("rb") as stream:
        verify("risc_doom_core.v", stream)
    with args.liberty.open("rb") as stream:
        verify(args.liberty.name, stream)
    with args.bundle.open("rb") as stream:
        bundle_hash = digest(stream)
        with ZipFile(stream) as archive:
            entries = archive.namelist()
            expected = {"risc_doom_core.def", *(name for name in hashes if name.endswith(".lef"))}
            if len(entries) != len(expected) or set(entries) != expected:
                raise ValueError("Viewer ZIP does not contain the DEF and LEFs listed in physical provenance")
            for name in entries:
                with archive.open(name) as member:
                    verify(name, member)

    harness_hash = file_digest(args.harness)
    inputs = run_inputs(args.run, work)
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
                    "-CFLAGS", " ".join(["-DCORE_CAPTURE_VCD=1 -DTEST_ICACHE=0 -DTEST_RD32IM=0 -std=c++17",
                                         *("-D" + d for d in args.define)]),
                    *sdk_flags, args.netlist.resolve(), "cells.v", args.harness.resolve()], cwd=work, check=True, env=environment)

    with TemporaryDirectory(prefix="capture-", dir=work) as directory:
        pending = Path(directory) / "capture.vcd"
        log = Path(directory) / "capture.log"
        with log.open("wb") as stream:
            subprocess.run([work / "obj_dir/Vrisc_doom_core", pending, *args.run], cwd=work, check=True, stdout=stream)
        if not pending.is_file() or not pending.stat().st_size:
            raise ValueError("Capture harness produced no VCD")
        if harness_hash != file_digest(args.harness) or inputs != run_inputs(args.run, work):
            raise ValueError("Capture harness or its inputs changed during capture")
        receipt = {"bundle": bundle_hash, "vcd": file_digest(pending),
                   "mapped": hashes["risc_doom_core.v"], "liberty": hashes[args.liberty.name],
                   "harness": harness_hash, "defines": args.define, "run": inputs, "log": file_digest(log)}
        temporary = Path(directory) / "capture-source.json"
        temporary.write_text(json.dumps(receipt, indent=2) + "\n")
        pending.replace(work / "capture.vcd")
        log.replace(work / "capture.log")
        temporary.replace(work / "capture-source.json")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("bundle", "provenance", "netlist", "liberty", "harness", "work", "yosys", "verilator"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--define", action="append", default=[],
                        help="NAME=VALUE for the harness build, such as the configuration's TEST_* switches")
    parser.add_argument("run", nargs="*", help="extra arguments for the harness after the VCD path")
    args = parser.parse_args()
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=True)
    with (work / ".capture.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        capture(args, work)
