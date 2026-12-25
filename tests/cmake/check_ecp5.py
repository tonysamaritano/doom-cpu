"""Require native cells and positive mapping evidence for each large array."""

import json
from pathlib import Path
import re
import sys

CELLS = {
    "LUT4",
    "PFUMX",
    "L6MUX21",
    "CCU2C",
    "TRELLIS_FF",
    "TRELLIS_DPR16X4",
    "DP16KD",
    "PDPW16KD",
    "MULT18X18D",
    "ALU54B",
    "VHI",
    "VLO",
    "$scopeinfo",
}


def large_arrays(lines):
    sizes = {}
    for line in lines:
        words = line.split()
        if words[:2] == ["cell", "$mem_v2"]:
            name = words[2].lstrip("\\")
            params = {}
        elif words[:2] in (["parameter", "\\SIZE"], ["parameter", "\\WIDTH"]):
            params[words[1]] = int(words[2])
            if len(params) == 2:
                bits = params["\\SIZE"] * params["\\WIDTH"]
                if bits > 4096:
                    sizes[name] = bits
    return sizes


def check(top):
    cells = json.loads(Path("cells.json").read_text())["design"]["num_cells_by_type"]
    unknown = set(cells) - CELLS
    if unknown:
        sys.exit(f"Unmapped cells in {top}: {sorted(unknown)}")
    with Path("memories.il").open() as memories:
        arrays = large_arrays(memories)
    if not arrays:
        sys.exit(f"No large memories found in {top}")
    log = Path("map.log").read_text()
    mapped = set(re.findall(r"mapping memory " + re.escape(top) + r"\.(\S+) via ", log))
    for name, bits in arrays.items():
        if name not in mapped:
            sys.exit(f"No RAM mapping for {name} ({bits} bits)")
    ram = cells.get("DP16KD", 0) + cells.get("PDPW16KD", 0)
    print(f"{top} mapped {len(arrays)} large arrays, {ram} ECP5 blocks, {cells['LUT4']} LUT4")


if __name__ == "__main__":
    check(sys.argv[1])
