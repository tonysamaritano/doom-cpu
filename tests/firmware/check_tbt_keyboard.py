"""Send INP1 keyboard taps over MII, including a save between two pictures."""

import csv
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, network, symbols_for
from check_tbt_rejoin import mirrored
from check_tbt_storage import fat32


def play(viewer):
    viewer.ping()
    viewer.connect(split=True)
    # Every key starts and ends between samples. Hold Fire, Forward
    # and a turn across Home first to check the handoff.
    taps = iter((7, 4, 4, 4, 13, 13, 13))  # Escape, Down x3, Enter x3.
    held = toggles = quiet = 0
    opening = False
    deadline = None
    for seq in range(7000):
        packet = b""
        if not viewer.part and viewer.panels[-1] == OPENING["tft"] and not opening:
            opening = True
            held = 0
            deadline = len(viewer.frames) + 4
        if not opening and viewer.frames:
            held = toggles = 5
        if deadline and len(viewer.frames) >= deadline:
            key = next(taps, None)
            if key is None:
                return
            toggles ^= 1 << key
            deadline = len(viewer.frames) + 5
            packet = viewer.input(seq, held, toggles, yaw=700)
        elif seq % 51 == 0 or quiet >= 6:
            packet = viewer.input(seq, held, toggles, yaw=700 if viewer.frames else 0)
        if packet:
            quiet = 0
        if not viewer.step(packet):
            quiet += 1
        require(not viewer.fin, "Lost viewer while saving")
    raise AssertionError("No game or save over the viewer")


def check(dump, root, guest):
    symbol = symbols_for(dump, guest)
    names = ("launcher_wait", "M_SaveSelect", "archive_save", "volume_save", "image_compare")
    pcs = list(map(symbol, names))
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, card, trace = [Path(tmp) / n for n in ("pins", "sd", "panel.csv")]
        fat32(card)
        pins.write_text(f"initial 0\nafter {PROMPT.hex()}\n62000000 1\n67000000 0\n")
        runner = root / "arty-storage-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        options = ["--sd", card, "--meter-fixture", "--flash", guest]
        with network(
            guest, runner, rom, trace, pcs, "tft", pins=pins, options=options, cycles=500000000
        ) as viewer:
            play(viewer)
        with trace.open() as stream:
            rows = list(csv.DictReader(stream))
    mirrored(rows, viewer)
    # MII mode takes over from the UART dialog. Trace the release
    # guest through the write and readback instead of relying on text.
    calls = [int(row["pc"]) for row in rows if row["event"] == "retire"]
    require(calls == [int(pc, 16) for pc in pcs], "Unexpected menu actions")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
