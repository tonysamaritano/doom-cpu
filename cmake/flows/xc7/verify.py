"""Verify the routed clock and decode the packed Series 7 frames before publication."""

import json
import math
from pathlib import Path
import sys


def parse_clocks(arguments):
    clocks = {}
    for argument in arguments:
        name, _, value = argument.partition("=")
        mhz = float(value)
        if not name or name in clocks or not 0 < mhz <= 1_000_000:
            raise ValueError(f"invalid clock specification {argument!r}")
        clocks[name] = mhz
    if not clocks:
        raise ValueError("expected at least one clock")
    return clocks


def check_rate(name, rate, mhz):
    if not 0 < mhz <= 1_000_000:
        raise ValueError(f"invalid target frequency {mhz} MHz")
    # nextpnr truncates a derived clock's period to whole picoseconds before
    # converting back to MHz. Allow float32 rounding at either value only.
    period_ps = math.floor(1_000_000 / mhz)
    targets = (mhz, 1_000_000 / period_ps)
    constraint = rate["constraint"]
    if (
        not any(math.isclose(constraint, target, rel_tol=2**-23) for target in targets)
        or not math.isfinite(rate["achieved"])
        or rate["achieved"] <= max(mhz, constraint)
    ):
        raise ValueError(f"expected {mhz} MHz on {name}, got {rate}")
    print(f"Routed {name} estimate {rate['achieved']:.2f} MHz, target {mhz} MHz")


def check_clock(report, mhz):
    clocks = json.loads(report.read_text())["fmax"]
    if len(clocks) != 1:
        raise ValueError(f"expected one routed clock, got {clocks}")
    name, rate = next(iter(clocks.items()))
    check_rate(name, rate, mhz)


def check_clocks(report, expected):
    routed = json.loads(report.read_text())
    clocks = routed["fmax"]
    if not expected or clocks.keys() != expected.keys():
        raise ValueError(f"expected clocks {sorted(expected)}, got {sorted(clocks)}")
    for name, mhz in expected.items():
        check_rate(name, clocks[name], mhz)
    if len(expected) == 1:
        return

    # Gray FIFO pointers can change on successive source edges. Payloads
    # must settle before the synchronized pointer reaches the reader.
    # Bound crossings including setup to the shorter clock period. This
    # checks routed delays only. It cannot prove synchronizer placement,
    # metastability margins, or protocol correctness.
    required = set()
    for name in expected.keys() - {"cpu_clk"}:
        required.update({("cpu_clk", name), (name, "cpu_clk")})
    edges = {f"posedge {name}": name for name in expected}
    for path in routed.get("critical_paths", []):
        source, target = path["from"], path["to"]
        if source not in edges or target not in edges:
            raise ValueError(f"unexpected clock path {source} -> {target}")
        if source == target:
            continue
        src, dst = edges[source], edges[target]
        delays = [hop["delay"] for hop in path["path"]]
        period = 1000 / max(max(expected[c], clocks[c]["constraint"]) for c in (src, dst))
        delay = math.fsum(delays)
        if any(d < 0 for d in delays) or not 0 < delay < period:
            raise ValueError(f"{src} -> {dst} delay {delay} ns must be below {period} ns")
        print(f"Routed {src} -> {dst} delay {delay:.3f} ns, limit {period:.3f} ns")
        required.discard((src, dst))
    if required:
        raise ValueError(f"missing routed crossings {sorted(required)}")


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
    if len(sys.argv) == 2 and "=" not in sys.argv[1]:
        check_clock(Path("route.json"), float(sys.argv[1]))
    else:
        check_clocks(Path("route.json"), parse_clocks(sys.argv[1:]))
    check_frames(Path("design.frames"), Path("decoded.frames"))
