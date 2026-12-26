"""Exercise the simulated DEMO1 report without a guest image or FPGA tools."""

import csv
import json
import sys
import tempfile
from argparse import Namespace
from unittest.mock import patch
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim/arty_game"))
import frame_times

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "firmware"))
import check_arty_benchmark as bench


def markers(frames=256):
    rows = [["frame", "cpu_hz", "digest", "uart_clocks", "retired", "spi_clocks"]]
    for frame in range(1, frames + 1):
        clocks = (1 << 33) + frame * 2_000_000
        rows.append([frame, 70_000_000, "ab1234ef", clocks, clocks // 2, ""])
    return rows


def report(rows):
    stream = StringIO()
    csv.writer(stream).writerows(rows)
    stream.seek(0)
    output = StringIO()
    with redirect_stdout(output):
        frame_times.report(stream)
    return output.getvalue()


class FrameTimesTests(unittest.TestCase):
    def test_digest_and_cost_controls(self):
        stream = StringIO()
        csv.writer(stream).writerows(markers())
        stream.seek(0)
        with self.assertRaisesRegex(ValueError, "Wrong native digest at frame 1"):
            frame_times.report(stream, [0] * 256)

        # Captured totals for the BTB-disabled control. Matching colors do
        # not excuse a changed cycle count or changed retirement.
        for display, totals in bench.OPENING.items():
            intervals = [frame_times.Interval(i, 1, 1, 1) for i in range(2, 256)]
            last = [v - len(intervals) for v in totals]

            def measure(values):
                result = (
                    65000000,
                    display == "lcd",
                    intervals + [frame_times.Interval(256, *values)],
                )
                receipt = {}
                bench.measure(result, display, True, receipt)
                return receipt

            self.assertEqual(measure(last)["clocks"], totals[0])
            for i in range(3):
                changed = last.copy()
                changed[i] += 1
                with self.assertRaisesRegex(ValueError, "Changed"):
                    measure(changed)
            if display == "headless":
                with self.assertRaisesRegex(ValueError, "Changed"):
                    measure([v - len(intervals) for v in (254430943, 85370905, 254430943)])

    def test_stale_or_changed_inputs_cannot_publish(self):
        with tempfile.TemporaryDirectory(dir=".") as work:
            root = Path(work)
            guest = root / "game.bin"
            guest.write_bytes(b"guest")
            (root / "hashes.bin").write_bytes(bytes(5026 * 4))
            previous = root / "frames.csv"
            previous.write_text("previous run")
            args = Namespace(
                sim=guest,
                guest=guest,
                reference=root,
                output=root,
                display="headless",
                profile=False,
                short=True,
            )
            with (
                patch.object(bench, "invocation_sources", return_value=None),
                patch.object(
                    bench,
                    "file_digest",
                    side_effect=lambda p: p.read_text() if p == guest else "fixed",
                ),
                patch.object(bench.subprocess, "check_output", return_value="headless"),
                patch.object(bench.subprocess, "run") as run,
            ):
                with self.assertRaises(FileNotFoundError):
                    bench.replay(args)
                run.side_effect = lambda *a, **kw: guest.write_bytes(b"replaced")
                with self.assertRaisesRegex(ValueError, "input changed"):
                    bench.replay(args)
                for digest, message in (("00000001", "Wrong native"), ("00000000", "Changed")):

                    def simulate(command, **kw):
                        with command[-2].open("w") as output:
                            writer = csv.writer(output)
                            writer.writerow(markers()[0])
                            for frame in range(1, 257):
                                writer.writerow([frame, 65000000, digest, 10 * frame, frame, ""])

                    run.side_effect = simulate
                    with self.assertRaisesRegex(ValueError, message), redirect_stdout(StringIO()):
                        bench.replay(args)

                def interrupt(command, **kw):
                    command[-2].write_bytes(b"partial")
                    raise KeyboardInterrupt

                run.side_effect = interrupt
                with self.assertRaises(KeyboardInterrupt):
                    bench.replay(args)
            failures = list(root.glob("failed-*/receipt.json"))
            self.assertEqual(len(failures), 5)
            records = [json.loads(p.read_text()) for p in failures]
            self.assertTrue(all(r["status"] == "failed" for r in records))
            faster = next(r for r in records if r.get("pins_match") is False)
            self.assertEqual(faster["clocks"], 2550)
            self.assertEqual(len(list(root.glob("failed-*/frames.csv"))), 3)
            stopped = next(
                p for p in failures if json.loads(p.read_text())["error"] == "KeyboardInterrupt"
            )
            self.assertEqual(stopped.with_name("frames.csv").read_bytes(), b"partial")
            self.assertEqual(previous.read_text(), "previous run")
            self.assertFalse((root / "receipt.json").exists())

    def test_exact_deadline_and_aggregate_cpi(self):
        rows = markers()
        # One clock late, one clock early, all other intervals exactly 1/35 s.
        rows[2][3] += 1
        rows[2][4] += 500_000
        output = report(rows)
        self.assertIn("TP1 DEMO1 simulation at 70,000,000 Hz (opening section, 256 frames)", output)
        self.assertIn("Frames 2-256 (255 intervals)", output)
        self.assertIn("510000000 CPU clocks, 255000000 retired, 2.000000 CPI", output)
        self.assertIn("between UART markers, 35.00 FPS", output)
        self.assertIn("Worst frame 2 at 28.571 ms, 1 over the 35 Hz budget", output)
        self.assertNotIn("Frames 4001", output)

    def test_lcd_cadence_and_late_scene(self):
        rows = markers(5026)
        spi = 1 << 33
        for row in rows[1:]:
            frame = row[0]
            # The late scene has periods of 1 through 100 ms, with longer neighbors.
            period = frame - 4000 if 4001 <= frame <= 4100 else 10
            if frame in (4000, 4101):
                period = 110
            spi += 70_000 * period
            row[5] = spi
        full, scene = report(rows).split("Frames 4001-4100 (100 intervals)")
        self.assertIn("full replay, 5026 frames", full)
        self.assertIn("Frames 2-5026 (5025 intervals)", full)
        self.assertIn("10050000000 CPU clocks, 5025000000 retired, 2.000000 CPI", full)
        self.assertIn("Worst frame 4000 at 110.000 ms, 74 over", full)
        self.assertIn("200000000 CPU clocks, 100000000 retired, 2.000000 CPI between UART", scene)
        self.assertIn("353500000 CPU clocks between SPI completions, 19.80 FPS", scene)
        self.assertIn("Mean 50.500 ms, p95 95.000 ms, p99 99.000 ms", scene)
        self.assertIn("Worst frame 4100 at 100.000 ms, 72 over", scene)

    def test_incomplete_or_inconsistent_trace(self):
        with self.assertRaisesRegex(ValueError, "256-frame"):
            report(markers(255))
        for column, value in enumerate((1, 65_000_000, "invalid!", 0, 0, 123)):
            with self.subTest(column=column), self.assertRaises(ValueError):
                rows = markers()
                rows[2][column] = value
                report(rows)
        rows = markers()
        for row in rows[1:]:
            row[5] = 100
        with self.assertRaisesRegex(ValueError, "Non-increasing"):
            report(rows)


if __name__ == "__main__":
    unittest.main()
