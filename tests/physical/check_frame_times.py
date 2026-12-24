"""Exercise the simulated DEMO1 report without a guest image or FPGA tools."""

import csv
import sys
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim/arty_game"))
import frame_times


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
