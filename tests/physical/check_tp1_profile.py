"""Exercise TP1 profile accounting with paired synthetic UART traces."""

import csv
import sys
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim/arty_game"))
import tp1_profile


def traces(count=256, lcd=False):
    frames = [["frame", "cpu_hz", "digest", "uart_clocks", "retired", "spi_clocks"]]
    metrics = [tp1_profile.Metrics._fields]
    # A 40 ns graphics clock gives 1,000 edges per 2,600 CPU clocks.
    activity = dict(
        gfx=1000,
        setup=400,
        pixel=600,
        both=200,
        grants=120,
        other=100,
        denied=8,
        setup_reads=34,
        texels=14,
        refill=64,
        mapped=14,
        columns=1,
        spans=2,
        column_writes=5,
        span_writes=3,
        span_pixels=9,
        column_pixels=5,
        status=30,
        status_busy=20,
        mmio_stall=10,
        setup_full=20,
        pixel_full=90,
        setup_wait=34,
        commands=3,
        fb=30,
        other_writes=90,
        fifo_wait=260,
        fence_wait=520,
        present_wait=260 if lcd else 0,
        fence_span=140,
        fence_column=20,
        present_copy=130 if lcd else 0,
    )
    for frame in range(1, count + 1):
        units = frame - 1 + (frame >= 4054)
        cpu = (1 << 33) + 2600 * units
        spi = (1 << 34) + 2600 * (frame + (frame >= 4000)) if lcd else ""
        frames.append([frame, 65_000_000, "00000000", cpu, cpu // 2, spi])
        metrics.append([frame, cpu, cpu // 2, *(activity[k] * units for k in metrics[0][3:])])
    return frames, metrics


def report(frames, metrics):
    def stream(rows):
        data = StringIO()
        csv.writer(data).writerows(rows)
        data.seek(0)
        return data

    output = StringIO()
    with redirect_stdout(output):
        tp1_profile.report(stream(frames), stream(metrics))
    return output.getvalue()


class ProfileTests(unittest.TestCase):
    def test_overlap_grants_and_combined_writes(self):
        full, single = report(*traces()).split("Slowest CPU interval at frame 2\n")
        self.assertIn("255,000 graphics edges", full)
        self.assertIn("busy 80.00%, setup 40.00%, pixel 60.00%, overlap 20.00%", full)
        self.assertIn("granted 15.00%, denied 8 (1.00%)", single)
        self.assertIn("STATUS reads 30 (20 busy)", single)
        self.assertIn("2 spans, 9 pixels, 3 writes", single)
        self.assertIn("1 columns, 5 pixels, 5 writes", single)
        self.assertIn(
            "FIFO space 0.004 ms/frame (10.00%), busy fences 0.008 ms/frame (20.00%)", full
        )
        self.assertIn("Total wait 0.012 ms/frame (30.00%)", full)
        self.assertIn("leaves 0 over the 35 Hz budget", full)
        self.assertIn("CPU time outside these waits 0.028 ms/frame (70.00%)", full)
        self.assertIn("Active graphics edges during fences, spans 140, columns 20", single)
        self.assertNotIn("Frames 4001", full)

    def test_subtract_waits_per_interval(self):
        frames, metrics = traces()
        # Stretch just the first interval to 40 ms. The short intervals
        # that follow cannot use their spare time to rescue that deadline.
        for marker, sample in zip(frames[2:], metrics[2:]):
            marker[3] += 999 * 2600
            sample[1] += 999 * 2600
            sample[3] += 999 * 1000
        output = report(frames, metrics)
        self.assertIn("leaves 1 over the 35 Hz budget", output)
        self.assertIn("Late intervals (1), busy 0.08% (peak 0.08%), CPU waits 0.03%", output)

    def test_wait_for_setup_alone(self):
        frames, metrics = traces()
        for row in metrics[1:]:
            row[metrics[0].index("fence_span")] = 0
            row[metrics[0].index("fence_column")] = 0
        self.assertIn(
            "Active graphics edges during fences, spans 0, columns 0", report(frames, metrics)
        )

    def test_column_write_accounting(self):
        _, metrics = traces()
        m = tp1_profile.difference(metrics[1], metrics[2])
        with self.assertRaisesRegex(ValueError, "pixel commands"):
            tp1_profile.check_interval(2, m._replace(column_writes=4, grants=119))

    def test_slowest_uart_interval_is_independent_of_spi(self):
        output = report(*traces(5026, lcd=True))
        self.assertNotIn("Subtracting FIFO", output)
        self.assertIn("Worst frame 4000", output)
        self.assertIn("combined 0.012 ms/frame (30.00%)", output)
        self.assertIn("PRESENT before acceptance 0.004 ms/frame (10.00%)", output)
        self.assertIn("snapshot pending 0.002 ms/frame (5.00%)", output)
        self.assertIn("CPU time outside these waits 0.022 ms/frame (55.00%)", output)
        late, worst = output.split("Frames 4001-4100\n")[1].split(
            "Slowest CPU interval at frame 4054\n"
        )
        self.assertIn("101,000 graphics edges", late)
        self.assertIn("2,000 graphics edges", worst)
        self.assertIn("Total wait 0.036 ms/frame (45.00%)", worst)

    def test_bad_counter_deltas(self):
        for key, value in (
            ("both", 401),
            ("setup_full", 401),
            ("status_busy", 31),
            ("commands", 4),
            ("mapped", 15),
            ("columns", 2),
            ("column_pixels", 4),
            ("fifo_wait", 2081),
            ("fence_wait", 0),
            ("present_wait", 1),
            ("present_copy", 1),
            ("fence_column", 500),
            ("span_writes", 2),
            ("grants", 121),
            ("denied", 101),
            ("other_writes", 101),
            ("gfx", 1002),
            ("fb", -1),
        ):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "at frame 2$"):
                frames, metrics = traces()
                metrics[2][metrics[0].index(key)] = value
                report(frames, metrics)

    def test_pairing_and_clock_phase(self):
        frames, metrics = traces()
        metrics[2][3] += 1
        report(frames, metrics)
        with self.assertRaisesRegex(ValueError, "Graphics clock"):
            metrics[3][3] += 2
            report(frames, metrics)
        metrics[3][3] -= 2
        with self.assertRaisesRegex(ValueError, "counts differ"):
            report(frames, metrics[:-1])
        with self.assertRaises(ValueError):
            report(frames[:-1], metrics[:-1])
        for index in (0, 1, 2, 3):
            with self.subTest(index=index), self.assertRaises(ValueError):
                frames, metrics = traces()
                metrics[1][index] += 1
                report(frames, metrics)

    def test_schema_frequency_and_monotonicity(self):
        frames, metrics = traces()
        metrics[0] = metrics[0][:-1]
        with self.assertRaisesRegex(ValueError, "header"):
            report(frames, metrics)
        frames, metrics = traces()
        for frame in frames[1:]:
            frame[1] = 70_000_000
        with self.assertRaisesRegex(ValueError, "65 MHz"):
            report(frames, metrics)
        frames, metrics = traces()
        metrics[3][metrics[0].index("fb")] = 29
        with self.assertRaisesRegex(ValueError, "counter delta at frame 3"):
            report(frames, metrics)


if __name__ == "__main__":
    unittest.main()
