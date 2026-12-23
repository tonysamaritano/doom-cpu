"""Exercise the board contract and packaging failures without FPGA tools."""

import json
from pathlib import Path
import re
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "cmake/flows/xc7"))
sys.path.insert(0, str(ROOT / "tools/arty"))
import bringup
import verify


class ArtyTests(unittest.TestCase):
    def test_usb_selection(self):
        scan = "001 005    0x0403:0x6010 FTDI2232   Digilent     210319TEST Digilent USB Device\n"
        self.assertEqual(bringup.select_board(scan, None), "210319TEST")
        pair = scan + scan.replace("TEST", "TEST2")
        self.assertEqual(bringup.select_board(pair, "210319TEST2"), "210319TEST2")
        for bad in [
            "",
            pair,
            scan.replace("210319", "210292"),
            scan.replace("Digilent", "FTDI"),
        ]:
            with self.assertRaises(RuntimeError):
                bringup.select_board(bad, None)

        def port(device, location="2-1"):
            return SimpleNamespace(
                vid=0x0403,
                pid=0x6010,
                serial_number="210319TEST",
                device=device,
                location=location,
            )

        prefix = "/dev/cu.usbserial-210319TEST"
        for a, b in [
            (port(prefix + "A", None), port(prefix + "B", None)),
            (port(prefix + "0"), port(prefix + "1")),
            (port("/dev/ttyUSB0", "2-1:1.0"), port("/dev/ttyUSB1", "2-1:1.1")),
        ]:
            with self.subTest(device=b.device):
                serial = b.serial_number
                self.assertEqual(bringup.uart_port([a, b], serial, None), b.device)
                self.assertEqual(bringup.uart_port([a, b], serial, b.device), b.device)
                self.assertIsNone(bringup.uart_port([a], serial, None))
                self.assertIsNone(bringup.uart_port([a, b], serial, a.device))
                self.assertIsNone(bringup.uart_port([b], "OTHER", b.device))
        numeric, letter = port(prefix + "1"), port(prefix + "B")
        self.assertIsNone(bringup.uart_port([numeric, letter], numeric.serial_number, None))
        other = port("/dev/ttyUSB1")
        self.assertEqual(
            bringup.uart_port([other, numeric], numeric.serial_number, None),
            numeric.device,
        )

    def test_jtag_chain(self):
        device = "index 0:\n\tidcode 0x3631093\n\tmanufacturer xilinx\n"
        with patch.object(bringup, "loader", return_value=device) as probe:
            self.assertIn("210319TEST", bringup.detect("210319TEST"))
            probe.assert_called_once_with(
                "-b", "arty_a7_100t", "--usb-serial-num", "210319TEST", "--detect"
            )
            for wrong in [
                "",
                device + "index 1:\n",
                device.replace("3631093", "362d093"),
            ]:
                probe.return_value = wrong
                with self.assertRaises(RuntimeError):
                    bringup.detect("210319TEST")

    @patch.object(bringup.time, "sleep")
    def test_uart_identity(self, sleep):
        port = Mock()
        port.name = "fixture"
        port.read.side_effect = lambda n: port.write.call_args.args[0]
        bringup.check_uart(port, "lights")
        with self.assertRaises(RuntimeError):
            bringup.check_uart(port, "cpu")
        for image in ("cpu", "rd32imd"):
            port.read.side_effect = [b"OK\n", b"\x00", b"\xa5", b"\x5a", b"\xff", b"OK\n"]
            bringup.check_uart(port, image)
        port.read.side_effect = [b""]
        with self.assertRaises(RuntimeError):
            bringup.check_uart(port, "cpu")

    @patch.object(bringup.time, "sleep")
    def test_uart_bursts(self, sleep):
        port = Mock(name="fixture")
        port.in_waiting = 0
        data = bytes(range(256))
        port.read.side_effect = lambda n: port.write.call_args.args[0]
        bringup.check_uart(port, "lights", extended=True)
        self.assertEqual(
            [call.args[0] for call in port.write.call_args_list], [data, data[::-1]] * 8
        )

        payload = data.replace(b"?", b"")
        for image in ("cpu", "rd32imd"):
            port.write.reset_mock()
            port.read.side_effect = [b"OK\n", payload, b"OK\n", payload[::-1]] * 32
            bringup.check_uart(port, image, extended=True)
            self.assertEqual(
                [call.args[0] for call in port.write.call_args_list],
                [b"?", payload, b"?", payload[::-1]] * 32,
            )
        for bad in (payload[:-1], payload[:-1] + b"x"):
            port.read.side_effect = [b"OK\n", bad]
            with self.assertRaisesRegex(RuntimeError, "255/255"):
                bringup.check_uart(port, "cpu", extended=True)
        port.read.side_effect = lambda n: port.write.call_args.args[0]
        port.in_waiting = 1
        with self.assertRaisesRegex(RuntimeError, "extra UART data"):
            bringup.check_uart(port, "lights", extended=True)

    def test_pins(self):
        # Digilent Arty A7-100 Rev D/E, from the FPGA's point of view.
        xdc = (ROOT / "cmake/platforms/arty-a7/arty-a7-100t.xdc").read_text()
        pins = re.findall(r"PACKAGE_PIN (\w+) IOSTANDARD LVCMOS33\} \[get_ports \{([^}]+)\}", xdc)
        self.assertCountEqual(
            pins,
            [
                ("E3", "clk100"),
                ("C2", "reset_n"),
                ("A9", "rx"),
                ("D10", "tx"),
                ("H5", "led[0]"),
                ("J5", "led[1]"),
                ("T9", "led[2]"),
                ("T10", "led[3]"),
            ],
        )
        self.assertIn("create_clock -period 10.000 [get_ports {clk100}]", xdc)

    def test_clock(self):
        with tempfile.TemporaryDirectory(dir=".") as directory:
            report = Path(directory) / "route.json"
            report.write_text('{"fmax":{}}')
            with self.assertRaises(ValueError):
                verify.check_clock(report, 25)

            def check(target, constraint, achieved):
                rate = {"constraint": constraint, "achieved": achieved}
                report.write_text(json.dumps({"fmax": {"clk": rate}}))
                verify.check_clock(report, target)

            check(25, 25, 25)
            check(52, 52, 52)
            # Routed single-precision constraints for the PLL and DDR3 clock.
            check(52, 52.00208282470703, 52.00208282470703)
            check(60, 60.00239944458008, 61)
            check(83.333333, 83.33333587646484, 86)
            for target, constraint, achieved in [
                (25, 25, 24.9),
                (25, 10, 40),
                (25, 25, float("nan")),
                (52, 52.001, 53),  # Between exact and truncated values.
                (52, 1_000_000 / 19231, 53),  # Rounded up one picosecond.
                (52, 52.00208282470703, 52.001),  # Below routed constraint.
                (60, 59.999996, 59.999999),  # Below requested target.
            ]:
                with self.subTest(target=target, constraint=constraint, achieved=achieved):
                    with self.assertRaises(ValueError):
                        check(target, constraint, achieved)

    def test_frames(self):
        with tempfile.TemporaryDirectory(dir=".") as directory:
            source = Path(directory) / "design.frames"
            decoded = Path(directory) / "decoded.frames"
            source.write_text("0x10 0x01" + ",0x0" * 100)
            frame = ".frame 0x10\n1" + " 0" * 100 + "\n"
            padding = ".frame 0x20\n0" + " 0" * 100 + "\n"
            decoded.write_text(frame + padding)
            verify.check_frames(source, decoded)
            for bad in [
                padding,
                frame + frame,
                frame.replace("\n1", "\n2"),
                frame[:-3],
                frame + padding.replace("\n0", "\n1"),
            ]:
                decoded.write_text(bad)
                with self.assertRaises(ValueError):
                    verify.check_frames(source, decoded)


if __name__ == "__main__":
    unittest.main()
