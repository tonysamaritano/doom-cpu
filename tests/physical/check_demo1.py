"""Exercise both DEMO1 protocols with a byte stream in place of UART B."""

from contextlib import redirect_stdout
import hashlib
from io import StringIO
from itertools import accumulate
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
        native = {
            p.name: hashlib.sha256(p.read_bytes()).hexdigest()
            for p in self.reference.glob("*")
            if p.is_file()
        }
        fixture = patch.dict(demo1.PINS, {"native": native})
        fixture.start()
        self.addCleanup(fixture.stop)

    def stream(self, frames, timed, clocks=b""):
        data = bytearray(self.ready)
        for i in range(1, frames + 1):
            data.extend(struct.pack("<cH", b"F", i))
            if not timed:
                data.extend(self.hashes[(i - 1) * 4 : i * 4])
                if i in (1, 40):
                    data.extend(self.frames[i])
        return bytes(data) + b"DONE\n" + clocks + self.frames[frames] + b"DONE\n"

    def run_host(self, data, *, frames=40, timed=False, elapsed=3, **options):
        self.port = Port(data)
        with (
            patch.object(demo1.time, "sleep"),
            patch.object(demo1.time, "monotonic", side_effect=[1, 101, 103, 103 + elapsed]),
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
                    **options,
                )
            finally:
                self.assertEqual(self.port.timeout, 1)

    def test_lcd_playback(self):
        for rate, speed in enumerate(("slow", "medium", "fast")):
            for window, mode in enumerate(("classic", "native", "small", "crop")):
                with self.subTest(mode=mode, speed=speed):
                    timed = window % 2 == 1
                    report = self.run_host(
                        self.stream(40, timed),
                        timed=timed,
                        lcd_mode=mode,
                        lcd_speed=speed,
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

    def test_standalone_play(self):
        with (
            patch.object(demo1.time, "sleep"),
            patch.object(demo1.results, "Run") as receipt,
            redirect_stdout(StringIO()) as log,
        ):
            for window, mode in enumerate(("classic", "native", "small", "crop")):
                with self.subTest(mode=mode):
                    port = Port(self.ready + b"PLAY\n")
                    demo1.play(port, self.image, mode)
                    self.assertEqual(port.sent[2:], [b"abc\0", b"G", bytes([8 | window]) + b"P"])
                    self.assertEqual(port.stream.read(), b"")
                    self.assertEqual(port.timeout, 1)
            receipt.assert_not_called()
        self.assertIn("BTN0", log.getvalue())

    def test_standalone_play_requires_verified_upload_and_ack(self):
        for stream, stage, last in [
            (b"BOOT\n<.V" + bytes(4), "DDR digest", b"abc\0"),
            (self.ready[:-6] + b"FAIL\n", "Guest", b"G"),
            (self.ready + b"DONE\n", "Playback start", b"\x08P"),
            (self.ready + b"PLAY", "Playback start", b"\x08P"),
        ]:
            port = Port(stream)
            with (
                self.subTest(stage=stage, stream=stream),
                patch.object(demo1.time, "sleep"),
                redirect_stdout(StringIO()),
                self.assertRaisesRegex(RuntimeError, stage),
            ):
                demo1.play(port, self.image, "classic")
            self.assertEqual(port.sent[-1], last)
            self.assertEqual(port.timeout, 1)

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
                    self.assertNotIn("frame_clocks", report)
                    self.assertNotIn("lcd_mode", report)
                    self.assertNotIn("lcd_speed", report)
                    self.assertEqual(report["load_and_verify_s"], 100)
                    self.assertEqual(report["verified_digests"], 0 if timed else count)
                    self.assertEqual((path / "frame.idx").read_bytes(), self.frames[count])
                    self.assertEqual(
                        report["frame_sha256"],
                        hashlib.sha256(self.frames[count]).hexdigest(),
                    )
                    self.assertEqual(self.port.sent[3], b"G")
                    self.assertEqual(
                        self.port.sent[4],
                        (b"T" if timed else b"V") + count.to_bytes(2, "little"),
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

    def test_timed_frame_clocks(self):
        # At 65 MHz, 1,857,142 ticks are on time and one more tick is late.
        for count, intervals, worst, late in [
            (40, [1_300_000] * 37 + [1_857_142, 1_857_143], 40, 1),
            (
                5026,
                [2_600_000]
                + [1_000_000] * 4773
                + [1_857_142] * 201
                + [1_857_143] * 49
                + [2_600_000],
                2,
                51,
            ),
        ]:
            with self.subTest(frames=count):
                # The first interval crosses zero. The full sum also exceeds 32 bits.
                samples = accumulate(intervals, initial=0xFFFFFF00)
                raw = struct.pack(f"<{count}I", *(v & 0xFFFFFFFF for v in samples))
                response = b"CLK" + struct.pack("<H", count) + raw
                host_duration = sum(intervals) / 65_000_000 + 0.002
                report = self.run_host(
                    self.stream(count, True, response * 2),
                    frames=count,
                    timed=True,
                    frame_clocks=True,
                    elapsed=host_duration,
                )
                self.assertEqual(
                    self.port.sent[4:],
                    [struct.pack("<cH", b"T", count), b"t", b"t", b"r", b"?"],
                )
                self.assertEqual(self.port.stream.read(), b"")
                path = self.out / ("timed-40" if count == 40 else "timed")
                self.assertEqual((path / "frame_clocks.bin").read_bytes(), raw)
                self.assertEqual((path / "frame.idx").read_bytes(), self.frames[count])
                self.assertEqual(report, json.loads((path / "receipt.json").read_text()))
                self.assertAlmostEqual(report["fps"], (count - 1) / host_duration)
                metrics = report["frame_clocks"]
                self.assertEqual(metrics["sha256"], hashlib.sha256(raw).hexdigest())
                self.assertEqual(metrics["cpu_hz"], 65_000_000)
                self.assertEqual(metrics["total_clocks"], sum(intervals))
                self.assertAlmostEqual(metrics["fps"], 65_000_000 * (count - 1) / sum(intervals))
                self.assertAlmostEqual(metrics["mean_ms"], sum(intervals) / (count - 1) / 65000)
                self.assertAlmostEqual(metrics["p95_ms"], 1_857_142 / 65000)
                self.assertAlmostEqual(metrics["p99_ms"], 1_857_143 / 65000)
                self.assertEqual(metrics["worst_frame"], worst)
                self.assertAlmostEqual(metrics["worst_ms"], max(intervals) / 65000)
                self.assertEqual(metrics["late_frames"], late)

    def test_identical_counter_reads_must_also_match_host(self):
        def measure(total):
            samples = struct.pack("<40I", *(i * total // 39 for i in range(40)))
            reply = b"CLK" + struct.pack("<H", 40) + samples
            return self.run_host(
                self.stream(40, True, reply * 2), timed=True, frame_clocks=True, elapsed=0.8
            )

        measure(53_819_999)
        latest = self.out / "timed-40/latest"
        previous = latest.resolve(strict=True)
        for total in (54_600, 26_000_000, 104_000_000, 53_820_001):
            with self.subTest(total=total), self.assertRaisesRegex(RuntimeError, "host measured"):
                measure(total)
            self.assertEqual(latest.resolve(strict=True), previous)

    def test_bad_frame_clocks(self):
        prefix = self.stream(40, True)[:-64005]
        header = b"CLK\x28\x00"
        samples = struct.pack("<40I", *(i * 650_000 for i in range(40)))
        for reply, error in [
            (b"ERR\x28\x00", "clock header"),
            (b"CLK\x28", "clock header"),
            (b"CLK\x00\x28" + samples, "clock header"),
            (header + samples[:-1], "clock samples"),
            (header + samples[:4] + samples[:-4], "frame 2 interval"),
            (
                header + samples[:4] + struct.pack("<I", 1) + samples[8:],
                "frame 2 interval",
            ),
            (header + samples[:-4] + bytes(4), "frame 40 interval"),
        ]:
            with self.subTest(error=error):
                with self.assertRaisesRegex(RuntimeError, error):
                    self.run_host(prefix + reply, timed=True, frame_clocks=True)
                self.assertEqual(self.port.sent[5:], [b"t"])
        changed = bytearray(samples)
        changed[6] ^= 1
        with self.assertRaisesRegex(RuntimeError, "clock readbacks differ"):
            self.run_host(
                prefix + header + samples + header + changed,
                timed=True,
                frame_clocks=True,
            )
        self.assertEqual(self.port.sent[5:], [b"t", b"t"])
        with self.assertRaisesRegex(RuntimeError, "Frame 40 mismatch"):
            self.run_host(
                self.stream(40, True, (header + samples) * 2 + b"!"),
                timed=True,
                frame_clocks=True,
            )
        with self.assertRaisesRegex(RuntimeError, "Playback completion"):
            self.run_host(prefix[:-5] + b"FAIL\n", timed=True, frame_clocks=True)
        self.assertEqual(self.port.sent[5:], [])
        with self.assertRaisesRegex(RuntimeError, "Nonpositive"):
            self.run_host(prefix, timed=True, frame_clocks=True, elapsed=0)
        self.assertEqual(self.port.sent[5:], [])
        self.assertFalse(list(self.out.rglob("receipt.json")))

    def test_frame_clocks_require_timed_headless_playback(self):
        for args in [{}, {"timed": True, "lcd_mode": "classic", "lcd_speed": "fast"}]:
            with self.assertRaisesRegex(ValueError, "timed headless"):
                self.run_host(b"", frame_clocks=True, **args)
            self.assertFalse(self.port.sent)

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

    def test_changed_noncheckpoint_fails_before_uart(self):
        self.hashes[60 * 4] ^= 1
        (self.reference / "hashes.bin").write_bytes(self.hashes)
        with self.assertRaisesRegex(ValueError, "digest stream"):
            self.run_host(b"", frames=5026)
        self.assertFalse(self.port.sent)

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
