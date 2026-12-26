"""Verify, time or play DEMO1 on the Arty."""

from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import struct
import time

import game
import pixels
import results


PINS = json.loads(
    (
        Path(__file__).resolve().parents[2] / "firmware/examples/doomgeneric/demo1-pins.json"
    ).read_text()
)
TICS = 5026
CPU_HZ = 65_000_000
CHECKPOINTS = (1, 40)
DONE = b"DONE\n"
# The two low config bits select the window. The next two select SCLK.
LCD_MODES = {"classic": 0, "native": 1, "small": 2, "crop": 3}
LCD_SPEEDS = {"slow": 0, "medium": 1, "fast": 2}


def references(directory, frames):
    hashes = (directory / "hashes.bin").read_bytes()
    if len(hashes) != TICS * 4:
        raise ValueError(f"Expected {TICS} native DEMO1 word digests")
    if hashlib.sha256(hashes).hexdigest() != PINS["native"]["hashes.bin"]:
        raise ValueError("Changed native DEMO1 digest stream")
    digests = struct.unpack(f"<{TICS}I", hashes)
    snapshots = {}
    for number in sorted({*CHECKPOINTS, frames}):
        image = (directory / f"frame-{number}.idx").read_bytes()
        if len(image) != pixels.PIXELS or pixels.digest(image) != digests[number - 1]:
            raise ValueError(f"Invalid native reference for frame {number}")
        if hashlib.sha256(image).hexdigest() != PINS["native"][f"frame-{number}.idx"]:
            raise ValueError(f"Changed native checkpoint for frame {number}")
        snapshots[number] = image
    return digests, snapshots


def read_frame(port, out, number, expected, failure=None):
    game.send(port, b"r")
    frame = game.receive(port, pixels.PIXELS, f"Frame {number} readback")
    if expected is not None and frame != expected:
        offset = next(i for i, (a, b) in enumerate(zip(frame, expected)) if a != b)
        y, x = divmod(offset, pixels.WIDTH)
        failure = f"pixel ({x}, {y}) expected {expected[offset]}, got {frame[offset]}"
    if failure:
        out.mkdir(parents=True, exist_ok=True)
        dump = out / f"mismatch-{number}.idx"
        dump.write_bytes(frame)
        raise RuntimeError(f"Frame {number} mismatch, {failure}. Saved {dump}")
    return frame


def read_frame_clocks(port, frames):
    def read_samples():
        game.send(port, b"t")
        game.expect(port, b"CLK" + struct.pack("<H", frames), "Frame clock header")
        return game.receive(port, frames * 4, "Frame clock samples")

    raw = read_samples()
    stats = frame_stats(raw, frames, port.baudrate, port.timeout)
    # A flipped bit can move time between adjacent frames without changing
    # elapsed time. Both reads come after the last marker.
    if read_samples() != raw:
        raise RuntimeError("Frame clock readbacks differ")
    return raw, stats


def frame_stats(raw, frames, baud, timeout):
    if len(raw) != frames * 4:
        raise ValueError("Incorrect frame clock sample count")
    samples = struct.unpack(f"<{frames}I", raw)
    # The counter wraps after 66 s. Each marker must arrive within the
    # 30 s UART timeout, so successive samples can cross at most one wrap.
    # At least one 8N1 byte must drain between samples on the single-byte TX queue.
    intervals = []
    for i in range(1, frames):
        clocks = (samples[i] - samples[i - 1]) & 0xFFFFFFFF
        if clocks * baud < 10 * CPU_HZ or clocks > timeout * CPU_HZ:
            raise RuntimeError(f"Invalid frame {i + 1} interval of {clocks} clocks")
        intervals.append(clocks)

    total = sum(intervals)
    n = len(intervals)
    ordered = sorted(intervals)
    worst = ordered[-1]
    ms = 1000 / CPU_HZ
    # Nearest ranks, and frame 1 supplies the starting sample.
    return {
        "sha256": hashlib.sha256(raw).hexdigest(),
        "cpu_hz": CPU_HZ,
        "total_clocks": total,
        "fps": n * CPU_HZ / total,
        "mean_ms": total * ms / n,
        "p95_ms": ordered[(95 * n - 1) // 100] * ms,
        "p99_ms": ordered[(99 * n - 1) // 100] * ms,
        "worst_frame": intervals.index(worst) + 2,
        "worst_ms": worst * ms,
        "late_frames": sum(clocks * 35 > CPU_HZ for clocks in intervals),
    }


def check_duration(stats, elapsed):
    # Same first and last markers. Allow USB jitter and modest host clock skew.
    seconds = stats["total_clocks"] / stats["cpu_hz"]
    if (
        not math.isfinite(elapsed)
        or elapsed <= 0
        or abs(seconds - elapsed) > 0.020 + 0.01 * elapsed
    ):
        raise RuntimeError(f"Frame clocks span {seconds:.6f} s but host measured {elapsed:.6f} s")


def lcd_prefix(mode, speed):
    if mode not in LCD_MODES or speed not in LCD_SPEEDS:
        raise ValueError("Expected a supported LCD mode and speed")
    print(f"LCD window {mode}, SPI speed {speed}", flush=True)
    return bytes([LCD_MODES[mode] | (LCD_SPEEDS[speed] << 2)])


def read_guest(image, variant):
    return game.Guest(image, PINS["guests"][variant])


@contextmanager
def launch(port, payload, digest):
    """Upload and verify DDR, then hand the UART to the guest."""
    old_timeout = port.timeout
    try:
        time.sleep(0.25)
        port.reset_input_buffer()
        game.wait_for_boot(port)
        port.timeout = 5
        print(f"Sending {len(payload):,} bytes on {port.name}", flush=True)
        start = time.monotonic()
        game.upload(port, payload, digest)
        load_seconds = time.monotonic() - start
        print(f"DDR verified ({digest:08x})", flush=True)
        port.timeout = 30
        game.expect(port, b"DEMO1\n", "Guest")
        yield load_seconds
    finally:
        port.timeout = old_timeout


def play(port, image, lcd_mode):
    """Start standalone playback without a benchmark or a host readback."""
    prepare_play(read_guest(image, "LCD"), lcd_mode)(port, None)


def prepare_play(guest, lcd_mode):
    prefix = lcd_prefix(lcd_mode, "fast")

    def start(port, hardware):
        with launch(port, guest.payload, guest.digest):
            game.send(port, prefix + b"P")
            game.expect(port, b"PLAY\n", "Playback start")
        print("DEMO1 is playing at full speed. Press BTN0 to restart at any time.", flush=True)

    return start


def playback(port, out, frames, timed, digests, snapshots, prefix, frame_clocks):
    game.send(port, prefix + struct.pack("<cH", b"T" if timed else b"V", frames))
    checked = bytearray()
    raw_frames = {}
    for number in range(1, frames + 1):
        game.expect(port, struct.pack("<cH", b"F", number), f"Frame {number}")
        if timed:
            # Measure complete marker to complete marker. Only the guest
            # transmits during these intervals. There is no host pacing.
            if number == 1:
                start = time.monotonic()
            elif number == frames:
                elapsed = time.monotonic() - start
                if not math.isfinite(elapsed) or elapsed <= 0:
                    raise RuntimeError("Nonpositive DEMO1 playback interval")
        else:
            raw = game.receive(port, 4, f"Frame {number} digest")
            actual = int.from_bytes(raw, "little")
            expected = digests[number - 1]
            if actual != expected:
                # The guest holds this frame until the host acknowledges it.
                read_frame(
                    port,
                    out,
                    number,
                    snapshots.get(number),
                    f"digest expected {expected:08x}, got {actual:08x}",
                )
            checked.extend(raw)
            if number in CHECKPOINTS:
                raw_frames[number] = read_frame(port, out, number, snapshots[number])
            game.send(port, b".")
        if number % 250 == 0:
            print(f"DEMO1 frame {number:,} of {frames:,}", flush=True)

    game.expect(port, DONE, "Playback completion")
    files = {}
    summary = {}
    if frame_clocks:
        files["frame_clocks.bin"], summary["frame_clocks"] = read_frame_clocks(port, frames)
    raw_frames[frames] = read_frame(port, out, frames, snapshots[frames])
    game.send(port, b"?")
    game.expect(port, DONE, "End of framebuffer")

    if frame_clocks:
        try:
            check_duration(summary["frame_clocks"], elapsed)
        except RuntimeError:
            out.mkdir(parents=True, exist_ok=True)
            (out / "frame_clocks.bin").write_bytes(files["frame_clocks.bin"])
            raise
    summary.update(
        frames=frames,
        verified_digests=len(checked) // 4,
        raw_frames=sorted(raw_frames),
        frame_sha256=hashlib.sha256(raw_frames[frames]).hexdigest(),
    )
    if timed:
        summary.update(measured_intervals=frames - 1, elapsed_s=elapsed, fps=(frames - 1) / elapsed)
    else:
        summary["digests_sha256"] = hashlib.sha256(checked).hexdigest()
    for number, raw in raw_frames.items():
        name = "frame.idx" if number == frames else f"frame-{number}.idx"
        files[name] = raw
    return summary, files


def run(port, image, reference, out, *, hardware=None, **options):
    variant = "LCD" if options.get("lcd_mode") is not None else "TP1"
    return prepare(read_guest(image, variant), reference, out, **options)(port, hardware)


def prepare(
    guest,
    reference,
    out,
    *,
    ask_panel=False,
    timed=False,
    frame_clocks=False,
    frames=TICS,
    lcd_mode=None,
    lcd_speed=None,
):
    """Upload the DDR guest and record one verified or timed DEMO1 run."""
    if frames not in (40, TICS):
        raise ValueError(f"DEMO1 supports 40 or {TICS} frames")
    if frame_clocks and (not timed or lcd_mode is not None or lcd_speed is not None):
        raise ValueError("Frame clocks require timed headless TP1 playback")
    prefix = b""
    if lcd_mode is not None or lcd_speed is not None:
        prefix = lcd_prefix(lcd_mode, lcd_speed)
        out = out / f"{lcd_mode}-{lcd_speed}"
    digests, snapshots = references(reference, frames)
    mode = "timed" if timed else "verify"
    out = out / (mode if frames == TICS else f"{mode}-{frames}")

    def transfer(port, hardware):
        payload, digest = guest.payload, guest.digest
        with results.Run(out, hardware, ask_panel=ask_panel) as run:
            run.metadata.update(guest.identity)
            with launch(port, payload, digest) as load_seconds:
                print(f"Starting DEMO1 {mode}, {frames:,} frames", flush=True)
                report, files = playback(
                    port, run.path, frames, timed, digests, snapshots, prefix, frame_clocks
                )

            report.update(
                utc=datetime.now(timezone.utc).isoformat(),
                uart=port.name,
                baud=port.baudrate,
                mode=mode,
                padded_word_digest=f"{digest:08x}",
                load_and_verify_s=load_seconds,
                width=pixels.WIDTH,
                height=pixels.HEIGHT,
            )
            if prefix:
                report.update(lcd_mode=lcd_mode, lcd_speed=lcd_speed)
            run.publish(report, files)
        receipt = run.path / "result.json"
        if timed:
            print(
                f"Host {frames - 1:,} intervals in {report['elapsed_s']:.3f} s, {report['fps']:.3f} fps"
            )
            if frame_clocks:
                stats = report["frame_clocks"]
                print(
                    f"FPGA {stats['total_clocks']:,} clocks, {stats['fps']:.3f} fps, "
                    f"mean {stats['mean_ms']:.3f} ms, p95 {stats['p95_ms']:.3f} ms, "
                    f"p99 {stats['p99_ms']:.3f} ms, worst frame {stats['worst_frame']} "
                    f"at {stats['worst_ms']:.3f} ms, {stats['late_frames']} over the 35 Hz budget"
                )
        else:
            print(f"Matched all {frames:,} native DEMO1 digests")
        print(f"Verified final frame. Saved {receipt}", flush=True)
        return report

    return transfer
