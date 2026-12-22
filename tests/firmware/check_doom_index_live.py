"""Verify that the live Doom ROM renders past the benchmark limit."""

import argparse
from pathlib import Path
import re
import subprocess
import tempfile

from check_doom_index import frame_hashes, symbol_addresses


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sim", "rom", "elf", "objdump", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--engine", choices=("TP0", "TP1"), default="TP0")
    args = parser.parse_args()
    addresses = symbol_addresses(args.objdump, args.elf)
    frame_count = 64
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="live-", dir=args.output) as directory:
        captures = Path(directory)
        report = subprocess.check_output(
            [args.sim, args.rom, captures, str(frame_count), "0", *addresses, "--live-stats"],
            text=True,
        )
        hashes, _ = frame_hashes(captures, frame_count)
        unique_frames = len(set(hashes))
        if unique_frames <= 40 or len(set(hashes[40:])) <= 1:
            raise ValueError(
                f"Live Doom rendered {unique_frames} distinct indexed frames "
                f"in {frame_count} markers or stopped animating after marker 40"
            )
        check_stats(report, frame_count, args.engine)
        print(f"Verified {frame_count} frame markers and {unique_frames} distinct indexed frames")
        print(report, end="")


def check_stats(report, frame_count, engine):
    headers = ("Frame", "Clocks/frame", "CPI", "MHz @ 35 fps", f"{engine} busy", "Host fps")
    lines = report.strip().splitlines()
    if len(lines) < 2 or not all(heading in lines[0] for heading in headers):
        raise ValueError(f"Missing live timing table headings:\n{report}")
    previous_frame = 1
    for line in lines[1:]:
        row = re.fullmatch(
            r"\s*(\d+)\s+(\d+)\s+(\d+\.\d{3})\s+(\d+\.\d{2})"
            r"\s+(\d+\.\d)%\s+(\d+\.\d{2})",
            line,
        )
        if not row:
            raise ValueError(f"Invalid live timing row: {line}")
        frame, clocks = map(int, row.groups()[:2])
        cpi, mhz, busy, fps = map(float, row.groups()[2:])
        if not (
            previous_frame < frame <= frame_count
            and clocks > 0
            and cpi >= 1
            and 0 <= busy <= 100
            and fps > 0
        ):
            raise ValueError(f"Invalid live timing counters: {line}")
        if abs(mhz - clocks * 35 / 1_000_000) > 0.0051:
            raise ValueError(f"Clock projection does not match clocks per frame: {line}")
        previous_frame = frame
    if previous_frame != frame_count or busy <= 0:
        raise ValueError(f"Missing final live timing counters with {engine} activity: {lines[-1]}")


if __name__ == "__main__":
    main()
