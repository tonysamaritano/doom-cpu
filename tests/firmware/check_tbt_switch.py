"""Check dirty relaunch, unaligned IWAD input and source identity at the TFT pins."""

import csv
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import require
from check_stream import OPENING, symbols_for


def check(dump, root, guest):
    symbol = symbols_for(dump, guest)
    start, end = (int(symbol(n), 16) for n in ("foreground_game", "game_heap_close"))
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        trace = Path(tmp) / "panel.csv"
        subprocess.run(
            [
                root / "arty-console-stream-tft-sim/app/arty_game_sim",
                "--console",
                guest,
                "--preload",
                "--events",
                trace,
                f"{start:x},{end:x}",
                "--stop-on-line",
                "SWITCH DONE\r",
                "--cycles",
                "1200000000",
            ],
            cwd=root / "arty-console-preload-rom",
            check=True,
        )
        sessions = []
        current = None
        with trace.open() as file:
            for row in csv.DictReader(file):
                if row["event"] == "retire":
                    if int(row["pc"]) == start:
                        current = []
                        sessions.append(current)
                    elif int(row["pc"]) == end:
                        current = None
                if row["event"] == "tft_end" and current is not None:
                    current.append(int(row["value"]))
    print("TFT session frames", sessions)
    require(len(sessions) == 4 and all(len(s) >= 6 for s in sessions), "Missing game")
    a, external, changed, b = sessions
    require(a[0] == OPENING["tft"] and a == b == external, "Wrong pixels on relaunch")
    require(changed[0] != a[0] and len(changed) == len(a), "Ignored external image")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
