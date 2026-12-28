"""Exercise the loader and guest UART protocol without touching a board."""

from contextlib import redirect_stdout
import hashlib
from io import BytesIO, StringIO
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/arty"))
import game
import nuttx


class Port:
    name = "test"
    baudrate = 500000
    timeout = 1

    def __init__(self, replies):
        self.stream = BytesIO(replies)
        self.sent = []

    def reset_input_buffer(self):
        self.stream.seek(0)

    def read(self, count):
        return self.stream.read(count)

    def read_until(self, marker, size):
        data, end, rest = self.read(size).partition(marker)
        self.stream.seek(-len(rest), 1)
        return data + end

    def write(self, command):
        self.sent.append(bytes(command))
        return len(command)


class LoaderTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(directory.cleanup)
        self.out = Path(directory.name) / "capture"
        self.image = self.out.with_name("image.bin")
        self.image.write_bytes(b"abc")
        self.expected = self.out.with_name("native.idx")
        self.frame = bytes(range(256)) * 250
        self.expected.write_bytes(self.frame)
        self.metrics = struct.pack("<8I", 2000, 1000, 1100, 65, 240, 900, 50, 175)
        self.start = b"BOOT\n<.V" + bytes.fromhex("2c6f7f80") + b"+"
        self.ready = self.start + b"E1M1\n"
        self.full = self.ready + self.metrics + self.frame + b"E1M1\n"

    def run_host(self, replies, smoke=False, bars=False):
        self.port = Port(replies)
        with patch.object(game.time, "sleep"), redirect_stdout(StringIO()):
            return game.run(
                self.port, self.image, None if smoke or bars else self.expected, self.out, bars=bars
            )

    def test_nuttx(self):
        prompt = b"nsh> \x1b[K"
        shell = prompt.join(
            (
                b"\r\nNuttShell (NSH) NuttX-1.2.3\r\n",
                b"uname -srm\r\nNuttX 1.2.3 rd32i\r\n",
                b"usleep 100000\r\n",
                b"echo $?\r\n0\r\n",
                b"",
            )
        )
        startup = b"doom\r\n adding doom1.wad\r\nST_Init: Init status bar.\r\n"

        def boot(reply, mode="nuttx", wake=2.1):
            transfer = nuttx.prepare(game.Guest(self.image), b"1.2.3", self.out, mode, False)
            self.port = Port(self.start + reply)
            with (
                patch.object(game.time, "sleep"),
                patch.object(game.time, "monotonic", side_effect=[0, 1, 2, wake]),
                redirect_stdout(StringIO()),
            ):
                transfer(self.port, {})
            return json.loads((self.out / "receipt.json").read_text())

        menu = boot(b"TBT 0\r\n", "nuttx-tbt")
        self.assertEqual(menu["checks"], ["launcher_ready"])
        self.assertEqual(menu["panel_visibility"], "unknown")
        self.assertEqual(self.port.sent[-1], b"G")
        with self.assertRaisesRegex(RuntimeError, "TBT"):
            boot(shell, "nuttx-tbt")
        self.assertEqual(
            boot(b"telnetd [4:100]\r\n" + shell, "nuttx-telnet")["mode"], "nuttx-telnet"
        )
        with self.assertRaisesRegex(RuntimeError, "Expected telnetd"):
            boot(b"telnetd failed\r\n" + shell, "nuttx-telnet")
        report = boot(shell)
        self.assertEqual(report["release"], "1.2.3")
        self.assertEqual(report["panel_visibility"], "unknown")
        self.assertEqual(self.port.sent[-3:], [b"uname -srm\r", b"usleep 100000\r", b"echo $?\r"])
        self.assertEqual(self.port.timeout, 1)
        for mode in ("nuttx-stream", "nuttx-stream-tft"):
            self.assertEqual(boot(b"telnetd [4:100]\r\n" + shell + startup, mode)["mode"], mode)
            self.assertEqual(self.port.sent[-1], b"doom\r")
        self.assertEqual(boot(shell + startup, "nuttx-lcd")["mode"], "nuttx-lcd")
        self.assertEqual(self.port.sent[-1], b"doom\r")
        self.assertEqual((self.out / "startup.uart").read_bytes(), startup)
        with self.assertRaisesRegex(RuntimeError, "too early"):
            boot(shell, "nuttx-lcd", 2.001)
        self.assertNotIn(b"doom\r", self.port.sent)
        for invalid in (
            shell.replace(b"rd32i", b"other"),
            shell.replace(b"0\r\n" + prompt, b"1\r\n" + prompt),
            shell[:-1],
            shell + startup.replace(b"doom1.wad", b"other.wad"),
            shell + startup[:-1],
            shell + prompt + startup,
        ):
            with self.subTest(invalid=invalid), self.assertRaises(RuntimeError):
                boot(invalid, "nuttx-lcd")
            self.assertEqual(self.port.timeout, 1)

    def test_lcd_bars(self):
        frame = bytes(
            7 if x < 16 and y < 16 and not (4 <= x < 12 and 4 <= y < 12) else x // 40
            for y in range(200)
            for x in range(320)
        )
        ready = self.start + b"BARS\n" + self.metrics
        with self.assertRaisesRegex(RuntimeError, "Guest"):
            self.run_host(self.start + b"FAIL\n", bars=True)
        with self.assertRaisesRegex(RuntimeError, r"Framebuffer mismatch at \(0, 0\)"):
            self.run_host(ready + b"\0" + frame[1:] + b"BARS\n", bars=True)
        self.assertFalse(self.out.exists())
        report = self.run_host(ready + frame + b"BARS\n", bars=True)
        self.assertEqual((report["lcd_mode"], report["lcd_speed"]), ("classic", "slow"))
        self.assertEqual((self.out / "frame.idx").read_bytes(), frame)
        self.assertEqual(self.port.sent[-3:], [b"m", b"r", b"?"])

    def test_game(self):
        report = self.run_host(self.full)
        self.assertEqual(self.port.timeout, 1)
        self.assertEqual(
            self.port.sent,
            [b"?", b"L" + bytes.fromhex("040000002c6f7f80"), b"abc\0", b"G", b"m", b"r", b"?"],
        )
        self.assertEqual(report, json.loads((self.out / "receipt.json").read_text()))
        self.assertEqual(report["image_bytes"], 3)
        self.assertEqual(report["image_sha256"], hashlib.sha256(b"abc").hexdigest())
        self.assertEqual(report["cpi"], 2)
        self.assertEqual(report["counters"]["i_wait_cycles"], 240)
        self.assertEqual(report["counters"]["d_refills"], 50)
        self.assertEqual(report["frame_sha256"], hashlib.sha256(self.frame).hexdigest())
        self.assertEqual((self.out / "frame.idx").read_bytes(), self.frame)

    def test_calibration_delay(self):
        port = Port(b"")
        with patch.object(port, "read", side_effect=[b"", b"", b"BOOT\n"]):
            game.wait_for_boot(port)
        self.assertEqual(port.sent, [b"?"] * 3)
        with self.assertRaisesRegex(RuntimeError, "Boot ROM"):
            self.run_host(b"")
        self.assertEqual(self.port.sent, [b"?"] * 10)
        with self.assertRaisesRegex(RuntimeError, "Boot ROM"):
            self.run_host(b"BO")
        self.assertEqual(self.port.sent, [b"?"])

    def test_packet_and_partial_tail(self):
        block = bytes(range(256)) * 16
        self.image.write_bytes(block + b"xyz")
        replies = b"BOOT\n<..V" + bytes.fromhex("87750b41") + b"+SMOK\n"
        report = self.run_host(replies + self.metrics + game.smoke_frame() + b"SMOK\n", smoke=True)
        self.assertEqual(
            self.port.sent[1:4], [b"L" + bytes.fromhex("0410000087750b41"), block, b"xyz\0"]
        )
        self.assertEqual(
            report["frame_sha256"],
            "e3d6d2c82856418f5afabfd923621de0f72120e2be75a93dd895bc2377ff65cc",
        )
        with self.assertRaisesRegex(RuntimeError, "block at byte 0"):
            self.run_host(b"BOOT\n<!")
        self.assertEqual(self.port.sent[-1], block)

    def test_invalid_files(self):
        for size in [0, 8 * 1024 * 1024 + 1]:
            with self.image.open("wb") as image:
                image.truncate(size)
            with self.assertRaisesRegex(ValueError, "Image size"):
                self.run_host(b"")
            self.assertEqual(self.port.sent, [])
        self.image.write_bytes(b"abc")
        self.expected.write_bytes(self.frame[:-1])
        with self.assertRaisesRegex(ValueError, "raw reference"):
            self.run_host(b"")
        self.assertEqual(self.port.sent, [])

    def test_unverified_load_never_executes(self):
        for replies, error in [
            (b"SMOK\n", "Boot ROM"),
            (b"BOOT\n!", "header"),
            (b"BOOT\n<!", "block"),
            (b"BOOT\n<.!", "DDR readback"),
            (b"BOOT\n<.V\0", "DDR digest"),
            (b"BOOT\n<.Vbad!", "digest mismatch"),
        ]:
            with self.subTest(error=error):
                with self.assertRaisesRegex(RuntimeError, error):
                    self.run_host(replies)
                self.assertNotIn(b"G", self.port.sent)
                self.assertFalse(self.out.exists())
                self.assertEqual(self.port.timeout, 1)

    def test_faults_do_not_publish(self):
        for replies, error in [
            (self.start[:-1] + b"!", "Execute"),
            (self.start + b"FAIL\n", "Guest"),
            (self.ready + self.metrics[:-1], "Performance counters"),
            (self.ready + bytes(32) + self.frame + b"E1M1\n", "Missing DDR execution"),
            (self.ready + self.metrics + self.frame[:-1], "Framebuffer"),
            (self.ready + self.metrics + self.frame + b"!E1M1\n", "End of framebuffer"),
            (self.ready + self.metrics + self.frame[:-1] + b"!E1M1\n", "319, 199"),
        ]:
            with self.subTest(error=error):
                with self.assertRaisesRegex(RuntimeError, error):
                    self.run_host(replies)
                self.assertFalse(self.out.exists())
                self.assertEqual(self.port.timeout, 1)


if __name__ == "__main__":
    unittest.main()
