"""Load a linked RD32IMD image into DDR3 and verify the on-chip pixel buffer."""

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
from functools import partial
import hashlib
from pathlib import Path
import struct
import subprocess
import sys
import time

import bringup
import pixels
import results


BLOCK_BYTES = 4096
MAX_BYTES = 8 * 1024 * 1024
COUNTERS = (
    "clocks",
    "retired",
    "i_ddr_requests",
    "i_refills",
    "i_wait_cycles",
    "d_ddr_requests",
    "d_refills",
    "d_wait_cycles",
)


def smoke_frame():
    return bytes(
        (x + 17 * y + (x >> 8)) & 255 for y in range(pixels.HEIGHT) for x in range(pixels.WIDTH)
    )


def bars_frame():
    # Eight 40-pixel bars and an outlined square at the upper left.
    row = b"".join(bytes([index]) * 40 for index in range(8))
    frame = bytearray(row * pixels.HEIGHT)
    for y in range(16):
        start = y * pixels.WIDTH
        frame[start : start + 16] = b"\x07" * 16
        if 4 <= y < 12:
            frame[start + 4 : start + 12] = bytes(8)
    return bytes(frame)


def send(port, data):
    if port.write(data) != len(data):
        raise RuntimeError(f"Short UART write on {port.name}. Reset before retrying.")


GAME_RECOVERY = (
    "Check DDR calibration (LD4), reset release (LD5) and UART baud. "
    "LD7 lit means CPU halted. A dark LD7 is inconclusive. "
    "Press red RESET before retrying."
)


def receive(port, size, stage):
    data = port.read(size)
    if len(data) != size:
        raise RuntimeError(
            f"{stage} received {len(data)} of {size} bytes on {port.name}. {GAME_RECOVERY}"
        )
    return data


def expect(port, expected, stage):
    reply = receive(port, len(expected), stage)
    if reply != expected:
        raise RuntimeError(f"{stage} expected {expected!r}, got {reply!r}. Reset before retrying.")


def wait_for_boot(port):
    # JP2 may have reset the board on open. A probe sent before calibration
    # completes disappears. Only retry silence, never a partial response or
    # a packet that could already have changed the bootloader state.
    port.timeout = 0.5
    for _ in range(10):
        send(port, b"?")
        reply = port.read(5)
        if reply == b"BOOT\n":
            return
        if reply:
            raise RuntimeError(f"Boot ROM returned {reply!r}. Reset before retrying.")
    raise RuntimeError(f"Boot ROM did not respond. {GAME_RECOVERY}")


def upload(port, payload, digest):
    # The ROM copies each packet from scratchpad to DDR while the host waits.
    # Sending another packet early can overrun the one-byte UART receiver.
    send(port, b"L" + struct.pack("<II", len(payload), digest))
    expect(port, b"<", "Load header")
    for offset in range(0, len(payload), BLOCK_BYTES):
        send(port, payload[offset : offset + BLOCK_BYTES])
        expect(port, b".", f"Load block at byte {offset}")
        if (offset + BLOCK_BYTES) % (1024 * 1024) == 0:
            print(f"Uploaded {(offset + BLOCK_BYTES) // (1024 * 1024)} MiB", flush=True)
    print("Waiting for DDR readback", flush=True)
    port.timeout = 60
    expect(port, b"V", "DDR readback")
    actual = int.from_bytes(receive(port, 4, "DDR digest"), "little")
    if actual != digest:
        raise RuntimeError(f"DDR digest mismatch. Expected {digest:08x}, got {actual:08x}")
    send(port, b"G")
    expect(port, b"+", "Execute")


@contextmanager
def launch(port, guest):
    """Hand the serial port to the guest only after ROM readback succeeds."""
    old_timeout = port.timeout
    try:
        # Opening channel B can reset the board via JP2.
        time.sleep(0.25)
        port.reset_input_buffer()
        wait_for_boot(port)
        port.timeout = 5
        print(f"Sending {len(guest.payload):,} bytes on {port.name}", flush=True)
        start = time.monotonic()
        upload(port, guest.payload, guest.digest)
        launched = time.monotonic()
        print(f"DDR verified ({guest.digest:08x})", flush=True)
        port.timeout = 30
        yield launched - start, launched
    finally:
        port.timeout = old_timeout


def collect(port, reference, marker):
    send(port, b"m")
    raw = receive(port, 4 * len(COUNTERS), "Performance counters")
    counters = dict(zip(COUNTERS, struct.unpack("<8I", raw)))
    print(f"Guest counters {counters}", flush=True)
    send(port, b"r")
    frame = receive(port, pixels.PIXELS, "Framebuffer")
    # A repeated marker also detects an overlong response without racing USB.
    send(port, b"?")
    expect(port, marker, "End of framebuffer")
    if frame != reference:
        first = next(i for i, pair in enumerate(zip(frame, reference)) if pair[0] != pair[1])
        y, x = divmod(first, pixels.WIDTH)
        raise RuntimeError(
            f"Framebuffer mismatch at ({x}, {y}). Expected {reference[first]}, got {frame[first]}"
        )
    if not counters["clocks"] or not counters["retired"] or not counters["i_ddr_requests"]:
        raise RuntimeError(f"Missing DDR execution counters {counters}")
    return frame, counters


class Guest:
    """Freeze the image used for both the identity check and the transfer."""

    def __init__(self, image, expected_sha=None):
        data = image.read_bytes()
        if not 0 < len(data) <= MAX_BYTES:
            raise ValueError(f"Image size must be 1 to {MAX_BYTES} bytes")
        sha = hashlib.sha256(data).hexdigest()
        if expected_sha is not None and sha != expected_sha:
            raise ValueError(f"Guest differs from the pinned image for {image.name}")
        self.identity = dict(image=image.name, image_sha256=sha, image_bytes=len(data))
        self.payload = data + bytes(-len(data) % 4)
        self.digest = pixels.digest(self.payload)


def run(port, image, expected, out, *, hardware=None, **options):
    """Use an already open UART to verify a native frame or a known pattern."""
    return prepare(Guest(image), expected, out, **options)(port, hardware)


def prepare(guest, expected, out, *, ask_panel=False, bars=False):
    if bars:
        marker, reference = b"BARS\n", bars_frame()
    elif expected is None:
        marker, reference = b"SMOK\n", smoke_frame()
    else:
        marker, reference = b"E1M1\n", expected.read_bytes()
    if len(reference) != pixels.PIXELS:
        raise ValueError(f"Expected {pixels.PIXELS} raw reference bytes, got {len(reference)}")

    return partial(transfer, guest, reference, marker, out, ask_panel, bars)


def transfer(guest, reference, marker, out, ask_panel, bars, port, hardware):
    with results.Run(out, hardware, ask_panel=ask_panel) as run:
        run.metadata.update(guest.identity)
        with launch(port, guest) as (load_seconds, launched):
            print(f"Waiting for {marker.strip()!r}", flush=True)
            port.timeout = 300
            expect(port, marker, "Guest")
            ready = time.monotonic()
            port.timeout = 30
            frame, counters = collect(port, reference, marker)

        report = {
            "utc": datetime.now(timezone.utc).isoformat(),
            "uart": port.name,
            "baud": port.baudrate,
            "padded_word_digest": f"{guest.digest:08x}",
            "load_and_verify_s": load_seconds,
            "launch_to_marker_s": ready - launched,
            "counters": counters,
            "cpi": counters["clocks"] / counters["retired"],
            "frame_sha256": hashlib.sha256(frame).hexdigest(),
            "width": pixels.WIDTH,
            "height": pixels.HEIGHT,
        }
        if bars:
            report.update(lcd_mode="classic", lcd_speed="slow")
            print(
                "Check the LCD for white, yellow, cyan, green, magenta, red, blue and black "
                "bars with a black square and white center at the upper left."
            )
        run.publish(report, {"frame.idx": frame})
    receipt = run.path / "result.json"
    print(f"Verified {len(frame):,} index bytes. Saved {receipt}", flush=True)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", required=True, type=Path, help="raw DDR-linked .bin")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--expected", type=Path, help="native first E1M1 frame.idx")
    mode.add_argument("--smoke", action="store_true", help="verify the smoke pattern")
    parser.add_argument("--serial", help="USB serial of the Arty A7-100T")
    parser.add_argument("--port", help="UART B device on the selected board")
    parser.add_argument("--baud", type=int, default=500000)
    parser.add_argument("--out", type=Path, help="default is the image's hardware/ directory")
    args = parser.parse_args()

    from serial import Serial
    from serial.tools.list_ports import comports

    serial = bringup.select_board(bringup.loader("--scan-usb"), args.serial)
    path = bringup.uart_port(comports(), serial, args.port)
    if not path:
        raise RuntimeError("Cannot identify the selected Arty's UART B")
    with Serial(path, args.baud, timeout=5, write_timeout=5, exclusive=True) as port:
        run(port, args.image, args.expected, args.out or args.image.parent / "hardware")


if __name__ == "__main__":
    try:
        main()
    except (ImportError, OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"E1M1 transfer failed. {error}")
