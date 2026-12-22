#!/usr/bin/env python3
"""Compare projected pixel service with normally issued, uncontended RTL spans."""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import re

from replay_timing import PIXEL_FIXED_CLOCKS

TP_GRANT, WRITE, ACTIVE_SPAN, TP_REQUEST = 4, 16, 64, 128


def count_where(block, mask, expected):
    table = bytes(int(value & mask == expected) for value in range(256))
    return block.translate(table).count(1)


def calibrate(directory):
    with (directory / "events.csv").open() as file:
        spans = [row for row in csv.DictReader(file) if row["event"] == "span_go"]
    demand = (directory / "demand.bin").read_bytes()
    active = demand.translate(bytes(int(bool(value & ACTIVE_SPAN)) for value in range(256)))
    intervals = list(re.finditer(b"\x01+", active))
    if len(intervals) != len(spans):
        raise ValueError("Active spans cannot be paired one-to-one with the GO events")
    groups = {}
    differences = Counter()
    corrected = Counter()
    for row, interval in zip(spans, intervals):
        dest, count = int(row["a"]), int(row["b"])
        # First active cycle follows dequeue. An empty FIFO may spend longer
        # idle before dequeue, which is CPU dispatch time rather than service.
        if interval.start() + 1 <= int(row["cycle"]):
            raise ValueError("Span became active before its GO was accepted")
        block = demand[interval.start() : interval.end()]
        if not any(value & TP_REQUEST for value in block):
            raise ValueError("Capture lacks TP0 request signal")
        granted = count_where(block, TP_GRANT, TP_GRANT)
        writes = count_where(block, TP_GRANT | WRITE, TP_GRANT | WRITE)
        denied = count_where(block, TP_GRANT | TP_REQUEST, TP_REQUEST)
        predicted_writes = (dest % 4 + count) // 4 + 1
        extra_reads = granted - writes - (count + 1)
        if writes != predicted_writes or extra_reads not in (0, 64):
            raise ValueError(f"Unexpected SRAM traffic for span at clock {row['cycle']}")
        # Use actual refill occurrence to isolate service time from the
        # distinction between the replay's cold cache and the baseline cache.
        estimated = PIXEL_FIXED_CLOCKS + count + 1 + writes + 2 * extra_reads
        actual = len(block) + 1  # include the required dequeue clock
        key = f"{'contended' if denied else 'uncontended'}_{'miss' if extra_reads else 'hit'}"
        group = groups.setdefault(key, Counter())
        group.update(
            spans=1,
            pixels=count + 1,
            actual=actual,
            estimated=estimated,
            denied=denied,
            measured_grants=granted,
        )
        corrected[actual - denied - estimated] += 1
        if not denied:
            differences[actual - estimated] += 1
    for group in groups.values():
        group["actual_over_estimated"] = group["actual"] / group["estimated"]
        adjusted = group["actual"] - group["denied"]
        group["adjusted_over_estimated"] = adjusted / group["estimated"]
        group["adjusted_minus_estimated"] = adjusted - group["estimated"]
    return {
        "spans": len(spans),
        "fixed_clocks": PIXEL_FIXED_CLOCKS,
        "service": groups,
        "uncontended_difference_histogram": dict(sorted(differences.items())),
        "denial_adjusted_difference_histogram": dict(sorted(corrected.items())),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    args = parser.parse_args()
    print(json.dumps(calibrate(args.capture), indent=2))
