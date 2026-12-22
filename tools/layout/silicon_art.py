#!/usr/bin/env python3
"""Generate the silicon art macro and the documentation seal ring for a die.

The art is drawn the Tiny Tapeout way: Manhattan top-metal shapes inside an
ordinary macro, so placement, power and routing keep clear of it and DRC runs
over it. Every artwork piece is rasterised onto one pixel grid whose pitch
meets the Nangate45 metal10 width (0.8 um) and wide-wire spacing (1.5 um)
rules, so any two separate shapes are at least one pixel apart.

Outputs a LEF macro (SIZE is its placement boundary; OBS holds the drawn metal)
and a GDS cell on the FreePDK45 metal10 drawing layer, plus a seal-ring cover
macro that marks the die edge. FreePDK45 publishes no seal-ring rules, so that
ring documents intent and is not a manufacturable guard structure.
"""

import argparse
from pathlib import Path
import re
import struct
import xml.etree.ElementTree as ET

GRID = 0.005
PIXEL = 1.6  # um: >= metal10 width 0.8 and spacing 1.5
ART_LAYER = "metal10"
GDS_LAYER = (29, 0)  # FreePDK45.lyt metal10 drawing
BOUNDARY_LAYER = (235, 0)  # FreePDK45.lyt OUTLINE
METALS = [f"metal{i}" for i in range(1, 11)]


def svg_contours(path):
    """Closed straight-line contours of a single-path SVG (M/L/Z, absolute or relative)."""
    root = ET.parse(path).getroot()
    paths = [e for e in root.iter() if e.tag.endswith("path")]
    if len(paths) != 1:
        raise ValueError(f"{path}: expected one path")
    tokens = re.findall(r"[MmLlZz]|-?[\d.]+(?:e-?\d+)?,-?[\d.]+(?:e-?\d+)?", paths[0].attrib["d"])
    contours, contour, current, command = [], [], (0.0, 0.0), None
    for token in tokens:
        if token in "Zz":
            if len(contour) < 3:
                raise ValueError(f"{path}: incomplete contour")
            contours.append(contour)
            current, contour, command = contour[0], [], None
        elif token in "MmLl":
            command = token
        else:
            if command is None:
                raise ValueError(f"{path}: expected a move or line command")
            x, y = map(float, token.split(","))
            current = (x + current[0], y + current[1]) if command.islower() else (x, y)
            contour.append(current)
            command = "l" if command.islower() else "L"
    if contour or not contours:
        raise ValueError(f"{path}: expected closed contours")
    return contours


def rasterise(contours, width_px):
    """Nonzero-winding fill sampled at pixel centres; rows run top to bottom (SVG y down)."""
    points = [p for c in contours for p in c]
    xmin, xmax = min(x for x, _ in points), max(x for x, _ in points)
    ymin, ymax = min(y for _, y in points), max(y for _, y in points)
    scale = width_px / (xmax - xmin)
    height_px = max(1, round((ymax - ymin) * scale))
    edges = [(p, q) for c in contours for p, q in zip(c, c[1:] + c[:1]) if p[1] != q[1]]
    grid = []
    for row in range(height_px):
        y = ymin + (row + 0.5) / scale
        crossings = []
        for (x0, y0), (x1, y1) in edges:
            if min(y0, y1) <= y < max(y0, y1):
                crossings.append((x0 + (y - y0) * (x1 - x0) / (y1 - y0), 1 if y1 > y0 else -1))
        crossings.sort()
        line = [False] * width_px
        winding, index = 0, 0
        for col in range(width_px):
            x = xmin + (col + 0.5) / scale
            while index < len(crossings) and crossings[index][0] <= x:
                winding += crossings[index][1]
                index += 1
            line[col] = winding != 0
        grid.append(line)
    return grid


def join_diagonals(grid):
    """Fill one pixel of every checkerboard 2x2 so corner-touching shapes merge."""
    changed = True
    while changed:
        changed = False
        for y in range(len(grid) - 1):
            for x in range(len(grid[0]) - 1):
                a, b, c, d = grid[y][x], grid[y][x + 1], grid[y + 1][x], grid[y + 1][x + 1]
                if a and d and not b and not c:
                    grid[y][x + 1] = changed = True
                elif b and c and not a and not d:
                    grid[y][x] = changed = True
    return grid


def compose(contours, width_px, margin=4):
    logo = rasterise(contours, width_px)
    cols = width_px + 2 * margin
    blank = [False] * cols
    canvas = [blank.copy() for _ in range(margin)]
    canvas += [[False] * margin + row + [False] * margin for row in logo]
    canvas += [blank.copy() for _ in range(margin)]
    return join_diagonals(canvas)


def signature_grid(path):
    """Pack the optional cache signature into the 80 µm artwork strip."""
    return compose(svg_contours(path), width_px=round(80 / PIXEL), margin=0)


def rectangles(grid):
    """Merge pixel runs into maximal vertical stacks; y is flipped to layout (up)."""
    rows = len(grid)
    open_runs, boxes = {}, []
    for r in range(rows + 1):
        runs = set()
        if r < rows:
            x = 0
            line = grid[rows - 1 - r]
            while x < len(line):
                if line[x]:
                    start = x
                    while x < len(line) and line[x]:
                        x += 1
                    runs.add((start, x))
                else:
                    x += 1
        for run in list(open_runs):
            if run not in runs:
                boxes.append((run[0], open_runs.pop(run), run[1], r))
        for run in runs:
            open_runs.setdefault(run, r)
    return [tuple(v * PIXEL for v in box) for box in sorted(boxes)]


def q(value):
    return f"{round(value / GRID) * GRID:.3f}"


def write_if_changed(path, data):
    # An artwork-only GDS change can reuse the route if the LEFs are identical.
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def write_lef(path, name, size, layers, lef_class="BLOCK"):
    out = [
        "VERSION 5.8 ;",
        'BUSBITCHARS "[]" ;',
        'DIVIDERCHAR "/" ;',
        "",
        f"MACRO {name}",
        f"  CLASS {lef_class} ;",
        f"  FOREIGN {name} 0 0 ;",
        "  ORIGIN 0 0 ;",
        f"  SIZE {q(size[0])} BY {q(size[1])} ;",
        "  SYMMETRY X Y ;",
        "  OBS",
    ]
    for layer, boxes in layers.items():
        out.append(f"    LAYER {layer} ;")
        out += [f"      RECT {' '.join(q(v) for v in box)} ;" for box in boxes]
    out += ["  END", f"END {name}", "", "END LIBRARY", ""]
    write_if_changed(path, "\n".join(out).encode())


def gds_real(value):
    if value == 0:
        return b"\0" * 8
    exponent = 64
    mantissa = abs(value)
    while mantissa >= 1:
        mantissa /= 16
        exponent += 1
    while mantissa < 1 / 16:
        mantissa *= 16
        exponent -= 1
    bits = (0x80 if value < 0 else 0) << 56 | exponent << 56 | int(mantissa * (1 << 56))
    return struct.pack(">Q", bits)


def write_gds(path, name, size, boxes):
    def record(kind, data=b""):
        return struct.pack(">H", 4 + len(data)) + struct.pack(">H", kind) + data

    def string(kind, value):
        data = value.encode()
        return record(kind, data + (b"\0" if len(data) % 2 else b""))

    date = struct.pack(">12h", 2026, 1, 1, 0, 0, 0, 2026, 1, 1, 0, 0, 0)
    out = [
        record(0x0002, struct.pack(">h", 600)),
        record(0x0102, date),
        string(0x0206, "RISC_DOOM_ART"),
        record(0x0305, gds_real(0.001) + gds_real(1e-9)),
        record(0x0502, date),
        string(0x0606, name),
    ]
    polygons = [(GDS_LAYER, box) for box in boxes]
    polygons.append((BOUNDARY_LAYER, (0, 0, *size)))
    for (layer, datatype), (x0, y0, x1, y1) in polygons:
        pts = [(x0, y0), (x1, y0), (x1, y1), (x0, y1), (x0, y0)]
        xy = b"".join(struct.pack(">2i", round(x * 1000), round(y * 1000)) for x, y in pts)
        out += [
            record(0x0800),
            record(0x0D02, struct.pack(">h", layer)),
            record(0x0E02, struct.pack(">h", datatype)),
            record(0x1003, xy),
            record(0x1100),
        ]
    out += [record(0x0700), record(0x0400)]
    write_if_changed(path, b"".join(out))


def check_rules(boxes):
    """Every shape is whole pixels, so width >= PIXEL; corner-only contacts were joined."""
    for box in boxes:
        for v in box:
            if abs(v / GRID - round(v / GRID)) > 1e-6:
                raise ValueError(f"Off-grid artwork edge {v}")
        if box[2] - box[0] < 0.8 or box[3] - box[1] < 0.8:
            raise ValueError(f"Artwork shape narrower than metal10 width: {box}")


def seal_ring(path, die, band=6.0, edge=1.0):
    """Stacked-metal ring around the die edge, as two bands with chamfered ends.

    RD_SEALRING_H spans the die width (bottom and, mirrored, top) and
    RD_SEALRING_V fills the sides between them, so each instance covers only
    the edge band and never the core.
    """
    w, h = die
    length = w - 2 * edge
    step = band / 3
    bottom = [(band, 0, length - band, band)]
    for i in range(3):
        for j in range(3):
            if i + j < 2:
                continue  # cut the outer corner on a three-step staircase
            bottom.append((i * step, j * step, (i + 1) * step, (j + 1) * step))
            bottom.append((length - (i + 1) * step, j * step, length - i * step, (j + 1) * step))
    side = [(0, 0, band, h - 2 * (edge + band))]
    macros = [
        ("RD_SEALRING_H", (length, band), bottom),
        ("RD_SEALRING_V", (band, side[0][3]), side),
    ]
    out = ["VERSION 5.8 ;", 'BUSBITCHARS "[]" ;', 'DIVIDERCHAR "/" ;', ""]
    for name, size, boxes in macros:
        out += [
            f"MACRO {name}",
            "  CLASS COVER ;",
            f"  FOREIGN {name} 0 0 ;",
            "  ORIGIN 0 0 ;",
            f"  SIZE {q(size[0])} BY {q(size[1])} ;",
            "  SYMMETRY X Y ;",
            "  OBS",
        ]
        for layer in METALS:
            out.append(f"    LAYER {layer} ;")
            out += [f"      RECT {' '.join(q(v) for v in box)} ;" for box in boxes]
        out += ["  END", f"END {name}", ""]
    out += ["END LIBRARY", ""]
    write_if_changed(path, "\n".join(out).encode())


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--logo", type=Path, required=True)
    parser.add_argument("--width-px", type=int, default=120)
    parser.add_argument("--name", default="RD_SILICON_ART")
    parser.add_argument("--lef", type=Path, required=True)
    parser.add_argument("--gds", type=Path, required=True)
    parser.add_argument("--die", nargs=2, type=float, metavar=("W", "H"))
    parser.add_argument("--seal-lef", type=Path)
    parser.add_argument("--preview", type=Path, help="optional PGM preview of the pixel grid")
    args = parser.parse_args()

    grid = compose(svg_contours(args.logo), args.width_px)
    boxes = rectangles(grid)
    check_rules(boxes)
    size = (len(grid[0]) * PIXEL, len(grid) * PIXEL)
    args.lef.parent.mkdir(parents=True, exist_ok=True)
    write_lef(args.lef, args.name, size, {ART_LAYER: boxes})
    write_gds(args.gds, args.name, size, boxes)
    if args.preview:
        pixels = "\n".join(" ".join("0" if v else "1" for v in row) for row in grid)
        args.preview.write_text(f"P2\n{len(grid[0])} {len(grid)}\n1\n{pixels}\n")
    if args.seal_lef:
        if not args.die:
            parser.error("--seal-lef needs --die")
        seal_ring(args.seal_lef, args.die)
    print(f"{args.name}: {q(size[0])} x {q(size[1])} um, {len(boxes)} {ART_LAYER} rectangles")


if __name__ == "__main__":
    main()
