"""Generate the visualization macro and its storage-node coordinates.

Run with Python in an output directory under build/. Pass an OpenRAM source
checkout at revision 2f7b3866418ac1ce17ad959207a1489033d8c577 as the argument.
The FreePDK45 library supplies the single-port six-transistor bitcell.
"""

import argparse
import csv
import os
import re
from pathlib import Path
import sys

import numpy as np


def transform(inst):
    angle = np.radians(inst.rotate)
    rotation = np.array([[np.cos(angle), -np.sin(angle)], [np.sin(angle), np.cos(angle)]])
    signs = {"": (1, 1), "R0": (1, 1), "MX": (1, -1), "MY": (-1, 1), "XY": (-1, -1)}
    matrix = np.eye(3)
    matrix[:2, :2] = rotation @ np.diag(signs[inst.mirror])
    matrix[:2, 2] = [inst.offset.x, inst.offset.y]
    return matrix


def check_array_connections(spice, mux):
    """Check every storage wordline, differential bitline and column selection."""
    statements = re.sub(r"\n\+ ?", " ", spice).splitlines()
    instances = {
        line.split()[0]: line.split()[1:]
        for line in statements
        if line.startswith("X") and line.endswith((" cell_1rw", "_column_mux"))
    }
    for col in range(64 * mux):
        bit, select = divmod(col, mux)
        pins = instances[f"XXMUX{col}"][:-1]
        if pins != [
            f"bl_{col}",
            f"br_{col}",
            f"bl_out_{bit}",
            f"br_out_{bit}",
            f"sel_{select}",
            "gnd",
        ]:
            raise ValueError(f"Unexpected column multiplexer at column {col}")
        for row in range(512 // mux):
            pins = instances[f"Xbit_r{row}_c{col}"][:-1]
            if pins != [f"bl_0_{col}", f"br_0_{col}", f"wl_0_{row}", "vdd", "gnd"]:
                raise ValueError(f"Unexpected storage connections at row {row}, column {col}")


def write_map(sram, separator):
    """Follow OpenRAM's named SPICE hierarchy and compose each physical placement."""
    import gdstk

    layout = gdstk.read_gds("icache.gds")
    bitcell = next(cell for cell in layout.cells if cell.name == "cell_1rw")
    nodes = {label.text: [*label.origin, 1] for label in bitcell.labels}
    # Check individual Q and Q_bar positions against the emitted layout, independently
    # of the compiler's in-memory hierarchy transforms.
    physical = {"Q": set(), "Q_bar": set()}
    for label in layout.top_level()[0].get_labels():
        if label.text in physical:
            physical[label.text].add(tuple(round(v, 4) for v in label.origin))
    seen = set()
    parents = {}
    mux = sram.s.words_per_row
    check_array_connections(Path("icache.sp").read_text(), mux)
    with open("bitcells.csv", "w", newline="") as stream:
        out = csv.writer(stream)
        out.writerow(
            ["word", "bit", "row", "column", "instance", "q_x_um", "q_y_um", "qb_x_um", "qb_y_um"]
        )
        for word in range(512):
            for bit in range(64):
                row, select = divmod(word, mux)
                col = bit * mux + select
                name, leaf = sram.s.get_cell_name("sram", row, col)
                parent, _, _ = name.rpartition(separator + "x")
                if parent not in parents:
                    module = sram.s
                    matrix = np.eye(3)
                    for part in parent.split(separator + "x")[1:]:
                        inst = next(i for i in module.insts if i.name == part)
                        matrix = matrix @ transform(inst)
                        module = inst.mod
                    parents[parent] = matrix
                matrix = parents[parent] @ transform(leaf)
                coords = []
                for node in ("Q", "Q_bar"):
                    point = tuple(np.round((matrix @ nodes[node])[:2], 4))
                    if point not in physical[node]:
                        raise ValueError(f"{name} {node} missing at {point} in GDS")
                    coords.extend(point)
                if tuple(coords[:2]) in seen:
                    raise ValueError(f"Duplicate cell placement for {name}")
                seen.add(tuple(coords[:2]))
                out.writerow([word, bit, row, col, name, *coords])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    args = parser.parse_args()
    source = args.source.resolve()
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(source))
    os.environ["OPENRAM_HOME"] = str(source / "compiler")
    os.environ["OPENRAM_TECH"] = str(source / "technology")
    from common import make_openram_package

    make_openram_package()
    import openram

    openram.init_openram(str(Path(__file__).with_name("config.py").resolve()), is_unit_test=True)
    openram.setup_bitcell()
    macro = openram.sram()
    macro.gds_write("icache.gds")
    macro.sp_write("icache.sp")
    macro.lef_write("icache.lef")
    write_map(macro, openram.OPTS.hier_seperator)
