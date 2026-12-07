"""Verify indexed DEMO1 frames and report frame-to-frame RTL measurements."""

import argparse
import csv
import hashlib
from pathlib import Path
import statistics
import subprocess
import tempfile


FRAME_BYTES = 320 * 200
SYMBOLS = ("benchmark_frame_ready", "benchmark_complete", "benchmark_failed", "doom_framebuffer")


def symbol_addresses(objdump, elf):
    table = subprocess.check_output([objdump, "--syms", elf], text=True)
    addresses = {}
    for line in table.splitlines():
        fields = line.split()
        if fields and fields[-1] in SYMBOLS:
            addresses[fields[-1]] = int(fields[0], 16)
    missing = set(SYMBOLS) - addresses.keys()
    if missing:
        raise ValueError(f"Missing symbols in {elf}: {', '.join(sorted(missing))}")
    return [str(addresses[name]) for name in SYMBOLS]


def check_frames(directory, expected):
    for frame, reference in enumerate(expected, start=1):
        pixels = (directory / f"frame-{frame}.idx").read_bytes()
        if len(pixels) != FRAME_BYTES:
            raise ValueError(f"Frame {frame} has {len(pixels)} bytes, expected {FRAME_BYTES}")
        digest = hashlib.sha256(pixels).hexdigest()
        if digest != reference:
            raise ValueError(f"Frame {frame} SHA-256 is {digest}, expected {reference}")


def frame_intervals(totals, frames, warmup):
    markers = [tuple(map(int, line.split(","))) for line in totals.splitlines()]
    if len(markers) != frames:
        raise ValueError(f"Recorded {len(markers)} frame markers, expected {frames}")
    if any(len(marker) != 2 for marker in markers):
        raise ValueError("Each frame marker must give cycle and retired instruction totals")
    intervals = []
    for frame, (before, after) in enumerate(zip(markers, markers[1:]), start=2):
        cycles = after[0] - before[0]
        instructions = after[1] - before[1]
        if not 0 < instructions <= cycles:
            raise ValueError(f"Invalid timing counters at frame {frame}")
        if frame > warmup:
            intervals.append((frame, cycles, instructions))
    return intervals


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sim", "rom", "elf", "objdump", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--frames", type=int, required=True)
    parser.add_argument("--warmup", type=int, default=1)
    parser.add_argument("--cycle-limit-scale", type=int, default=1,
                        help="multiply the simulated-cycle watchdog for a slower CPU")
    args = parser.parse_args()

    references = Path(__file__).with_name("doom_index.sha256").read_text().splitlines()
    hashes = [line for line in references if line and not line.startswith("#")]
    if not 1 <= args.warmup < args.frames <= len(hashes):
        parser.error(f"Require 1 <= warmup < frames <= {len(hashes)}")
    if args.cycle_limit_scale < 1:
        parser.error("Require a positive cycle limit scale")

    try:
        args.output.mkdir(parents=True, exist_ok=True)
        addresses = symbol_addresses(args.objdump, args.elf)
        # Allow room for initialization and a slower implementation of each frame.
        cycle_limit = args.cycle_limit_scale * (25_000_000 + (args.frames - 1) * 13_000_000)
        completion = ["--require-completion"] if args.frames == len(hashes) else []
        report = args.output / "intervals.csv"
        with tempfile.TemporaryDirectory(dir=args.output) as directory:
            staging = Path(directory)
            totals = subprocess.check_output(
                [args.sim, args.rom, staging, str(args.frames), str(cycle_limit),
                 *addresses, *completion],
                text=True,
            )
            check_frames(staging, hashes[:args.frames])
            intervals = frame_intervals(totals, args.frames, args.warmup)
            staged_report = staging / report.name
            with staged_report.open("w", newline="") as csvfile:
                writer = csv.writer(csvfile)
                writer.writerow(("frame", "cycles", "retired_instructions"))
                writer.writerows(intervals)
            staged_report.replace(report)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")

    cycles = [row[1] for row in intervals]
    instructions = [row[2] for row in intervals]
    print(f"Verified {args.frames} indexed DEMO1 frames (320 × 200)")
    print(f"Frames {args.warmup + 1}–{args.frames} average "
          f"{statistics.mean(cycles):,.1f} cycles and "
          f"{statistics.mean(instructions):,.1f} retired instructions per frame")
    print(f"Cycle range {min(cycles):,}–{max(cycles):,}")
    print(f"Per-frame measurements in {report}")


if __name__ == "__main__":
    main()
