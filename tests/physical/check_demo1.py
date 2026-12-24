"""Exercise both DEMO1 protocols with a byte stream in place of UART B."""

from contextlib import redirect_stdout
import hashlib
from io import StringIO
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

from check_game import Port

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/arty"))
import demo1
import pixels


class DemoTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(directory.cleanup)
        self.reference = Path(directory.name)
        self.out = self.reference / "hardware"
        self.image = self.reference / "guest.bin"
        self.image.write_bytes(b"abc")
        self.ready = b"BOOT\n<.V" + bytes.fromhex("2c6f7f80") + b"+DEMO1\n"
        self.frames = {i: bytes([i & 255]) * 64000 for i in (1, 40, 5026)}
        self.hashes = bytearray(5026 * 4)
        for i, frame in self.frames.items():
            (self.reference / f"frame-{i}.idx").write_bytes(frame)
            struct.pack_into("<I", self.hashes, (i - 1) * 4, pixels.digest(frame))
        (self.reference / "hashes.bin").write_bytes(self.hashes)

    def stream(self, frames, timed):
        data = bytearray(self.ready)
        for i in range(1, frames + 1):
            data.extend(struct.pack("<cH", b"F", i))
            if not timed:
                data.extend(self.hashes[(i - 1) * 4 : i * 4])
                if i in (1, 40):
                    data.extend(self.frames[i])
        return bytes(data) + b"DONE\n" + self.frames[frames] + b"DONE\n"

    def run_host(self, data, *, frames=40, timed=False, **lcd):
        self.port = Port(data)
        with (
            patch.object(demo1.time, "sleep"),
            patch.object(demo1.time, "monotonic", side_effect=[1, 101, 103, 106]),
            redirect_stdout(StringIO()),
        ):
            try:
                return demo1.run(
                    self.port,
                    self.image,
                    self.reference,
                    self.out,
                    timed=timed,
                    frames=frames,
                    **lcd,
                )
            finally:
                self.assertEqual(self.port.timeout, 1)

    def test_lcd_playback(self):
        for rate, speed in enumerate(("slow", "medium", "fast")):
            for window, mode in enumerate(("classic", "native", "small", "crop")):
                with self.subTest(mode=mode, speed=speed):
                    timed = window % 2 == 1
                    report = self.run_host(
                        self.stream(40, timed), timed=timed, lcd_mode=mode, lcd_speed=speed
                    )
                    request = struct.pack("<BcH", 4 * rate + window, b"T" if timed else b"V", 40)
                    self.assertEqual(self.port.sent[4], request)
                    self.assertEqual((report["lcd_mode"], report["lcd_speed"]), (mode, speed))
                    path = self.out / f"{mode}-{speed}" / ("timed-40" if timed else "verify-40")
                    self.assertEqual(report, json.loads((path / "receipt.json").read_text()))
        self.assertEqual(len(list(self.out.rglob("receipt.json"))), 12)
        with self.assertRaisesRegex(ValueError, "LCD mode and speed"):
            self.run_host(b"", lcd_mode="invalid", lcd_speed="fast")
        self.assertFalse(self.port.sent)

    def test_hardware_history_survives_failed_upload(self):
        out = self.out / "verify-40"
        for bit in ("1" * 64, "2" * 64):
            report = self.run_host(self.stream(40, False), hardware={"bit_sha256": bit})
            self.assertEqual(report["bit_sha256"], bit)
            self.assertEqual(report["image_sha256"], hashlib.sha256(b"abc").hexdigest())
        good = (out / "latest").resolve(strict=True)
        with self.assertRaisesRegex(RuntimeError, "Guest"):
            self.run_host(self.ready[:-6] + b"FAIL\n", hardware={"bit_sha256": "3" * 64})
        self.assertEqual((out / "latest").resolve(strict=True), good)
        self.assertEqual(len(list(out.glob("runs/*/result.json"))), 2)
        (failure,) = out.glob("runs/*/failure.json")
        self.assertEqual(json.loads(failure.read_text())["bit_sha256"], "3" * 64)

    def test_verified_and_timed(self):
        for count in (40, 5026):
            for timed in (False, True):
                with self.subTest(count=count, timed=timed):
                    report = self.run_host(self.stream(count, timed), frames=count, timed=timed)
                    mode = "timed" if timed else "verify"
                    path = self.out / (mode if count == 5026 else f"{mode}-40")
                    self.assertEqual(report, json.loads((path / "receipt.json").read_text()))
                    self.assertEqual(report["frames"], count)
                    self.assertNotIn("lcd_mode", report)
                    self.assertNotIn("lcd_speed", report)
                    self.assertEqual(report["load_and_verify_s"], 100)
                    self.assertEqual(report["verified_digests"], 0 if timed else count)
                    self.assertEqual((path / "frame.idx").read_bytes(), self.frames[count])
                    self.assertEqual(
                        report["frame_sha256"], hashlib.sha256(self.frames[count]).hexdigest()
                    )
                    self.assertEqual(self.port.sent[3], b"G")
                    self.assertEqual(
                        self.port.sent[4], (b"T" if timed else b"V") + count.to_bytes(2, "little")
                    )
                    self.assertEqual(self.port.sent[-2:], [b"r", b"?"])
                    self.assertEqual(self.port.stream.read(), b"")
                    if timed:
                        self.assertEqual(report["measured_intervals"], count - 1)
                        self.assertEqual(report["fps"], (count - 1) / 3)
                        self.assertEqual(report["raw_frames"], [count])
                        self.assertEqual(self.port.sent[5:-2], [])
                    else:
                        self.assertNotIn("fps", report)
                        self.assertEqual(report["raw_frames"], sorted({1, 40, count}))
                        self.assertEqual(
                            report["digests_sha256"],
                            hashlib.sha256(self.hashes[: count * 4]).hexdigest(),
                        )
                        self.assertEqual(
                            self.port.sent[5:-2],
                            [b"r"] + [b"."] * 39 + [b"r"] + [b"."] * (count - 39),
                        )

    def test_mismatch_stops_before_ack_and_dumps_failing_frame(self):
        data = self.ready + b"F\x01\x00" + self.hashes[:4] + self.frames[1]
        actual = bytes(64000)
        with self.assertRaisesRegex(RuntimeError, "Frame 2 mismatch"):
            self.run_host(data + b"F\x02\x00oops" + actual)
        self.assertEqual(self.port.sent[5:], [b"r", b".", b"r"])
        self.assertEqual((self.out / "verify-40/mismatch-2.idx").read_bytes(), actual)
        self.assertFalse((self.out / "verify-40/receipt.json").exists())

    def test_raw_mismatches(self):
        with self.assertRaisesRegex(RuntimeError, r"Frame 1 mismatch.*319, 199"):
            self.run_host(self.ready + b"F\x01\x00" + self.hashes[:4] + self.frames[1][:-1] + b"?")
        self.assertEqual(self.port.sent[5:], [b"r"])
        with self.assertRaisesRegex(RuntimeError, r"Frame 40 mismatch.*319, 199"):
            self.run_host(self.stream(40, True)[:-6] + b"?DONE\n", timed=True)
        self.assertFalse(list(self.out.rglob("receipt.json")))

    def test_bad_stream(self):
        complete = self.stream(40, False)
        for data, error in [
            (self.ready[:-6] + b"FAIL\n", "Guest"),
            (self.ready + b"F\x02\x00", "Frame 1"),
            (self.ready + b"F\x01", "Frame 1"),
            (self.ready + b"F\x01\x00bad", "Frame 1 digest"),
            (complete[:-64010] + b"FAIL\n", "Playback completion"),
            (complete[:-6], "Frame 40 readback"),
            (complete[:-5] + b"!DONE\n", "End of framebuffer"),
        ]:
            with self.subTest(error=error):
                with self.assertRaisesRegex(RuntimeError, error):
                    self.run_host(data)
                self.assertFalse(self.out.exists())

    def test_invalid_inputs_do_not_start(self):
        with self.assertRaisesRegex(ValueError, "supports"):
            self.run_host(b"", frames=41)
        self.assertFalse(self.port.sent)
        (self.reference / "frame-40.idx").write_bytes(bytes(64000))
        with self.assertRaisesRegex(ValueError, "frame 40"):
            self.run_host(b"")
        self.assertFalse(self.port.sent)
        (self.reference / "hashes.bin").write_bytes(self.hashes[:-1])
        with self.assertRaisesRegex(ValueError, "native DEMO1"):
            self.run_host(b"")
        self.assertFalse(self.port.sent)


if __name__ == "__main__":
    unittest.main()
