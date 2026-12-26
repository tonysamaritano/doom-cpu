"""Require idle setup and pixels at a cached frame marker."""

import csv
from pathlib import Path
import struct
import subprocess
import sys


def expected_digest():
    pixels = bytearray(320 * 200)
    pixels[0], pixels[-1] = 0x8F, 0xC3
    pixels[320:640] = bytes([0x5A]) * 320
    digest = 2166136261
    for (word,) in struct.iter_unpack("<I", pixels):
        digest = ((digest ^ word) * 16777619) & 0xFFFFFFFF
    return digest


def check(objdump, simulator, image, suite):
    table = subprocess.check_output([objdump, "-t", image.with_suffix(".elf")], text=True)
    symbols = {line.split()[-1]: line.split()[0] for line in table.splitlines() if line.strip()}
    for name in ("frame_setup", "frame_pixel", "frame_done"):
        pc = symbols[name]
        trace = image.with_suffix(f".{suite}.{name}.csv")
        result = subprocess.run(
            [
                simulator,
                "--console",
                image,
                "--preload",
                "--events",
                trace,
                pc,
                "--frame-pc",
                pc,
                "--stop-on-line",
                "OK",
                "--cycles",
                "1000000",
            ],
            capture_output=True,
        )
        if name != "frame_done":
            if result.returncode != 1 or b"TP1 busy at frame retirement" not in result.stderr:
                raise ValueError(f"{name}: expected busy rejection, got {result.stderr!r}")
            continue
        result.check_returncode()
        with trace.open() as source:
            [frame] = [r for r in csv.DictReader(source) if r["event"] == "frame"]
        if int(frame["pc"]) != int(pc, 16) or int(frame["value"]) != expected_digest():
            raise ValueError(f"Wrong completed frame: {frame}")


if __name__ == "__main__":
    check(sys.argv[1], sys.argv[2], Path(sys.argv[3]), sys.argv[4])
