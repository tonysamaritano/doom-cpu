"""Exercise the board contract and packaging failures without FPGA tools."""

from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "cmake/flows/xc7"))
sys.path.insert(0, str(ROOT / "cmake/platforms/arty-a7"))
sys.path.insert(0, str(ROOT / "tools/arty"))
import bringup
import verify
import verify_ddr3


class ArtyTests(unittest.TestCase):
    def test_route_deadline(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "trial-board"
            target.mkdir()
            command = [
                sys.executable,
                "-B",
                ROOT / "cmake/flows/xc7/route.py",
                sys.executable,
                "-c",
            ]

            def run(program, *args, limit="1"):
                return subprocess.run(
                    [*command, program, *args],
                    cwd=target,
                    env=dict(os.environ, DOOM_CPU_XC7_ROUTE_TIMEOUT=limit),
                    capture_output=True,
                    text=True,
                    timeout=10,
                )

            for limit in ("0", "-1", "1.5", ""):
                invalid = run("raise SystemExit(0)", limit=limit)
                self.assertNotEqual(invalid.returncode, 0)
                self.assertIn("DOOM_CPU_XC7_ROUTE_TIMEOUT", invalid.stderr)
            self.assertEqual(
                run("import sys; print(sys.argv[1])", "two words").stdout, "two words\n"
            )
            self.assertEqual(run("raise SystemExit(17)").returncode, 17)
            stalled = run(
                "import os, time\n"
                "from pathlib import Path\n"
                "Path('pid').write_text(str(os.getpid()))\n"
                "Path('route.log').write_text('started\\nplacing cells\\n')\n"
                "while True: time.sleep(60)",
                "--seed",
                "7",
                "--log",
                "route.log",
            )
            self.assertNotEqual(stalled.returncode, 0)
            self.assertRegex(stalled.stderr, r"trial-board.*seed 7.*timed out.*placing cells")
            with self.assertRaises(ProcessLookupError):
                os.kill(int((target / "pid").read_text()), 0)

    def test_flash_clock(self):
        pins = [
            "CFG.STARTUP.USRCCLKO_CONNECTED",
            "CFG.CFG_CENTER_STARTUP_USRCCLKO.CLK",
            "CFG.CFG_CENTER_STARTUP_USRCCLKTS.IMUX",
        ]
        verify_ddr3.check_flash_clock(pins)
        for pin in pins:
            with self.assertRaises(ValueError):
                verify_ddr3.check_flash_clock([f for f in pins if f != pin])
        with self.assertRaises(ValueError):
            verify_ddr3.check_flash_clock(pins[:2] + ["OTHER." + pins[2]])

    def test_rescue_preserves_running_fpga(self):
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            bringup.parse_args(["nuttx", "--uart-only"])
        args = bringup.parse_args(["nuttx-recovery", "--uart-only"])
        with (
            patch.object(bringup, "loader", return_value="") as loader,
            patch.object(bringup, "select_board", return_value="test"),
            patch.object(bringup.subprocess, "run") as build,
            patch.object(bringup, "prepare_guest") as prepare,
            patch.object(bringup, "serial_api", return_value=(Mock(), Mock())) as serial,
            patch.object(bringup, "uart_port", return_value="fixture"),
            patch.object(bringup, "run_image") as program,
        ):
            port = serial.return_value[0].return_value
            port.__enter__ = Mock(return_value=port)
            port.__exit__ = Mock(return_value=False)
            bringup.run(args)
            loader.assert_called_once_with("--scan-usb")
            self.assertNotIn("arty-a7-100t-flash", build.call_args.args[0])
            program.assert_not_called()
            prepare.return_value.assert_called_once_with(port, {})

    def test_console_selection(self):
        for name, guest, image in (
            ("nuttx-telnet", "nuttx-telnet", "arty-a7-100t-console-net"),
            ("nuttx-stream", "nuttx-doom-stream", "arty-a7-100t-stream"),
            ("nuttx-stream-tft", "nuttx-doom-stream", "arty-a7-100t-stream-tft"),
            ("nuttx-tbt", "nuttx-tbt", "arty-a7-100t-stream-tft"),
            ("nuttx", "nuttx-nsh", "arty-a7-100t-console"),
            ("nuttx-recovery", "nuttx-nsh", "arty-a7-100t-flash"),
            ("nuttx-lcd", "nuttx-doom-lcd", "arty-a7-100t-console-lcd"),
        ):
            args = bringup.parse_args([name])
            with (
                patch.object(bringup, "loader", return_value=""),
                patch.object(bringup, "select_board", return_value="test"),
                patch.object(bringup.subprocess, "run") as build,
                patch.object(bringup, "run_image") as run,
            ):
                bringup.run(args)
                self.assertEqual(build.call_args.args[0][-3:], ["check-arty-ci", image, guest])
                run.assert_called_once_with(args, name, "test", None)
        for name in ("nuttx-lcd", "nuttx-stream", "nuttx-stream-tft", "nuttx-tbt"):
            self.assertTrue(bringup.parse_args([name, "--ask-panel"]).ask_panel)
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            bringup.parse_args(["nuttx", "--ask-panel"])

    def test_installed_stream_slot(self):
        for mode in ("nuttx-stream", "nuttx-stream-tft"):
            args = bringup.parse_args([mode, "--boot-installed", "--ask-panel"])
            with (
                tempfile.TemporaryDirectory() as tmp,
                patch.object(bringup, "ROOT", Path(tmp)),
                patch.object(bringup, "loader", return_value="init 1 done 1") as loader,
                patch.object(bringup, "select_board", return_value="test"),
                patch.object(bringup, "detect", return_value=["cable"]),
                patch.object(bringup.subprocess, "run") as build,
                patch.object(bringup.results, "snapshot", return_value=("image.bit", {})),
                patch.object(bringup, "serial_api") as uart,
                patch.object(bringup, "prepare_guest") as prepare,
                patch("builtins.input", return_value="pass"),
                redirect_stdout(StringIO()),
            ):
                bringup.run(args)
                target = bringup.IMAGES[mode]
                self.assertEqual(build.call_args.args[0][-2:], ["check-arty-ci", target])
                loader.assert_called_with("cable", "--write-sram", "image.bit")
                uart.assert_not_called()
                prepare.assert_not_called()
                receipt = Path(tmp) / "build/targets" / target / "hardware/receipt.json"
                report = json.loads(receipt.read_text())
                self.assertEqual(report["checks"], ["fpga_configuration"])
                self.assertEqual(report["panel_visibility"], "pass")
        for flags in (
            ["nuttx"],
            ["nuttx-tbt"],
            ["nuttx-stream-tft", "--uart-only"],
            ["nuttx-stream", "--port", "x"],
        ):
            with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                bringup.parse_args([*flags, "--boot-installed"])

    def test_lcd_selection(self):
        for mode in ("lcd-bars", "demo1-lcd"):
            self.assertEqual(bringup.IMAGES[mode], "arty-a7-100t-lcd")
        self.assertEqual(bringup.DDR_GUESTS["lcd-bars"], "arty-lcd-bars")
        self.assertEqual(bringup.DDR_GUESTS["demo1-lcd"], "arty-demo1-game-lcd")
        self.assertEqual(bringup.IMAGES["demo1"], "arty-a7-100t-game")
        args = bringup.parse_args(["demo1-lcd"])
        self.assertEqual((args.lcd_mode, args.lcd_speed), ("classic", "fast"))
        self.assertFalse(args.play)
        args = bringup.parse_args(["demo1-lcd", "--play"])
        self.assertTrue(args.play)
        self.assertEqual((args.lcd_mode, args.lcd_speed), ("classic", "fast"))
        args = bringup.parse_args(
            ["demo1-lcd", "--play", "--lcd-mode", "small", "--lcd-speed", "fast"]
        )
        self.assertEqual((args.lcd_mode, args.lcd_speed), ("small", "fast"))
        args = bringup.parse_args(
            ["demo1-lcd", "--timed", "--frames", "40", "--lcd-mode", "crop", "--lcd-speed", "slow"]
        )
        self.assertEqual(
            (args.timed, args.frames, args.lcd_mode, args.lcd_speed), (True, 40, "crop", "slow")
        )
        for args in [
            ["demo1", "--lcd-speed", "fast"],
            ["demo1-cpu", "--lcd-mode", "small"],
            ["lcd-bars", "--lcd-mode", "classic"],
            ["lcd-bars", "--timed"],
            ["demo1-lcd", "--lcd-speed", "turbo"],
            ["demo1", "--play"],
            ["demo1-cpu", "--play"],
            ["lcd-bars", "--play"],
            ["demo1-lcd", "--play", "--timed"],
            ["demo1-lcd", "--play", "--frames", "40"],
            ["demo1-lcd", "--play", "--frames", "5026"],
            ["demo1-lcd", "--play", "--ask-panel"],
            ["demo1-lcd", "--play", "--lcd-speed", "slow"],
            ["demo1-lcd", "--play", "--lcd-speed", "medium"],
        ]:
            with (
                self.subTest(args=args),
                redirect_stderr(StringIO()),
                self.assertRaises(SystemExit),
            ):
                bringup.parse_args(args)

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
        with self.assertRaisesRegex(RuntimeError, "LD6 for a halted CPU.*LD7 for active reset"):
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

            # A one-picosecond margin passes. nextpnr rejects an exact tie.
            for target, constraint in [
                (25, 25),
                (52, 52),
                (52, 52.00208282470703),
                (65, 65.00260162353516),
            ]:
                with self.subTest(target=target, constraint=constraint):
                    check(target, constraint, 1_000_000 / (1_000_000 / constraint - 1))
                    with self.assertRaises(ValueError):
                        check(target, constraint, constraint)
            # Routed single-precision constraints for the PLL and DDR3 clock.
            check(60, 60.00239944458008, 61)
            check(83.333333, 83.33333587646484, 86)
            verify.check_clocks(report, verify.parse_clocks(["clk=83.333333"]))
            with self.assertRaises(ValueError):
                verify.check_clocks(report, {"cpu_clk": 83.333333})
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

    def test_multi_clock(self):
        clocks = verify.parse_clocks(["clk=83.333333", "cpu_clk=65", "gfx_clk=25"])
        self.assertEqual(clocks, {"clk": 83.333333, "cpu_clk": 65, "gfx_clk": 25})
        for bad in [[], ["=1"], ["clk=nan"], ["clk=0"], ["clk=1", "clk=2"], ["clk=1", "65"]]:
            with self.assertRaises(ValueError):
                verify.parse_clocks(bad)

        rates = {
            "clk": {"constraint": 83.33333587646484, "achieved": 84},
            "cpu_clk": {"constraint": 65.00260162353516, "achieved": 66},
            "gfx_clk": {"constraint": 25, "achieved": 26},
        }

        def crossing(src, dst, delay):
            return {
                "from": "posedge " + src,
                "to": "posedge " + dst,
                "path": [{"delay": 0.35}, {"delay": delay}, {"delay": 0.1}],
            }

        paths = [
            crossing("clk", "cpu_clk", 11),
            crossing("cpu_clk", "clk", 11),
            crossing("cpu_clk", "gfx_clk", 14),
            crossing("gfx_clk", "cpu_clk", 12),
            crossing("clk", "gfx_clk", 2),
        ]
        with tempfile.TemporaryDirectory(dir=".") as directory, redirect_stdout(StringIO()):
            report = Path(directory) / "route.json"

            def check(fmax=rates, critical_paths=paths):
                report.write_text(json.dumps({"fmax": fmax, "critical_paths": critical_paths}))
                verify.check_clocks(report, clocks)

            check()
            with self.assertRaises(ValueError):
                check(dict(rates, rogue=rates["clk"]))
            for name, rate in rates.items():
                with self.assertRaises(ValueError):
                    check({key: value for key, value in rates.items() if key != name})
                for field in ("achieved", "constraint"):
                    with self.subTest(name=name, field=field), self.assertRaises(ValueError):
                        check({**rates, name: {**rate, field: 10}})
            for omitted in paths[:4]:
                with self.assertRaisesRegex(ValueError, "missing routed crossings"):
                    check(critical_paths=[path for path in paths if path != omitted])
            for bad in [
                crossing("cpu_clk", "clk", 11.6),  # Setup and clock-to-Q push it over 12 ns.
                crossing("clk", "cpu_clk", 12),  # Outside the Gray pointer source period.
                crossing("cpu_clk", "gfx_clk", 16),
                crossing("clk", "gfx_clk", 39.55),
                crossing("gfx_clk", "cpu_clk", float("nan")),
                crossing("clk", "cpu_clk", -0.1),
                crossing("unknown", "cpu_clk", 1),
            ]:
                with self.assertRaises(ValueError):
                    check(critical_paths=[*paths, bad])

    def test_pll_tiles(self):
        def pll(tile, settings):
            prefix = f"{tile}.PLLE2_ADV."
            features = [prefix + "DIVCLK_DIVCLK_NO_COUNT[0]"]
            for clock, high, low, phase in settings:
                output = prefix + "CLK" + clock + "_CLKOUT"
                features.extend(
                    [
                        output + "1_OUTPUT_ENABLE[0]",
                        output + f"1_HIGH_TIME[5:0] = 6'b{high:06b}",
                        output + f"1_LOW_TIME[5:0] = 6'b{low:06b}",
                        output + f"1_PHASE_MUX[2:0] = 3'b{phase:03b}",
                        output + "2_DELAY_TIME[5:0] = 6'b000000",
                    ]
                )
                if high != low:
                    features.append(output + "2_EDGE[0]")
            return features

        common = [
            ("FBOUT", 5, 5, 0),
            ("OUT0", 6, 6, 0),
            ("OUT1", 1, 2, 0),
            ("OUT2", 2, 3, 0),
            ("OUT3", 1, 2, 6),
            ("OUT5", 20, 20, 0),
        ]
        direct = pll("L", [*common, ("OUT4", 12, 13, 0)])
        reference = pll("L", [*common, ("OUT4", 5, 5, 0)])
        cpu = pll("R", [("FBOUT", 6, 7, 0), ("OUT0", 10, 10, 0)])
        clocks = {"clk": 83.333333, "cpu_clk": 65, "gfx_clk": 25}
        slow = dict(clocks, cpu_clk=40)
        verify_ddr3.check_plls(direct, slow)
        verify_ddr3.check_plls(cpu + reference, clocks)
        network = dict(clocks, mii_rx=25, mii_tx=25)
        verify_ddr3.check_plls(cpu + reference, network)
        fractional = dict(network, cpu_clk=66.6)
        mmcm = ["R.MMCME2_ADV." + field for field in sorted(verify_ddr3.cpu_mmcm())]
        verify_ddr3.check_plls(reference + mmcm, fractional)
        for i in range(len(mmcm)):
            with self.assertRaises(ValueError):
                verify_ddr3.check_plls(reference + mmcm[:i] + mmcm[i + 1 :], fractional)
        for features, targets in [
            (reference + cpu, dict(network, mii_tx=20)),
            (reference + cpu, dict(clocks, mii_tx=25)),
            (reference + cpu, dict(network, gfx_clk=20)),
            (reference, fractional),
            (reference + mmcm, network),
            (reference + cpu + mmcm, fractional),
            (direct + mmcm, fractional),
            (reference + mmcm[:-1] + [mmcm[-1].replace("R.", "L.")], fractional),
            (reference + mmcm + ["R.MMCME2_ADV.EXTRA"], fractional),
            (direct + cpu, slow),
            (direct + cpu, clocks),
            (reference, clocks),
            (reference + cpu[:-1], clocks),
            (reference + cpu, dict(clocks, gfx_clk=20)),
            (reference + cpu, dict(clocks, clk=100)),
            (direct, dict(slow, cpu_clk=43)),
            (direct, {"clk": 83.333333, "cpu_clk": 40}),
            # This phase record only belongs to the DDR tile.
            (reference[:-1] + [reference[-1].replace("L.", "R.")] + cpu, clocks),
        ]:
            with self.assertRaises(ValueError):
                verify_ddr3.check_plls(features, targets)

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
