"""Verify the Arty analog-only frame edits with a minimal package database."""

import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "cmake/platforms/arty-a7"))
from xadc_pads import configure

ADC = "MONITOR_BOT_X46Y131.XADC."
FEATURES = {ADC + x for x in ("IN_USE", "INIT_41[14]", "INIT_49[1]", "INIT_49[2]")}


class Pads(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.pins = self.root / "xc7a100tcsg324-1/package_pins.csv"
        self.grid = self.root / "xc7a100t/tilegrid.json"
        self.pins.parent.mkdir()
        self.grid.parent.mkdir()
        pins = ["pin,tile,pin_function"]
        tiles = {}
        for p, n, channel, y, offset in (
            ("C12", "B12", 1, 143, 87),
            ("F13", "F14", 9, 139, 79),
            ("B16", "B17", 2, 135, 71),
            ("A15", "A16", 10, 133, 67),
        ):
            tile = f"LIOB33_X0Y{y}"
            pins.extend(
                [f"{p},{tile},IO_AD{channel}P_15", f"{n},{tile},IO_AD{channel}N_15"]
            )
            region = dict(baseaddr="0x00000000", frames=42, words=4, offset=offset)
            tiles[tile] = {"bits": {"CLB_IO_CLK": region}}
        self.grid.write_text(json.dumps(tiles))
        self.pins.write_text("\n".join(pins) + "\n")

    def blank(self):
        return {i: [i] + [0] * 100 for i in range(42)}

    def test_only_input_pairs_change(self):
        frames, expected = self.blank(), self.blank()
        for i in (67, 71, 79, 87):
            expected[38][i : i + 4] = [0x4104, 0, 0x41000000, 0x400000]
            expected[39][i : i + 4] = [0x200, 0x82, 0, 0x20820000]
        configure(self.root, FEATURES, frames)
        self.assertEqual(frames, expected)

    def test_feature_conflicts(self):
        for reason, features in (
            ("simultaneous sampling", FEATURES | {ADC + "INIT_41[12]"}),
            ("simultaneous VAUX", FEATURES - {ADC + "INIT_49[2]"}),
            ("simultaneous VAUX", FEATURES - {ADC + "IN_USE"}),
            ("Digital pin conflict", FEATURES | {"LIOB33_X0Y133.IOB_Y0.PULLTYPE.NONE"}),
        ):
            with (
                self.subTest(reason=reason),
                self.assertRaisesRegex(ValueError, reason),
            ):
                configure(self.root, features, self.blank())

    def test_wrong_package(self):
        pins = self.pins.read_text()
        for old, new in (("AD1P", "AD1N"), ("X0Y143", "X0Y139")):
            self.pins.write_text(pins.replace(old, new))
            with (
                self.subTest(old=old),
                self.assertRaisesRegex(ValueError, "pin function"),
            ):
                configure(self.root, FEATURES, self.blank())

    def test_unexpected_geometry(self):
        self.grid.write_text(self.grid.read_text().replace('"words": 4', '"words": 5'))
        with self.assertRaisesRegex(ValueError, "geometry"):
            configure(self.root, FEATURES, self.blank())

    def test_occupied_or_short_frame(self):
        for row in ([0] * 100, [0] * 67 + [1] + [0] * 33):
            with (
                self.subTest(size=len(row)),
                self.assertRaisesRegex(ValueError, "IOB frame"),
            ):
                configure(self.root, FEATURES, {**self.blank(), 39: row})


if __name__ == "__main__":
    unittest.main()
