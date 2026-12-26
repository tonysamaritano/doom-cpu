"""Bound IRQ service gaps while the cached console presents and receives at line rate."""

import csv
from pathlib import Path
import re
import subprocess
import sys
from typing import NamedTuple


class Counters(NamedTuple):
    received: int
    discontinuities: int
    overruns: int
    peak_drain: int
    ticks: int
    presentations: int
    gap: int
    hold: int
    elapsed: int
    data_misses: int


def check(output, case, count, hz, period, depth):
    if not re.fullmatch(rb"(?:[0-9a-f]{8}\n){10}OK\n", output):
        raise ValueError(f"Missing or malformed guest report {output!r}")
    stats = Counters(*(int(line, 16) for line in output.splitlines()[:-1]))
    print(case, stats)
    if stats.elapsed < count * period or stats.ticks != stats.elapsed // (hz // 100):
        raise ValueError("Incorrect elapsed time or 100 Hz tick count")
    if (
        stats.data_misses < 512
        or stats.presentations < 3
        or stats.peak_drain < min(depth, 60_000 // period)
    ):
        raise ValueError("Insufficient DDR, display or interrupt load")
    if case != "busy" and not 60_000 <= stats.hold < 65_000:
        raise ValueError("Expected an idle snapshot and 20,000 additional masked clocks")
    if case == "idle":
        if stats.received != count or stats.discontinuities or stats.overruns:
            raise ValueError("Missing, repeated or out-of-order UART data")
        # Leave one character of margin before a full FIFO could overflow.
        if not 60_000 <= stats.gap < (depth - 1) * period:
            raise ValueError("Receive service gap outside the loaded operating range")
    else:
        # A timeout or an arbitrary bad byte must never pass as an overrun.
        if not (0 < stats.received < count and stats.discontinuities and stats.overruns):
            raise ValueError("Expected data loss and a hardware overrun")
        if min(stats.hold, stats.gap) <= depth * period:
            raise ValueError("Expected a service gap longer than the FIFO can absorb")
    return stats


def check_presentations(trace, case, stats, capacity):
    with trace.open() as source:
        rows = list(csv.DictReader(source))
    accepted = [r for r in rows if r["event"] == "present"]
    blocked = [r for r in rows if r["event"] == "present_busy"]
    idle = [r for r in rows if r["event"] == "display_idle"]
    # The guest counts only the requests after initialization. The last
    # transfer may still be in flight when it finishes reporting.
    if [int(r["value"]) for r in accepted] != list(range(stats.presentations + 1)):
        raise ValueError("PRESENT count or previous frame number differs from guest")
    if len(idle) not in (len(accepted) - 1, len(accepted)) or any(
        int(r["value"]) != i for i, r in enumerate(idle, 1)
    ):
        raise ValueError("Missing or repeated LCD completion")
    if case != "busy":
        if blocked:
            raise ValueError("Requested PRESENT before idle")
        return
    # After setup and the first idle request, the deliberate offender
    # issues the next PRESENT during every transfer. The CPU must wait.
    if len(blocked) != len(accepted) - 2:
        raise ValueError("Wrong blocked presentation count")
    for i, start in enumerate(blocked, 1):
        end = accepted[i + 1]
        if (
            int(start["value"]) != i
            or int(start["count"]) <= int(accepted[i]["count"])
            or int(end["count"]) - int(start["count"]) <= capacity
            or end["count"] != idle[i]["count"]
            or end["retired"] != start["retired"]
        ):
            raise ValueError(f"Expected a blocking read until idle: {start}, {end}")


def run(simulator, image, normal_depth, case):
    model = subprocess.check_output([simulator, "--model"], text=True)
    parameters = dict(item.split("=", 1) for item in model.split() if "=" in item)
    depth = int(parameters["UART0_RX_DEPTH"])
    if case not in ("idle", "shallow", "busy") or depth != (
        normal_depth // 2 if case == "shallow" else normal_depth
    ):
        raise ValueError("Unexpected model or test case")
    hz = int(parameters["CLOCK_HZ"])
    baud = int(parameters["UART0_BAUD"])
    period = 10 * ((hz + baud // 2) // baud)
    payload = "".join(chr(ord("!") + i % (ord("z") - ord("!"))) for i in range(6000))
    mode = "B" if case == "busy" else "I"
    trace = image.with_suffix(f".{case}.csv")
    entry = re.search(r"#define ROM0_BASE \((\d+)\)", image.with_name("soc.h").read_text())
    output = subprocess.check_output(
        [
            simulator,
            "--console",
            image,
            "--exchange",
            "RX",
            mode + payload,
            "--events",
            trace,
            f"{int(entry[1]):x}",
            "--stop-on-line",
            "OK",
            "--cycles",
            str(hz),
        ]
    )
    stats = check(output, case, len(payload), hz, period, depth)
    check_presentations(trace, case, stats, depth * period)


if __name__ == "__main__":
    try:
        run(sys.argv[1], Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
    except subprocess.CalledProcessError as error:
        sys.exit(f"Console simulator failed with exit code {error.returncode}")
    except ValueError as error:
        sys.exit(f"Console load test failed: {error}")
