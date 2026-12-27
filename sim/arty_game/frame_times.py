"""Report TP1 frame times from a digest-checked Verilator DEMO1 run."""

import argparse
import csv
import re
from pathlib import Path
from typing import NamedTuple


class Interval(NamedTuple):
    frame: int
    clocks: int
    retired: int
    cadence: int


def summarize(intervals, hz, boundary, *, cpu_boundary="UART markers"):
    clocks = sum(item.clocks for item in intervals)
    retired = sum(item.retired for item in intervals)
    times = sorted(item.cadence for item in intervals)
    n = len(times)
    total = sum(times)
    worst = max(intervals, key=lambda item: item.cadence)
    late = sum(t * 35 > hz for t in times)
    ms = 1000 / hz

    def percentile(p):
        # Nearest rank, converted to a zero-based index before division.
        return times[(p * n - 1) // 100] * ms

    print(f"Frames {intervals[0].frame}-{intervals[-1].frame} ({n} intervals)")
    print(
        f"  {clocks} CPU clocks, {retired} retired, {clocks / retired:.6f} CPI between {cpu_boundary}"
    )
    print(f"  {total} CPU clocks between {boundary}, {hz * n / total:.2f} FPS")
    print(
        f"  Mean {total * ms / n:.3f} ms, p95 {percentile(95):.3f} ms, p99 {percentile(99):.3f} ms"
    )
    print(
        f"  Worst frame {worst.frame} at {worst.cadence * ms:.3f} ms, {late} over the 35 Hz budget"
    )


def report(stream, expected=None):
    rows = csv.reader(stream, strict=True)
    if next(rows, None) != ["frame", "cpu_hz", "digest", "uart_clocks", "retired", "spi_clocks"]:
        raise ValueError("Unexpected DEMO1 frame CSV header")

    intervals = []
    last_clocks = last_retired = last_cadence = 0
    for frame, row in enumerate(rows, 1):
        if len(row) != 6:
            raise ValueError(f"Expected six fields for frame {frame}")
        if row[0] != str(frame):
            raise ValueError(f"Expected frame {frame}, got {row[0]!r}")
        _, frequency, digest, uart, instructions, spi = row
        if not all(value.isdecimal() for value in (frequency, uart, instructions, spi or "0")):
            raise ValueError(f"Invalid counter at frame {frame}")
        if not re.fullmatch("[0-9a-fA-F]{8}", digest):
            raise ValueError(f"Invalid digest format at frame {frame}")
        if expected is not None and (
            frame > len(expected) or int(digest, 16) != expected[frame - 1]
        ):
            raise ValueError(f"Wrong native digest at frame {frame}")
        if frame == 1:
            hz = int(frequency)
            lcd = bool(spi)
            if hz == 0:
                raise ValueError("Expected a positive CPU frequency")
        elif int(frequency) != hz or bool(spi) != lcd:
            raise ValueError(f"Clock frequency or display mode changed at frame {frame}")

        # The first marker establishes the baseline, excluding startup and the first render.
        clocks, retired, cadence = int(uart), int(instructions), int(spi or uart)
        if frame > 1:
            elapsed = clocks - last_clocks
            count = retired - last_retired
            period = cadence - last_cadence
            if min(elapsed, count, period) <= 0:
                raise ValueError(f"Non-increasing counter at frame {frame}")
            intervals.append(Interval(frame, elapsed, count, period))
        last_clocks, last_retired, last_cadence = clocks, retired, cadence

    frames = len(intervals) + 1
    if frames not in (256, 5026):
        raise ValueError("Expected a 256-frame or 5026-frame DEMO1 run")
    scope = "opening section" if frames == 256 else "full replay"
    print(f"TP1 DEMO1 simulation at {hz:,} Hz ({scope}, {frames} frames)")
    boundary = "SPI completions" if lcd else "UART markers"
    summarize(intervals, hz, boundary)
    if frames >= 4100:
        summarize([item for item in intervals if 4001 <= item.frame <= 4100], hz, boundary)
    return hz, lcd, intervals


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    args = parser.parse_args()
    try:
        with args.csv.open(encoding="ascii", newline="") as stream:
            report(stream)
    except (OSError, ValueError, csv.Error) as error:
        parser.exit(1, f"Cannot report {args.csv} ({error})\n")
