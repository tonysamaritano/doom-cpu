"""Test the Arty pixel benchmark UART and time calculations without hardware."""

from contextlib import redirect_stdout
import hashlib
from io import StringIO
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, call, patch


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/arty"))
import pixels


class PixelTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(directory.cleanup)
        target = Path(directory.name)
        (target / "arty-a7-100t-pixels.bit").write_bytes(b"bitstream")
        (target / "route.json").write_text('{"fmax":{"clk":{"constraint":65.0026}}}')
        self.path = target / "benchmark/receipt.json"
        self.port = Mock(timeout=1, in_waiting=0)
        self.port.name = "fixture"
        self.log = StringIO()
        self.target = target

    def exercise(self, replies, intervals):
        self.port.read.side_effect = replies
        timestamps = [
            ns for i, elapsed in enumerate(intervals) for ns in (i * 10**10, i * 10**10 + elapsed)
        ]
        with (
            patch.object(pixels, "TARGET", self.target),
            patch.object(pixels.time, "sleep"),
            patch.object(pixels.time, "perf_counter_ns", side_effect=timestamps),
            redirect_stdout(self.log),
        ):
            pixels.run(self.port)

    def test_patterns(self):
        for mode, first, last in [
            ("W", 0x9233CFC5, 0xECFB8D45),
            ("S", 0xAA1D4B73, 0xCE865D21),
            ("B", 0xC8CB89C5, 0xE0952845),
            ("C", 0xAA1D4B73, 0xCE865D21),
        ]:
            for frame, expected in [(0, first), (16383 if mode == "W" else 511, last)]:
                data = pixels.reference(mode, frame)
                self.assertEqual(len(data), 64000)
                self.assertEqual(pixels.digest(data), expected)
        self.assertEqual(pixels.reference("S", 511)[:8], bytes([0, 0, 0, 68, 159, 250, 85, 176]))

    def test_report(self):
        replies = [b"PIX1\n"]
        for mode in "WSBC":
            passes = 16384 if mode == "W" else 512
            image = pixels.reference(mode, passes - 1)
            replies.extend(
                [
                    mode.encode(),
                    b".",
                    passes.to_bytes(2, "little"),
                    pixels.digest(image).to_bytes(4, "little"),
                ]
                * 3
            )
            replies.append(image)
        self.exercise(
            replies, [6144000000, 4096000000, 5120000000] + [1536000000, 512000000, 1024000000] * 3
        )
        self.assertEqual(self.port.timeout, 1)
        commands = [call(bytes([c])) for c in b"?WWWrSSSrBBBrCCCr"]
        self.assertEqual(self.port.write.call_args_list, commands)
        data = json.loads(self.path.read_text())
        self.assertEqual(data["bit_sha256"], hashlib.sha256(b"bitstream").hexdigest())
        self.assertEqual(data["clock_constraint_mhz"], 65.0026)
        packed = data["modes"]["W"]
        self.assertEqual(packed["frames_per_trial"], 16384)
        self.assertEqual(packed["median_ms_per_frame"], 0.3125)
        self.assertEqual(packed["MPix_s"], 204.8)
        for mode in "SBC":
            result = data["modes"][mode]
            self.assertEqual(result["frames_per_trial"], 512)
            self.assertEqual(result["median_ms_per_frame"], 2)
            self.assertEqual(result["min_ms_per_frame"], 1)
            self.assertEqual(result["max_ms_per_frame"], 3)
            self.assertEqual(result["MPix_s"], 32)
            self.assertEqual(result["passes_s"], 500)
            self.assertEqual(result["percent_35_hz"], 7)
            self.assertEqual(result["percent_60_hz"], 12)
        for mode in "WSBC":
            result = data["modes"][mode]
            frame = (self.path.parent / f"{mode}.bin").read_bytes()
            self.assertEqual(frame, pixels.reference(mode, result["frames_per_trial"] - 1))
            self.assertEqual(hashlib.sha256(frame).hexdigest(), result["frame_sha256"])

    def test_failures_do_not_publish(self):
        banner = [b"PIX1\n"]
        good = [b"W", b".", b"\x00\x40", bytes.fromhex("458dfbec")]
        last = pixels.reference("W", 16383)
        for replies, message in [
            ([b"OK\n"], "PIX1"),
            (banner + [b"B"], "Expected"),
            (banner + [b"W", b""], "Expected"),
            (banner + [b"W", b".", b"\x00\x01", good[-1]], "Expected"),
            (banner + good * 2 + [*good[:-1], b"bad!"], "Expected"),
            (banner + good * 3 + [last[:-1]], "64000"),
            (banner + good * 3 + [last[:-1] + b"x"], "319, 199"),
        ]:
            with self.subTest(message=message):
                with self.assertRaisesRegex(RuntimeError, message):
                    self.exercise(replies, [5500000000] * 3)
                self.assertEqual(self.port.timeout, 1)
                self.assertFalse(self.path.exists())
                self.assertNotIn("MPix/s", self.log.getvalue())
        with self.assertRaisesRegex(RuntimeError, "Implausible"):
            self.exercise(banner + good, [1])


if __name__ == "__main__":
    unittest.main()
