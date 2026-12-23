"""Verify the DDR3 UART protocol and benchmark arithmetic without hardware."""

from contextlib import redirect_stdout
import hashlib
from io import StringIO
import json
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import Mock, call, patch

ROOT = Path(__file__).resolve().parents[2]
BOARD = ROOT / "cmake/platforms/arty-a7"
sys.path.insert(0, str(BOARD))
sys.path.insert(0, str(ROOT / "tools/arty"))
import verify_ddr3
import ddr3


def frame(phase, run=0, calibrated=1, write=2**26, read=2**27, latency=2**20, addr=0, xor=0):
    # Build wire bytes independently of the reader's struct and constants.
    counters = b"".join(n.to_bytes(4, "little") for n in (write, read, latency, addr))
    return b"DDR1" + bytes([phase, 23, calibrated, run]) + counters + xor.to_bytes(16, "little")


class BoardTests(unittest.TestCase):
    def test_pins(self):
        # Independent pin order from Digilent's 100T E.0/1.1 mig.prj.
        groups = {
            "addr": "R2 M6 N4 T1 N6 R7 V6 U7 R8 V7 R6 U6 T6 T8",
            "ba": "R1 P4 P2",
            "dq": "K5 L3 K3 L6 M3 M1 L4 M2 V4 T5 U4 V5 V1 T3 U3 R3",
            "dm": "L1 U1",
            "dqs_p": "N2 U2",
            "dqs_n": "N1 V2",
            "ck_p": "U9",
            "ck_n": "V9",
            "reset_n": "K6",
            "cke": "N5",
            "ras_n": "P3",
            "cas_n": "M4",
            "we_n": "P5",
            "odt": "R5",
            "cs_n": "U8",
        }
        expected = []
        for name, pins in groups.items():
            standard = "DIFF_SSTL135" if name.startswith(("ck_", "dqs_")) else "SSTL135"
            term = " IN_TERM UNTUNED_SPLIT_50" if name.startswith("dq") else ""
            for i, pin in enumerate(pins.split()):
                bit = f"[{i}]" if " " in pins else ""
                expected.append((pin, standard, term, f"ddr3_{name}{bit}"))
        xdc = (BOARD / "arty-a7-100t-ddr3.xdc").read_text()
        actual = re.findall(
            r"PACKAGE_PIN (\w+) IOSTANDARD (\w+) SLEW FAST([^}]*)} \[get_ports [{]([^}]+)}\]", xdc
        )
        self.assertEqual(xdc.count("PACKAGE_PIN"), 48)
        self.assertCountEqual(actual, expected)

    def test_incomplete_configuration(self):
        # Exercise each rejection without a router, chip database or device.
        features = []

        def missing(reason):
            with self.assertRaisesRegex(ValueError, reason):
                verify_ddr3.check_io("\n".join(features))

        missing("675 mV")
        features.append("HCLK_IOI3_X146Y78.VREF.V_675_MV")
        missing("48 SSTL135")
        features.extend(f"RIOB33_X57Y{y}.IOB_Y0.SSTL135.DRIVE.I_FIXED" for y in range(50, 98))
        missing("termination")
        features.extend(f"RIOB33_X57Y{y}.IOB_Y0.IN_TERM.UNTUNED_SPLIT_50" for y in range(75, 95))
        missing("differential")
        features.extend(f"RIOB33_X57Y{y}.OUT_DIFF" for y in (57, 81, 93))
        missing("multiplier")
        features.append("PLL.PLLE2_ADV.DIVCLK_DIVCLK_NO_COUNT[0]")
        for clock, high, low, phase in (
            ("FBOUT", 5, 5, 0),
            ("OUT0", 6, 6, 0),
            ("OUT1", 1, 2, 0),
            ("OUT2", 2, 3, 0),
            ("OUT3", 1, 2, 6),
        ):
            prefix = f"PLL.PLLE2_ADV.CLK{clock}_CLKOUT"
            features.extend(
                [
                    prefix + "1_OUTPUT_ENABLE[0]",
                    prefix + f"1_HIGH_TIME[5:0] = 6'b{high:06b}",
                    prefix + f"1_LOW_TIME[5:0] = 6'b{low:06b}",
                    prefix + f"1_PHASE_MUX[2:0] = 3'b{phase:03b}",
                    prefix + "2_DELAY_TIME[5:0] = 6'b000000",
                ]
            )
            if high != low:
                features.append(prefix + "2_EDGE[0]")
        with redirect_stdout(StringIO()):
            verify_ddr3.check_io("\n".join(features))
        features[-2] = "PLL.PLLE2_ADV.CLKOUT3_CLKOUT2_DELAY_TIME[5:0] = 6'b000001"
        missing("output 3")
        features[-2] = "PLL.PLLE2_ADV.CLKOUT3_CLKOUT2_DELAY_TIME[5:0] = 6'b000000"
        features.pop()
        missing("output 3")


class DDR3Tests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(directory.cleanup)
        target = Path(directory.name)
        (target / "arty-a7-100t-ddr3.bit").write_bytes(b"bitstream")
        self.path = target / "hardware-ddr3.json"
        self.port = Mock(in_waiting=0)
        self.port.name = "fixture"
        self.log = StringIO()
        for context in (patch.object(ddr3, "TARGET", target), patch.object(ddr3.time, "sleep")):
            context.start()
            self.addCleanup(context.stop)

    def exercise(self, replies):
        self.port.read.side_effect = replies
        with redirect_stdout(self.log):
            ddr3.run(self.port)

    def rejects(self, replies, error):
        with self.assertRaisesRegex(RuntimeError, error):
            self.exercise(replies)
        self.assertFalse(self.path.exists())
        self.assertNotIn("MB/s", self.log.getvalue())

    def test_benchmark(self):
        first = frame(6, 255)
        second = frame(6, 0, write=2**25, read=2**26, latency=2**19)
        third = frame(6, 1, write=2**27, read=2**28, latency=2**21)
        self.exercise(
            [
                frame(0, 254, 0),
                frame(0, 254),
                *(frame(p, 255) for p in range(1, 6)),
                first,
                first,
                second,
                second,
                third,
                third,
            ]
        )
        expected = b"??D???????D??D??"
        self.assertEqual(self.port.write.call_args_list, [call(bytes([c])) for c in expected])
        self.assertEqual(self.port.read.call_args_list, [call(40)] * expected.count(b"?"))
        self.port.reset_input_buffer.assert_called_once()
        data = json.loads(self.path.read_text())
        self.assertEqual(data["bit_sha256"], hashlib.sha256(b"bitstream").hexdigest())
        self.assertEqual(data["uart"], "fixture")
        self.assertEqual(data["bytes_per_direction"], 536870912)
        self.assertEqual(data["scattered_reads"], 65536)
        self.assertEqual([t["run_id"] for t in data["trials"]], [255, 0, 1])
        self.assertEqual(data["trials"][2]["read_cycles"], 2**28)
        self.assertEqual(data["trials"][1]["mean_latency_ns"], 96)
        self.assertAlmostEqual(data["median_write_MB_s"], 2000 / 3)
        self.assertAlmostEqual(data["median_read_MB_s"], 1000 / 3)
        self.assertEqual(data["mean_latency_ns"], 224)

    def test_single_trial(self):
        self.port.read.side_effect = [frame(0), frame(11, 1), frame(6, 1), frame(6, 1)]
        with redirect_stdout(self.log):
            ddr3.run(self.port, 1)
        self.assertEqual(len(json.loads(self.path.read_text())["trials"]), 1)

    def test_snapshot_framing(self):
        for bad in (
            b"",
            b"OK\n",
            frame(0)[:-1],
            b"XXXX" + frame(0)[4:],
            frame(12),
            frame(0)[:5] + b"\x20" + frame(0)[6:],
            frame(0, calibrated=2),
            frame(0, addr=2**24),
        ):
            self.rejects([bad], "snapshot")
        self.port.in_waiting = 1
        self.rejects([frame(0)], "snapshot")
        self.assertNotIn(call(b"D"), self.port.write.call_args_list)

    def test_stale_run_reset_and_unstable_pass(self):
        for stale in (frame(6, 5), frame(6, 7), frame(0, 6), frame(1, 6, 0)):
            self.rejects([frame(6, 5), stale], "Expected calibrated")
        self.rejects([frame(0), frame(6, 1), frame(6, 1, read=2**26)], "disagree")

    def test_failure_after_two_good_trials(self):
        replies = [frame(0), frame(6, 1), frame(6, 1), frame(6, 2), frame(6, 2)]
        mismatch = frame(7, 3, addr=0x123456, xor=2**127 + 5)
        self.rejects(replies + [mismatch], "0x01234560.*80000000000000000000000000000005")
        for phase, reason in [(8, "timeout"), (9, "calibration lost"), (10, "protocol")]:
            self.rejects(replies + [frame(phase, 3, 0)], reason)

    def test_impossible_pass(self):
        for bad in [
            dict(write=2**25 - 1),
            dict(read=0),
            dict(latency=65535),
            dict(addr=1),
            dict(xor=1),
        ]:
            self.rejects([frame(0)] + [frame(6, 1, **bad)] * 2, "Inconsistent")

    def test_deadlines(self):
        with patch.object(ddr3.time, "monotonic", side_effect=[0, 10]):
            self.rejects([frame(0, calibrated=0)], "Timed out.*calibrating")
        with patch.object(ddr3.time, "monotonic", side_effect=[0, 0, 60]):
            self.rejects([frame(0), frame(3, 1)], "Timed out.*write inverted")


if __name__ == "__main__":
    unittest.main()
