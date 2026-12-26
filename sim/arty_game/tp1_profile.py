"""Report CPU waits and graphics activity between UART markers in Arty DEMO1 simulation."""

import argparse
import csv
from collections import namedtuple
from itertools import zip_longest
from pathlib import Path

import frame_times


Metrics = namedtuple(
    "Metrics",
    "frame cpu retired gfx setup pixel both grants other denied setup_reads texels refill "
    "mapped columns spans column_writes span_writes span_pixels column_pixels status "
    "status_busy mmio_stall setup_full pixel_full setup_wait commands fb other_writes "
    "fifo_wait fence_wait present_wait fence_span fence_column present_copy",
)


def difference(a, b):
    return Metrics(*(end - start for start, end in zip(a, b)))


def busy(m):
    return m.setup + m.pixel - m.both


def wait_clocks(m):
    return m.fifo_wait + m.fence_wait + m.present_wait + m.present_copy


def check_interval(frame, m):
    # Drawing has drained at each marker. The read, map and write totals must agree
    # even when one write carries multiple pixels.
    writes = m.column_writes + m.span_writes
    if min(m) < 0 or not m.gfx or m.retired > m.cpu:
        raise ValueError(f"Invalid counter delta at frame {frame}")
    if (
        wait_clocks(m) > m.cpu
        or bool(m.fence_wait) != bool(m.status_busy)
        or m.fence_span + m.fence_column > m.pixel
        or (not m.fence_wait and (m.fence_span or m.fence_column))
    ):
        raise ValueError(f"Inconsistent wait counters at frame {frame}")
    if not (
        m.both <= min(m.setup, m.pixel)
        and busy(m) <= m.gfx
        and m.setup_full <= m.setup
        and m.pixel_full <= m.pixel
        and m.setup_wait <= m.both
        and m.status_busy <= m.status
        and m.status_busy + m.mmio_stall <= busy(m)
        and m.status - m.status_busy <= m.gfx - busy(m)
    ):
        raise ValueError(f"Inconsistent occupancy at frame {frame}")
    if not (
        m.grants == m.setup_reads + m.texels + m.refill + writes
        and m.grants + m.other <= m.gfx
        and m.grants + m.denied <= busy(m)
        and m.setup_reads + m.setup_wait <= m.setup
        and m.grants - m.setup_reads <= m.pixel
        and m.denied <= m.other
        and m.fb <= m.other_writes <= m.other
    ):
        raise ValueError(f"Inconsistent SRAM counts at frame {frame}")
    if not (
        0 < m.commands == m.columns + m.spans
        and m.texels == m.mapped == m.column_pixels + m.span_pixels
        and m.columns <= m.column_writes == m.column_pixels <= 200 * m.columns
        and m.spans <= m.span_writes <= m.span_pixels <= 4 * m.span_writes
        and m.span_pixels <= 320 * m.spans
    ):
        raise ValueError(f"Inconsistent pixel commands at frame {frame}")


def summarize(m):
    def cpu_time(clocks):
        return f"{clocks / (65_000 * m.frame):.3f} ms/frame ({clocks / m.cpu:.2%})"

    waits = wait_clocks(m)
    print(
        f"  CPU waits for FIFO space {cpu_time(m.fifo_wait)}, busy fences {cpu_time(m.fence_wait)}, "
        f"combined {cpu_time(m.fifo_wait + m.fence_wait)}"
    )
    print(
        f"  PRESENT before acceptance {cpu_time(m.present_wait)}, "
        f"snapshot pending {cpu_time(m.present_copy)}. Total wait {cpu_time(waits)}, "
        f"CPU time outside these waits {cpu_time(m.cpu - waits)}"
    )
    print(
        f"  Active graphics edges during fences, spans {m.fence_span:,}, columns {m.fence_column:,}"
    )
    print(
        f"  {m.gfx:,} graphics edges, busy {busy(m) / m.gfx:.2%}, setup {m.setup / m.gfx:.2%}, "
        f"pixel {m.pixel / m.gfx:.2%}, overlap {m.both / m.gfx:.2%}"
    )
    print(
        f"  TP1 SRAM grants {m.grants:,} ({m.grants / m.gfx:.2%} of graphics edges, "
        f"{65 * m.grants / m.cpu:.2f} million/s), "
        f"setup reads {m.setup_reads:,}, texels {m.texels:,}, refill {m.refill:,}, "
        f"writes {m.column_writes + m.span_writes:,}"
    )
    print(
        f"  While busy, granted {m.grants / busy(m):.2%}, denied {m.denied:,} "
        f"({m.denied / busy(m):.2%}). Setup lost SRAM arbitration to pixels on {m.setup_wait:,} edges."
    )
    print(
        f"  STATUS reads {m.status:,} ({m.status_busy:,} busy), graphics edges with "
        f"setup FIFO full {m.setup_full:,}, pixel FIFO full {m.pixel_full:,}, "
        f"blocked MMIO {m.mmio_stall:,}"
    )
    print(
        f"  {m.columns:,} columns, {m.column_pixels:,} pixels, {m.column_writes:,} writes. "
        f"{m.spans:,} spans, {m.span_pixels:,} pixels, {m.span_writes:,} writes."
    )


def report(frames, metrics, expected=None):
    result = frame_times.report(frames, expected)
    frames.seek(0)
    rows = csv.reader(metrics, strict=True)
    if next(rows, None) != list(Metrics._fields):
        raise ValueError("Unexpected graphics metrics header")
    samples = []
    late = []
    late_outside_waits = 0
    for marker, row in zip_longest(csv.DictReader(frames), rows):
        if marker is None or row is None:
            raise ValueError("Frame and graphics metrics counts differ")
        frame = int(marker["frame"])
        if len(row) != len(Metrics._fields) or not all(value.isdecimal() for value in row):
            raise ValueError(f"Invalid graphics metrics at frame {frame}")
        m = Metrics(*map(int, row))
        if int(marker["cpu_hz"]) != 65_000_000 or (m.frame, m.cpu, m.retired) != (
            frame,
            int(marker["uart_clocks"]),
            int(marker["retired"]),
        ):
            raise ValueError(f"Graphics metrics do not match the 65 MHz trace at frame {frame}")
        if frame == 1:
            lcd = bool(marker["spi_clocks"])
            if any(m[3:]):
                raise ValueError("Expected zero activity at marker 1")
        else:
            delta = difference(samples[-1], m)
            check_interval(frame, delta)
            if (delta.present_wait or delta.present_copy) and not marker["spi_clocks"]:
                raise ValueError(f"Headless PRESENT wait at frame {frame}")
            # A counterfactual with all other work held fixed. On the LCD,
            # UART polling intervals and SPI frame boundaries differ.
            if not lcd and delta.cpu * 35 > 65_000_000:
                late.append(delta)
                if (delta.cpu - wait_clocks(delta)) * 35 > 65_000_000:
                    late_outside_waits += 1
            # Five graphics edges per 13 CPU clocks. Allow one edge of
            # phase uncertainty per interval and since the first marker.
            for interval in (delta, difference(samples[0], m)):
                if abs(interval.gfx * 13 - interval.cpu * 5) > 13:
                    raise ValueError(f"Graphics clock mismatch at frame {frame}")
        samples.append(m)

    print("TP1 activity at 25 MHz graphics between UART markers")
    print(f"Frames 2-{len(samples)}")
    summarize(difference(samples[0], samples[-1]))
    if not lcd:
        if late:
            # Weight intervals by elapsed cycles, just as for the full replay.
            total = Metrics(*map(sum, zip(*late)))
            peak = max(busy(m) / m.gfx for m in late)
            print(
                f"  Late intervals ({len(late)}), busy {busy(total) / total.gfx:.2%} "
                f"(peak {peak:.2%}), CPU waits {wait_clocks(total) / total.cpu:.2%}."
            )
        print(
            f"  Subtracting FIFO and busy fence waits from each interval leaves "
            f"{late_outside_waits:,} over the 35 Hz budget with all other work fixed."
        )
    if len(samples) >= 4100:
        print("Frames 4001-4100")
        summarize(difference(samples[3999], samples[4099]))
    i = max(range(1, len(samples)), key=lambda i: samples[i].cpu - samples[i - 1].cpu)
    print(f"Slowest CPU interval at frame {samples[i].frame}")
    summarize(difference(samples[i - 1], samples[i]))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("frames", type=Path)
    parser.add_argument("metrics", type=Path)
    args = parser.parse_args()
    try:
        with (
            args.frames.open(encoding="ascii", newline="") as frames,
            args.metrics.open(encoding="ascii", newline="") as metrics,
        ):
            report(frames, metrics)
    except (OSError, ValueError, csv.Error) as error:
        parser.exit(1, f"Cannot report {args.metrics} ({error})\n")
