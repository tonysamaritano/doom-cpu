"""Add isolated metal10 signature fill to a routed Nangate45 viewer bundle."""

import argparse
from pathlib import Path
import re
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZIP_DEFLATED

import klayout.db as db

from silicon_art import PIXEL, rectangles, signature_grid


def artwork(path, units, die):
    """Form the stepped metal silhouette within a regular fill field."""
    # Use the same grid and corner-joining rules as the chip plaques.
    grid = signature_grid(path)
    pitch = 3 * units
    width = units
    x0 = die.right - 88 * units
    y0 = die.top + 4 * units
    if x0 < die.left + 4 * units:
        raise ValueError("Die is too narrow for the signature")
    lettering = db.Region()
    for left, bottom, right, top in rectangles(grid):
        lettering.insert(
            db.Box(
                x0 + round(left * units),
                y0 + round(bottom * units),
                x0 + round(right * units),
                y0 + round(top * units),
            )
        )
    field = db.Region()
    for y in range(y0, y0 + round(len(grid) * PIXEL * units), pitch):
        for x in range(die.left + 3 * units, die.right - 3 * units, pitch):
            field.insert(db.Box(x, y, x + width, y + width))
    return (lettering + field.not_interacting(lettering.sized(2 * units))).merged()


def read_metal(path, lefs, units, keepout=None):
    layout = db.Layout()
    options = db.LoadLayoutOptions()
    cfg = options.lefdef_config
    cfg.dbu = 1 / units
    cfg.lef_files = [str(p) for p in lefs]
    options.lefdef_config = cfg
    layout.read(str(path), options)
    metal = db.Region()
    for layer in layout.layer_indexes():
        top = layout.top_cell()
        if keepout is not None and not top.begin_shapes_rec_overlapping(layer, keepout).at_end():
            raise ValueError(f"Existing geometry on {layout.get_info(layer)} in the artwork strip")
        if layout.get_info(layer).name.split(".")[0] == "metal10":
            metal += db.Region(layout.top_cell().begin_shapes_rec(layer))
    return metal.merged()


def sign(bundle, output, svg):
    output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=output) as tmp, ZipFile(bundle) as src:
        work = Path(tmp)
        lefs = []
        for name in src.namelist():
            if name.endswith(".lef"):
                p = work / Path(name).name
                p.write_bytes(src.read(name))
                lefs.append(p)
        (name,) = [n for n in src.namelist() if n.endswith(".def")]
        path = work / Path(name).name
        original = src.read(name).decode()
        path.write_text(original)
        units = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", original)[1])
        if units % 1000 or re.search(r"^FILLS ", original, re.M):
            raise ValueError("Expected a whole-nm DEF grid and an unsigned layout")
        factor = units // 1000
        bounds = re.search(r"DIEAREA \( (\d+) (\d+) \) \( (\d+) (\d+) \)", original)
        die = db.Box(*(int(v) for v in bounds.groups()))
        shapes = artwork(svg, units, die)
        gap = 3 * units
        new_top = shapes.bbox().top + gap
        extended = f"DIEAREA ( {die.left} {die.bottom} ) ( {die.right} {new_top} )"
        existing = read_metal(path, lefs, units, shapes.bbox().enlarged(1600 * factor))
        if shapes.bbox().bottom < die.top + gap:
            raise ValueError("Artwork overlaps the original die keepout")
        if not (existing & shapes.sized(1600 * factor)).is_empty():
            raise ValueError("Signature conflicts with existing top metal")
        if (
            not shapes.width_check(800 * factor).is_empty()
            or not shapes.space_check(1500 * factor).is_empty()
        ):
            raise ValueError("Signature failed Nangate45 metal10 width/spacing checks")
        fills = []
        for shape in shapes.decompose_trapezoids().each():
            b = shape.bbox()
            if not shape.polygon.is_box():
                raise ValueError("Artwork did not decompose into rectangles")
            fills.append(f"- LAYER metal10 RECT ( {b.left} {b.bottom} ) ( {b.right} {b.top} ) ;")
        section = f"FILLS {len(fills)} ;\n" + "\n".join(fills) + "\nEND FILLS\n"
        before, end, after = original.rpartition("END DESIGN")
        if not end or after.strip():
            raise ValueError("Incomplete routed DEF")
        path.write_text(before.replace(bounds[0], extended, 1) + section + end + after)
        exported = read_metal(path, lefs, units)
        if not ((exported ^ existing) ^ shapes).is_empty():
            raise ValueError("Reread DEF differs from expected top metal")
        # FreePDK45.lyt maps metal10 to GDS drawing layer 29/0.
        gds = db.Layout()
        gds.dbu = 1 / units
        cell = gds.create_cell("DOOM_WORDMARK")
        cell.shapes(gds.layer(29, 0)).insert(exported - existing)
        mask = work / "signature.gds"
        gds.write(str(mask))
        check = db.Layout()
        check.read(str(mask))
        if (
            check.dbu != gds.dbu
            or not (
                db.Region(check.top_cell().begin_shapes_rec(check.layer(29, 0))) ^ shapes
            ).is_empty()
        ):
            raise ValueError("Reread GDS differs from signed DEF")
        archive = work / "signed-viewer.zip"
        with ZipFile(archive, "w", ZIP_DEFLATED) as out:
            out.write(path, name)
            for lef in lefs:
                out.write(lef, lef.name)
        for p in (path, mask, archive):
            p.replace(output / p.name)
        print(f"{svg.name}: verified {len(fills)} metal10 rectangles in DEF and GDS layer 29/0")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("svg", type=Path)
    args = parser.parse_args()
    sign(args.bundle, args.output, args.svg)
