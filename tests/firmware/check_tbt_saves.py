"""Drive the stock game menus on the storage guest with disposable FAT32 media."""

import csv
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import symbols_for
from check_tbt_storage import fat32


def slots(root, guest):
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        card, dialog, pins = [Path(tmp) / n for n in ("sd", "dialog", "pins")]
        fat32(card)
        dialog.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        pins.write_text("initial 8\n")
        subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                "--sd",
                card,
                "--meter-fixture",
                "--flash",
                guest,
                "--mii-off",
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--stop-on-line",
                "Slot recovery OK\r",
                "--cycles",
                "500000000",
            ],
            cwd=root / "arty-console-preload-rom",
            check=True,
        )


def exercise(dump, root, guest):
    if guest.stem.endswith("-slots"):
        return slots(root, guest)
    symbol = symbols_for(dump, guest)
    names = {
        int(symbol(k), 16): k
        for k in (
            "M_SaveGame",
            "M_SaveSelect",
            "archive_save",
            "M_LoadSelect",
            "G_DoLoadGame",
            "P_UnArchivePlayers",
        )
    }
    start = b"ST_Init: Init status bar."
    steps = [
        (PROMPT, b"doom"),
        (b"SD saved slot", b"doom quit"),
        (b"TBT HOME", b"doom"),
        (b"SD loaded slot", b"doom quit"),
        (b"TBT HOME", b"echo DONE"),
    ]
    keyboard = guest.stem.endswith("-keyboard")
    edges = ["initial 0"]
    # SW3 opens the menu, SW1 moves down, BTN0 selects and confirms.
    for save in [] if keyboard else [True, False]:
        edges.append(f"after {start.hex()}")
        taps = [(32, 128), (40, 16), (48, 16)]
        if save:
            taps.append((56, 16))
        taps.extend([(64, 1), (109, 1)])
        if save:
            taps.append((117, 1))
        for t, key in taps:
            edges.extend([f"{t * 1000000} {key}", f"{(t + 4) * 1000000} 0"])
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, card, trace = [Path(tmp) / n for n in ("pins", "dialog", "sd", "trace")]
        fat32(card)
        pins.write_text("\n".join(edges) + "\n")
        dialog.write_text("".join(f"{a.hex()} {b.hex()}0d\n" for a, b in steps))
        run = subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                "--sd",
                card,
                "--meter-fixture",
                "--flash",
                guest,
                "--mii-off",
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--events",
                trace,
                ",".join(f"{pc:x}" for pc in names),
                "--stop-on-line",
                "DONE\r",
                "--cycles",
                "650000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        with trace.open() as stream:
            calls = [
                names[int(row["pc"])] for row in csv.DictReader(stream) if row["event"] == "retire"
            ]
        print("Menu and archive calls", calls, flush=True)
        require(calls == list(names.values()), "Missing game save or load")
        run.check_returncode()
        if keyboard:
            require(b"Keyboard events OK" in run.stdout, "Second keyboard not exercised")
        levels = re.findall(rb"SD (?:saved|loaded) slot 1 tic (\d+)", run.stdout)
        require(
            len(levels) == 2 and levels[0] == levels[1] and int(levels[0]) > 0, "Lost level time"
        )


if __name__ == "__main__":
    exercise(*map(Path, sys.argv[1:]))
