"""Time batches of indexed SRAM writes between UART markers on the Arty."""

from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
from statistics import median
from struct import iter_unpack
import time

import results


TARGETS = Path(__file__).resolve().parents[2] / "build/targets"
WIDTH, HEIGHT = 320, 200
PIXELS = WIDTH * HEIGHT
# Separate the two identical textured results with a different SRAM pattern.
# Each batch lasts several seconds to reduce sensitivity to USB buffering.
MODES = {
    "W": ("packed words", 16384),
    "S": ("textured spans", 512),
    "B": ("bytes", 512),
    "C": ("textured columns", 512),
}
TP1_MODES = {"P": ("TP1 planes", 2048), "W": ("TP1 walls", 2048)}


def reference(mode, frame):
    if mode == "W":
        return bytes(i ^ (frame & 255) for i in range(4)) * (PIXELS // 4)
    if mode == "B":
        return bytes((i + frame) & 255 for i in range(PIXELS))
    if mode not in ("S", "C"):
        raise ValueError(f"Unknown pixel mode {mode}")
    image = bytearray(PIXELS)
    for y in range(HEIGHT):
        for x in range(WIDTH):
            texel = (13 * (x + 3 * y + frame) + 17) & 255
            image[y * WIDTH + x] = 0 if texel < 32 else (7 * texel + 23) & 255
    return bytes(image)


def tp1_reference(mode, frame):
    """Sample the flat or wall directly in screen coordinates."""
    if mode not in TP1_MODES:
        raise ValueError(f"Unknown TP1 mode {mode}")
    image = bytearray(PIXELS)
    for y in range(HEIGHT):
        for x in range(WIDTH):
            if mode == "P":
                u = (frame + x * (y + 1)) & 63
                v = (y + 1) & 63
                texel = 13 * u + 17 * v + 29
            else:
                u, v = (frame + x) & 127, y & 127
                texel = 11 * u + 23 * v + 31
            image[y * WIDTH + x] = (7 * texel + 23) & 255
    return bytes(image)


def digest(image):
    # The ROM mixes complete little-endian words, not individual bytes.
    h = 2166136261
    for (word,) in iter_unpack("<I", image):
        h = ((h ^ word) * 16777619) & 0xFFFFFFFF
    return h


def expect(port, expected):
    received = port.read(len(expected))
    if received != expected:
        raise RuntimeError(f"Expected {expected!r} on {port.name}, got {received!r}")


def trial(port, mode, passes, checksum, clock_mhz, pixels_per_clock):
    command = mode.encode("ascii")
    port.write(command)
    expect(port, command)
    start = time.perf_counter_ns()
    expect(port, b".")
    elapsed = time.perf_counter_ns() - start
    # USB buffering can deliver both markers together. Even with store
    # combining TP1 must read one texel per pixel through the SRAM port.
    if elapsed * clock_mhz * pixels_per_clock < passes * PIXELS * 1000:
        raise RuntimeError(f"Implausible {mode} marker interval of {elapsed} ns")
    expect(port, passes.to_bytes(2, "little"))
    expect(port, checksum.to_bytes(4, "little"))
    return elapsed


def readback(port, mode, expected):
    port.write(b"r")
    image = port.read(PIXELS)
    if len(image) != PIXELS or port.in_waiting:
        raise RuntimeError(
            f"Expected exactly {PIXELS} bytes from {mode}, got {len(image)} plus {port.in_waiting} buffered"
        )
    if image != expected:
        offset = next(i for i, b in enumerate(image) if b != expected[i])
        raise RuntimeError(
            f"{mode} mismatch at ({offset % WIDTH}, {offset // WIDTH}), "
            f"expected {expected[offset]}, got {image[offset]}"
        )
    return image


def summarize(intervals, passes):
    batch_ns = median(intervals)
    frame_ms = batch_ns / (passes * 1e6)
    return {
        "frames_per_trial": passes,
        "elapsed_ns": intervals,
        "median_elapsed_ns": batch_ns,
        "median_ms_per_frame": frame_ms,
        "min_ms_per_frame": min(intervals) / (passes * 1e6),
        "max_ms_per_frame": max(intervals) / (passes * 1e6),
        "MPix_s": PIXELS / (frame_ms * 1000),
        "passes_s": 1000 / frame_ms,
        "percent_35_hz": frame_ms * 3.5,
        "percent_60_hz": frame_ms * 6,
    }


def run(port, count=None, *, tp1=False, hardware=None):
    trials = 3 if count is None else count
    target = TARGETS / ("arty-a7-100t-tp1" if tp1 else "arty-a7-100t-pixels")
    if hardware is None:
        bit = target / f"{target.name}.bit"
        hardware = {
            "target": target.name,
            "bit_sha256": hashlib.sha256(bit.read_bytes()).hexdigest(),
            "clocks_mhz": json.loads((target / "route.json").read_text())["fmax"],
            "programming_verified": False,
        }
    out = target / "benchmark"
    with results.Run(out, hardware) as run:
        constraint = hardware["clocks_mhz"]["clk"]["constraint"]
        report, frames = measure(port, trials, tp1, constraint)
        run.publish(report, frames)
    for result in report["modes"].values():
        print(
            f"{result['name']} median {result['median_ms_per_frame']:.3f} ms/pass "
            f"({result['min_ms_per_frame']:.3f}–{result['max_ms_per_frame']:.3f}), "
            f"{result['MPix_s']:.2f} MPix/s, {result['passes_s']:.2f} passes/s, "
            f"{result['percent_35_hz']:.1f}% of 35 Hz or {result['percent_60_hz']:.1f}% of 60 Hz"
        )
    print(f"Saved verified frames and {out / 'receipt.json'}")


def measure(port, trials, tp1, constraint):
    modes = TP1_MODES if tp1 else MODES
    render = tp1_reference if tp1 else reference
    report = {
        "utc": datetime.now(timezone.utc).isoformat(),
        "uart": port.name,
        "clock_constraint_mhz": constraint,
        "width": WIDTH,
        "height": HEIGHT,
        "timing": "Host elapsed time between UART markers, including USB timing variation",
        "modes": {},
    }
    # Opening UART B can reset the board through JP2.
    time.sleep(0.15)
    port.reset_input_buffer()
    port.write(b"?")
    expect(port, b"TP1\n" if tp1 else b"PIX1\n")
    previous = port.timeout
    frames = {}
    try:
        port.timeout = 20
        for mode, (name, passes) in modes.items():
            print(f"Timing {name} over {trials} batches of {passes} frames", flush=True)
            expected = render(mode, passes - 1)
            checksum = digest(expected)
            pixels_per_clock = 4 if not tp1 and mode == "W" else 1
            intervals = [
                trial(port, mode, passes, checksum, constraint, pixels_per_clock)
                for _ in range(trials)
            ]
            frame = readback(port, mode, expected)
            frames[f"{mode}.bin"] = frame
            report["modes"][mode] = {
                "name": name,
                "final_word_digest": f"{checksum:08x}",
                "frame_sha256": hashlib.sha256(frame).hexdigest(),
                **summarize(intervals, passes),
            }
    finally:
        port.timeout = previous

    return report, frames
