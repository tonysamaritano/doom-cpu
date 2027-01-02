"""Run both engines on a temporary FAT32 card with an operator-supplied IWAD."""

import csv
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import symbols_for
from check_tbt_storage import fat32

# First E1M1 draw of Chocolate Heretic 3.1.0 with the original software renderer.
HERETIC_PANEL = 1780387818
DOOM_PANEL = 2995004944
CALLS = (
    "heretic_run",
    "doom_run",
    "remote_command",
    "heretic_raven_wall",
    "heretic_R_DrawPlanes",
    "heretic_raven_span",
    "heretic_R_DrawMasked",
    "foreground_release",
    "edition_verify",
)


def check(output, log, trace, names):
    require(b"SD verified heretic.wad" in output, "missing IWAD verification")
    require(
        b"HERETIC E1M1" in output and b"ST_Init: Init status bar." in output, "missing game startup"
    )
    require(output.count(b"TBT HOME") == 2, "failed to return Home twice")
    require(b"writes 0 changed 0" in log, "unexpected SD writes")
    events = []
    tp1 = []
    panels = []
    with trace.open() as file:
        for row in csv.DictReader(file):
            if row["event"] == "retire":
                events.append(names[int(row["pc"])])
                tp1.append(int(row["tp1_writes"]))
            elif row["event"] == "tft_end":
                panels.append((len(events), int(row["value"]), int(row["tp1_writes"])))
    starts = [name for name in events if name in ("heretic_run", "doom_run")]
    require(starts == ["heretic_run", "doom_run"], f"wrong task order {starts}")
    first = events.index("heretic_run")
    second = events.index("doom_run")
    require("edition_verify" in events[:first], "engine ran before checking the SD file")
    planes = events.index("heretic_R_DrawPlanes", first, second)
    masked = events.index("heretic_R_DrawMasked", planes, second)
    require("heretic_raven_wall" in events[first:planes], "no Heretic walls")
    require(
        "heretic_raven_span" in events[planes:masked] and tp1[masked] > tp1[planes],
        "no TP1 writes during the Heretic plane pass",
    )
    for start, end, digest in ((first, second, HERETIC_PANEL), (second, len(events), DOOM_PANEL)):
        require("remote_command" in events[start:end], "no game input")
        require("foreground_release" in events[start:end], "screen was not released")
        prior = max((writes for n, _, writes in panels if n <= start), default=0)
        require(
            any(
                start < n <= end and frame == digest and writes > prior
                for n, frame, writes in panels
            ),
            f"missing accelerated TFT frame {digest}",
        )
    print("Verified SD Heretic, Home, built-in DOOM, Home")


def main(dump, root, guest, wad):
    address = symbols_for(dump, guest)
    names = {int(address(n), 16): n for n in CALLS}
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        card, pins, dialog, trace = (
            Path(tmp) / name for name in ("card", "pins", "dialog", "trace")
        )
        fat32(card, wad, alias=b"HERETIC WAD")
        pins.write_text("initial 0\n")
        steps = [
            (PROMPT, b"doom list"),
            (PROMPT, b"heretic"),
            (b"HERETIC E1M1\r\n", b"usleep 500000"),
            (PROMPT, b"heretic quit"),
            (b"TBT HOME", b"doom"),
            (b"ST_Init: Init status bar.", b"usleep 150000"),
            (PROMPT, b"doom quit"),
            (b"TBT HOME", b"echo DONE"),
        ]
        dialog.write_text("".join(f"{m.hex()} {cmd.hex()}0d\n" for m, cmd in steps))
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
                "5500000000",
            ],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        print(run.stdout.decode("ascii", errors="replace"))
        print(run.stderr.decode("ascii", errors="replace")[-500:])
        run.check_returncode()
        check(run.stdout, run.stderr, trace, names)


if __name__ == "__main__":
    main(*(Path(arg).resolve() for arg in sys.argv[1:]))
