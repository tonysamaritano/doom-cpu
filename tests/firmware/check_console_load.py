"""Bound IRQ service gaps while the cached console presents and receives at line rate."""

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
    output = subprocess.check_output(
        [
            simulator,
            "--console",
            image,
            "--exchange",
            "RX",
            mode + payload,
            "--stop-on-line",
            "OK",
            "--cycles",
            str(hz),
        ]
    )
    check(output, case, len(payload), hz, period, depth)


if __name__ == "__main__":
    try:
        run(sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4])
    except subprocess.CalledProcessError as error:
        sys.exit(f"Console simulator failed with exit code {error.returncode}")
    except ValueError as error:
        sys.exit(f"Console load test failed: {error}")
