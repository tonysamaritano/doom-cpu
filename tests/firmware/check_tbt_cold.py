"""Boot the two-record TBT slot with both Ethernet clocks stopped."""

import csv
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, startup, symbols_for
from check_tbt import hangar, reference, series


def boot(root, slot, pins, *extra, cycles=900000000, card=None):
    target = "arty-storage-tft-sim" if card else "arty-flash-stream-tft-sim"
    run = subprocess.run(
        [
            root / target / "app/arty_game_sim",
            *(["--sd", card, "--meter-fixture"] if card else []),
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
        panel(trace) == [startup("tft"), reference(preview)["bad-data"]],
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
    progress = [startup("tft"), *series(pages, "boot")]
    require(frames[: len(progress)] == progress, "Missing boot progress")
    opening = [pages["play"], *hangar(pages), OPENING["tft"]]
    frames = frames[len(progress) :]
    require(
        frames[: len(opening)] == opening and len(set(frames[len(opening) - 1 :])) > 1,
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


def library(dump, root, slot, wad):
    from check_tbt_catalog import populate

    pc = symbols_for(dump, slot.with_name("nuttx-library-cold.bin"))("remote_command")
    with tempfile.TemporaryDirectory(dir=slot.parent) as tmp:
        pins, card, trace = (Path(tmp) / name for name in ("pins", "sd", "events"))
        populate(card, wad)
        pins.write_text("initial 128\n")
        uart = boot(root, slot, pins, "--stop-on-line", "RECOVERY", cycles=2000000, card=card)
        require(b"RECOVERY" in uart and b"TBT 0" not in uart, "SW3 recovery failed")
        pins.write_text(f"initial 0\nafter {PROMPT.hex()}\n16500000 1\n21000000 0\n")
        uart = boot(
            root,
            slot,
            pins,
            "--events",
            trace,
            pc,
            "--frame-pc",
            pc,
            "--stop-after-frames",
            "6",
            cycles=1250000000,
            card=card,
        )
        require(uart.startswith(b"FLASH OK\nTBT 0\r\n"), "Expected SPI boot")
        require(0 <= uart.find(b"SD index 4") < uart.find(PROMPT), "Missing boot catalog")
        require(b"TBT GAME" in uart and b"ST_Init:" in uart, "No built-in game")
        require(OPENING["tft"] in panel(trace), "Wrong opening from flash")


if __name__ == "__main__":
    if sys.argv[1] == "--library":
        library(*map(Path, sys.argv[2:]))
        sys.exit()
    dump, root, slot, preview = map(Path, sys.argv[1:])
    address = symbols_for(dump, slot.with_name("nuttx-tbt-cold.bin"))
    with tempfile.TemporaryDirectory(dir=slot.parent) as tmp:
        recovery(address, root, slot, preview, Path(tmp))
        launch(address, root, slot, preview, Path(tmp))
