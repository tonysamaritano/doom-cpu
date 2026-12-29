"""Configure only the Arty A7-100T's dedicated power-monitor inputs."""

import csv
import json
import sys
from pathlib import Path

# Bank 15. Each entry owns both halves of one otherwise unused LIOB33.
PAIRS = {
    1: ("C12", "B12", 143, 87),
    9: ("F13", "F14", 139, 79),
    2: ("B16", "B17", 135, 71),
    10: ("A15", "A16", 133, 67),
}

# Local bit offsets in the two IOB frames. The pinned openXC7 database
# lacks the analog switches at 38:88 and 39:39. The identical input-only
# pattern (no pulls or digital outputs) occurs on all nine AUX pairs in
# Digilent's Arty A7 100/XADC/2022.1-2 reference design, including AD0 in
# this bank. See docs/architecture/arty-a7-soc.md for the hardware check.
ANALOG = {38: (2, 8, 14, 88, 94, 118), 39: (9, 33, 39, 113, 119, 125)}


def configure(db, fasm, frames):
    with (db / "xc7a100tcsg324-1/package_pins.csv").open() as source:
        pins = {row["pin"]: row for row in csv.DictReader(source)}
    grid = json.loads((db / "xc7a100t/tilegrid.json").read_text())
    adc = "MONITOR_BOT_X46Y131.XADC."
    mode = fasm.intersection(f"{adc}INIT_41[{bit}]" for bit in range(12, 16))
    if mode != {adc + "INIT_41[14]"}:
        raise ValueError("Expected simultaneous sampling mode")
    channels = {line for line in fasm if line.startswith(adc + "INIT_49")}
    if adc + "IN_USE" not in fasm or channels != {adc + "INIT_49[1]", adc + "INIT_49[2]"}:
        raise ValueError("Expected simultaneous VAUX1/9 and VAUX2/10")
    for channel, (p, n, y, offset) in PAIRS.items():
        tile = f"LIOB33_X0Y{y}"
        if any(line.startswith(tile + ".") for line in fasm):
            raise ValueError(f"Digital pin conflict on {tile}")
        for pad, side in ((p, "P"), (n, "N")):
            pin = pins[pad]
            if pin["tile"] != tile or not pin["pin_function"].endswith(f"_AD{channel}{side}_15"):
                raise ValueError(f"Unexpected pin function on {pad}")
        region = grid[tile]["bits"]["CLB_IO_CLK"]
        if region != dict(baseaddr="0x00000000", frames=42, words=4, offset=offset):
            raise ValueError(f"Unexpected geometry for {tile}")
        for minor, bits in ANALOG.items():
            row = frames[minor]
            if len(row) != 101 or any(row[offset : offset + 4]):
                raise ValueError(f"Nonempty or malformed IOB frame for {tile}")
            for bit in bits:
                row[offset + bit // 32] |= 1 << (bit % 32)


def main(db):
    features = set(Path("design.fasm").read_text().splitlines())
    frames = {}
    for line in Path("digital.frames").read_text().splitlines():
        address, words = line.split()
        frames[int(address, 16)] = [int(word, 16) for word in words.split(",")]
    configure(db, features, frames)
    with Path("design.frames").open("w") as out:
        for address, row in frames.items():
            words = ",".join(f"0x{x:08x}" for x in row)
            print(f"0x{address:08x} {words}", file=out)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
