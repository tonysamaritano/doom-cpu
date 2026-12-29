"""Boot the two-record TBT slot with both Ethernet clocks stopped."""

import csv
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import require
from check_stream import OPENING, startup, symbols_for
from check_tbt import hangar, reference


def boot(root, slot, pins, *extra, cycles=900000000):
    run = subprocess.run(
        [
            root / "arty-flash-stream-tft-sim/app/arty_game_sim",
            "--flash",
            slot,
            "--mii-off",
            "--console",
            "--pins",
            pins,
            *extra,
            "--cycles",
            str(cycles),
        ],
        cwd=root / "arty-flash-rom",
        stdout=subprocess.PIPE,
        check=True,
    )
    print(run.stdout.decode("ascii", "replace"), flush=True)
    return run.stdout


def recovery(address, root, slot, preview, work):
    pins = work / "switches"
    pins.write_text("initial 128\n")
    uart = boot(root, slot, pins, "--stop-on-line", "RECOVERY", cycles=2000000)
    require(uart.startswith(b"RECOVERY\n"), "SW3 failed")
    # Corrupt one word of simulated game data, leaving both headers and
    # the complete executable intact. SW2 must not bypass the readback.
    damaged = work / "damaged.bin"
    data = bytearray(slot.read_bytes())
    data[-1] ^= 1
    damaged.write_bytes(data)
    pins.write_text("initial 8\n")
    error = "Game data failed verification. Reset with SW3 for recovery."
    uart = boot(root, damaged, pins, "--stop-on-line", error + "\r")
    require(uart == b"FLASH OK\n" + error.encode() + b"\r\n", "Damaged data accepted")

    # Also check the operator-facing screen when the second record is missing.
    offset = 16 + struct.unpack_from("<I", data, 4)[0]
    data[offset : offset + 16] = bytes([255]) * 16
    damaged.write_bytes(data)
    pins.write_text("initial 0\n")
    trace = work / "failure.csv"
    boot(
        root,
        damaged,
        pins,
        "--events",
        trace,
        address("_start"),
        "--stop-on-line",
        error + "\r",
        cycles=160000000,
    )
    require(
        panel(trace) == [startup("tft"), reference(preview, cold=True)[-1]],
        "Missing recovery screen",
    )


def panel(trace):
    with trace.open() as file:
        return [int(row["value"]) for row in csv.DictReader(file) if row["event"] == "tft_end"]


def verify(uart, trace, preview):
    require(
        uart.startswith(b"FLASH OK\nTBT 0\r\n") and b"ST_Init: Init status bar." in uart,
        "Expected verified boot and E1M1",
    )
    pages = reference(preview)
    frames = panel(trace)
    print("Offline TFT", frames, flush=True)
    require(
        frames[0] == startup("tft")
        and frames[1:22] == reference(preview, cold=True)[:-1]
        and frames[1:22:5] == pages[9:14],
        "Missing boot progress",
    )
    opening = [pages[0], *hangar(pages), OPENING["tft"]]
    first_game = 21 + len(opening)
    require(
        frames[22 : first_game + 1] == opening and len(set(frames[first_game:])) > 1,
        "Expected Home, Hangar and E1M1 motion",
    )


def launch(address, root, slot, preview, work):
    pc = address("remote_command")
    pins = work / "buttons"
    trace = work / "events.csv"
    pins.write_text(f"initial 0\nafter {b'TBT 0'.hex()}\n6500000 1\n9400000 0\n")
    uart = boot(
        root, slot, pins, "--events", trace, pc, "--frame-pc", pc, "--stop-after-frames", "6"
    )
    verify(uart, trace, preview)


if __name__ == "__main__":
    dump, root, slot, preview = map(Path, sys.argv[1:])
    address = symbols_for(dump, slot.with_name("nuttx-tbt-cold.bin"))
    with tempfile.TemporaryDirectory(dir=slot.parent) as tmp:
        recovery(address, root, slot, preview, Path(tmp))
        launch(address, root, slot, preview, Path(tmp))
