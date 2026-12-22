"""Check the chip inputs that need no Docker: pad library, pad order, and art rules."""

import itertools
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

REPO = Path(__file__).resolve().parents[2]
NANGATE45 = REPO / "cmake" / "platforms" / "nangate45"
FLOORPLAN = REPO / "cmake/designs/rd32imd-tp1-chip-floorplan.tcl"
ARTWORK = NANGATE45 / "artwork"


class ChipTests(unittest.TestCase):
    def test_signature_wordmark(self):
        sys.path.insert(0, str(REPO / "tools/layout"))
        self.addCleanup(sys.path.pop, 0)
        import silicon_art as art

        grid = art.signature_grid(REPO / "assets/logos/risc-heavy-v2.svg")
        self.assertAlmostEqual(len(grid[0]) * art.PIXEL, 80)
        boxes = art.rectangles(grid)
        self.assertTrue(boxes)
        art.check_rules(boxes)
        for upper, lower in zip(grid, grid[1:]):
            for x in range(len(upper) - 1):
                # A pair of isolated diagonal pixels violates metal10 spacing.
                self.assertNotIn(
                    (upper[x], upper[x + 1], lower[x], lower[x + 1]),
                    [(True, False, False, True), (False, True, True, False)],
                )

    def test_pad_library_is_generated(self):
        subprocess.run(
            [
                sys.executable,
                "-B",
                str(REPO / "tools/layout/padlib.py"),
                "--check",
                str(NANGATE45 / "io"),
            ],
            check=True,
        )

    def test_every_netlist_pad_has_one_place(self):
        rtl = (REPO / "rtl/chip/risc_doom_chip.v").read_text()
        netlist = set(re.findall(r"chip_pad_(?:input|output)\s+(\w+)\s*\(", rtl))
        floorplan = (
            FLOORPLAN.read_text().split("proc chip_pads", 1)[1].split("proc chip_memory", 1)[0]
        )
        # The supply pads chip_pads declares: two core pairs and one IO pair
        # per side, plus a second IO pair on the north edge.
        supplies = {}
        for side in "senw":
            for pair in "01":
                supplies[f"pad_vdd_{side}{pair}"] = "VDD"
                supplies[f"pad_vss_{side}{pair}"] = "VSS"
            supplies[f"pad_vddio_{side}"] = "VDDIO"
            supplies[f"pad_vssio_{side}"] = "VSSIO"
        supplies.update(pad_vddio_n1="VDDIO", pad_vssio_n1="VSSIO")
        rows = floorplan.split("set rows", 1)[1].split("place_pad_ring", 1)[0]
        placed = []
        for match in re.finditer(r"\[pad_bits (\w+) (\d+) (\d+)\]|\b(pad_\w+)\b", rows):
            port, first, last, name = match.groups()
            if name:
                placed.append(name)
            else:
                first, last = int(first), int(last)
                step = 1 if first <= last else -1
                placed += [f"pad_{port}_{bit}" for bit in range(first, last + step, step)]
        placed = [name for name in placed if name != "pad_bits"]
        self.assertEqual(len(placed), len(set(placed)), "a pad is listed twice")
        self.assertEqual(set(placed), netlist | set(supplies))

    def test_art_meets_metal10_rules(self):
        marks = {}
        plaques = (
            ("rd32i-revision-1.0", "800", "RD32I revision 1.0"),
            ("rd32im-unoptimized", "800", "RD32IM unoptimized"),
            ("rd32imd-unoptimized", "800", "RD32IMD unoptimized"),
            ("rd32imd-optimized", "800", "RD32IMD optimized"),
            ("rd32imd-tp1-revision-1.0", "2600", "RD32IMD-TP1 revision 1.0"),
        )
        for profile, die, label in plaques:
            with self.subTest(profile=profile), tempfile.TemporaryDirectory() as directory:
                work = Path(directory)
                logo = ARTWORK / f"{profile}.svg"
                title = ET.parse(logo).getroot().findtext("{http://www.w3.org/2000/svg}title", "")
                self.assertTrue(title.startswith(f"RISC-DOOM {label} —"))
                subprocess.run(
                    [
                        sys.executable,
                        "-B",
                        str(REPO / "tools/layout/silicon_art.py"),
                        "--logo",
                        str(logo),
                        "--width-px",
                        "184",
                        "--lef",
                        str(work / "art.lef"),
                        "--gds",
                        str(work / "art.gds"),
                        "--die",
                        die,
                        die,
                        "--seal-lef",
                        str(work / "seal.lef"),
                    ],
                    check=True,
                    capture_output=True,
                )
                marks[profile] = self.check_art_metal(work)
        for profile, geometry in marks.items():
            with self.subTest(profile=profile):
                self.assertEqual(marks["rd32i-revision-1.0"], geometry)

    def check_art_metal(self, work):
        lef = (work / "art.lef").read_text()
        size = tuple(map(float, re.search(r"SIZE ([\d.]+) BY ([\d.]+)", lef).groups()))
        boxes = [
            tuple(map(float, m))
            for m in re.findall(r"RECT ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ;", lef)
        ]
        self.assertEqual(size, (307.2, 281.6))
        self.assertIn("LAYER metal10 ;", lef)
        self.assertNotRegex(lef, r"LAYER metal[1-9] ;")
        self.assertGreater(len(boxes), 100)
        self.assertGreater((work / "art.gds").stat().st_size, 1000)
        for x0, y0, x1, y1 in boxes:
            self.assertTrue(0 <= x0 < x1 <= size[0] and 0 <= y0 < y1 <= size[1])
            self.assertGreaterEqual(min(x1 - x0, y1 - y0), 0.8)
            for v in (x0, y0, x1, y1):
                self.assertAlmostEqual(v / 0.005, round(v / 0.005), places=6)
        # Shapes either touch (one polygon) or keep the 1.5 um wide-metal spacing.
        for a, b in itertools.combinations(boxes, 2):
            dx = max(b[0] - a[2], a[0] - b[2], 0)
            dy = max(b[1] - a[3], a[1] - b[3], 0)
            touching = (dx == 0 and dy == 0) and not (
                (a[2] == b[0] or b[2] == a[0]) and (a[3] == b[1] or b[3] == a[1])
            )
            if not touching:
                self.assertGreaterEqual((dx * dx + dy * dy) ** 0.5, 1.5 - 1e-9, (a, b))
        # The label sits below 145 um. The rectangles above it are the
        # common wordmark, including its counters and negative space.
        return {box for box in boxes if box[1] >= 145}


if __name__ == "__main__":
    unittest.main()
