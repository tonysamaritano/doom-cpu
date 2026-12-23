"""Verify the routed clock and decode the packed Series 7 frames before publication."""

import json
import math
from pathlib import Path
import sys


def check_clock(report, mhz):
    clocks = json.loads(report.read_text())["fmax"]
    if len(clocks) != 1:
        raise ValueError(f"expected one routed clock, got {clocks}")
    if not 0 < mhz <= 1_000_000:
        raise ValueError(f"invalid target frequency {mhz} MHz")
    name, rate = next(iter(clocks.items()))
    # nextpnr truncates a derived clock's period to whole picoseconds before
    # converting back to MHz. Allow float32 rounding at either value only.
    period_ps = math.floor(1_000_000 / mhz)
    targets = (mhz, 1_000_000 / period_ps)
    constraint = rate["constraint"]
    if (
        not any(math.isclose(constraint, target, rel_tol=2**-23) for target in targets)
        or not math.isfinite(rate["achieved"])
        or rate["achieved"] < max(mhz, constraint)
    ):
        raise ValueError(f"expected {mhz} MHz on {name}, got {rate}")
    print(f"Routed {name} estimate {rate['achieved']:.2f} MHz, target {mhz} MHz")


def read_frames(records):
    frames = {}
    for record in records:
        address, *data = record.replace(",", " ").split()
        address = int(address, 16)
        if address in frames or len(data) != 101:
            raise ValueError(f"invalid Series 7 frame at {address:#x}")
        frames[address] = [int(word, 16) for word in data]
    return frames


def check_frames(source, decoded):
    expected = read_frames(source.read_text().splitlines())
    actual = read_frames(decoded.read_text().split(".frame ")[1:])
    if not any(map(any, expected.values())):
        raise ValueError("empty configuration")
    # bitread strips the ECC and includes additional zero-filled frames.
    for address, words in expected.items():
        if actual.pop(address, None) != words:
            raise ValueError(f"missing or changed frame at {address:#x}")
    if any(map(any, actual.values())):
        raise ValueError("extra nonzero configuration data")
    print(f"Verified {len(expected)} source frames and {len(actual)} zero-filled frames")


if __name__ == "__main__":
    check_clock(Path("route.json"), float(sys.argv[1]))
    check_frames(Path("design.frames"), Path("decoded.frames"))
