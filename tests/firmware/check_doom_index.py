"""Compare guest DEMO1 frames with native Doom and report RTL measurements."""

import argparse
import csv
import hashlib
from pathlib import Path
import re
import statistics
import subprocess
import tempfile


FRAME_BYTES = 320 * 200
FRAME_COUNT = 40
STACK_BYTES = 64 * 1024
NATIVE_GOLDEN = Path(__file__).with_name("doomgeneric_index.sha256")
SYMBOLS = ("benchmark_frame_ready", "benchmark_complete", "benchmark_failed", "doom_framebuffer")
STACK_SYMBOLS = ("__stack_top", "__llvm_libc_heap_limit")


def symbol_addresses(objdump, elf):
    table = subprocess.check_output([objdump, "--syms", elf], text=True)
    required = set(SYMBOLS + STACK_SYMBOLS)
    addresses = {}
    for line in table.splitlines():
        fields = line.split()
        if fields and fields[-1] in required:
            addresses[fields[-1]] = int(fields[0], 16)
    missing = required - addresses.keys()
    if missing:
        raise ValueError(f"Missing symbols in {elf}: {', '.join(sorted(missing))}")

    reserved = addresses["__stack_top"] - addresses["__llvm_libc_heap_limit"]
    if reserved != STACK_BYTES:
        raise ValueError(f"{elf} reserves {reserved:,} stack bytes above the libc heap, "
                         f"expected {STACK_BYTES:,}")
    return [str(addresses[name]) for name in SYMBOLS]


def check_tier1_opcodes(objdump, elf):
    required = {
        "FixedMul": {"d.fixmul": 1},
        "FixedDiv": {"d.fixdiv": 1},
        "R_DrawColumn": {"d.lbux": 2},
        "R_DrawSpan": {"d.spot": 1, "d.lbux": 2},
    }
    for symbol, expected in required.items():
        listing = subprocess.check_output(
            [objdump, "--mattr=+m,+dfix,+dspot,+dlbux", "--no-show-raw-insn",
             f"--disassemble-symbols={symbol}", elf], text=True,
        )
        opcodes = re.findall(r"^\s*[0-9a-f]+:\s+([\w.]+)", listing, re.MULTILINE)
        for opcode, count in expected.items():
            if opcodes.count(opcode) < count:
                raise ValueError(f"Expected at least {count} {opcode} instruction(s) "
                                 f"in {symbol} in {elf}")


def frame_hashes(directory, frames):
    hashes = []
    aggregate = hashlib.sha256()
    for frame in range(1, frames + 1):
        pixels = (directory / f"frame-{frame}.idx").read_bytes()
        if len(pixels) != FRAME_BYTES:
            raise ValueError(f"{directory.name} frame {frame} has {len(pixels)} bytes, "
                             f"expected {FRAME_BYTES}")
        hashes.append(hashlib.sha256(pixels).hexdigest())
        aggregate.update(pixels)
    return hashes, aggregate.hexdigest()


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
    for name in ("sim", "rom", "elf", "objdump", "reference", "wad", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--frames", type=int, required=True)
    parser.add_argument("--warmup", type=int, default=1)
    parser.add_argument("--cycle-limit-scale", type=int, default=1,
                        help="multiply the simulated-cycle watchdog for a slower CPU")
    parser.add_argument("--require-tier1", action="store_true",
                        help="check for Tier 1 instructions in the intended Doom routines")
    args = parser.parse_args()

    if not 1 <= args.warmup < args.frames <= FRAME_COUNT:
        parser.error(f"Require 1 <= warmup < frames <= {FRAME_COUNT}")
    if args.cycle_limit_scale < 1:
        parser.error("Require a positive cycle limit scale")

    try:
        args.output.mkdir(parents=True, exist_ok=True)
        addresses = symbol_addresses(args.objdump, args.elf)
        if args.require_tier1:
            check_tier1_opcodes(args.objdump, args.elf)
            print("Verified Tier 1 instructions in Doom fixed-point and renderer routines")
        # Allow room for initialization and a slower implementation of each frame.
        cycle_limit = args.cycle_limit_scale * (100_000_000 + (args.frames - 1) * 50_000_000)
        completion = ["--require-completion"] if args.frames == FRAME_COUNT else []
        report = args.output / "intervals.csv"
        manifest = args.output / "frames.sha256"
        with tempfile.TemporaryDirectory(dir=args.output) as directory:
            staging = Path(directory).resolve()
            native = staging / "native"
            guest = staging / "guest"
            native.mkdir()
            guest.mkdir()
            subprocess.run([args.reference.absolute(), args.wad.absolute(), native],
                           cwd=staging, check=True)
            expected, native_digest = frame_hashes(native, FRAME_COUNT)
            golden_digest = NATIVE_GOLDEN.read_text().splitlines()[-1]
            if native_digest != golden_digest:
                raise ValueError(f"Native DEMO1 SHA-256 is {native_digest}, "
                                 f"expected {golden_digest}")
            totals = subprocess.check_output(
                [args.sim, args.rom, guest, str(args.frames), str(cycle_limit),
                 *addresses, *completion],
                text=True,
            )
            actual, _ = frame_hashes(guest, args.frames)
            for frame, (digest, reference) in enumerate(zip(actual, expected), start=1):
                if digest != reference:
                    raise ValueError(f"Frame {frame} SHA-256 is {digest}, "
                                     f"native Doom rendered {reference}")
            intervals = frame_intervals(totals, args.frames, args.warmup)
            staged_report = staging / report.name
            with staged_report.open("w", newline="") as csvfile:
                writer = csv.writer(csvfile)
                writer.writerow(("frame", "cycles", "retired_instructions"))
                writer.writerows(intervals)
            staged_manifest = staging / manifest.name
            hash_lines = (f"{digest}  frame-{frame}.idx\n"
                          for frame, digest in enumerate(actual, start=1))
            staged_manifest.write_text("".join(hash_lines))
            staged_report.replace(report)
            staged_manifest.replace(manifest)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")

    cycles = [row[1] for row in intervals]
    instructions = [row[2] for row in intervals]
    print(f"Verified {args.frames} indexed DEMO1 frames (320 × 200) against native Doom")
    print(f"Frames {args.warmup + 1}–{args.frames} average "
          f"{statistics.mean(cycles):,.1f} cycles and "
          f"{statistics.mean(instructions):,.1f} retired instructions per frame")
    print(f"Cycle range {min(cycles):,}–{max(cycles):,}")
    print(f"Per-frame measurements in {report}")
    print(f"Verified frame hashes in {manifest}")


if __name__ == "__main__":
    main()
