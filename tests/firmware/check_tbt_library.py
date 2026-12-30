"""Drive the library and its card selection through the Arty button pins."""

import csv
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import require
from check_stream import OPENING, symbols_for
from check_tbt_storage import fat32


def exercise(dump, root, guest, wad):
    symbol = symbols_for(dump, guest)
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, card, trace = (Path(tmp) / x for x in ("pins", "sd", "trace"))
        fat32(card, wad)
        edges = ["initial 0"]
        for mark, key in (("TBT 0", 4), ("SD library 0 0", 64), ("SD library 1 0", 1)):
            edges.extend([f"after {mark.encode().hex()}", "200000 " + str(key), "2500000 0"])
        pins.write_text("\n".join(edges) + "\n")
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
                "--events",
                trace,
                ",".join(map(symbol, ("foreground_game", "remote_command"))),
                "--frame-pc",
                symbol("remote_command"),
                "--stop-after-frames",
                "6",
                "--cycles",
                "1300000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
        require(b"SD verified" in run.stdout and b"TBT GAME" in run.stdout, "selection failed")
        before, after = [], []
        frames = before
        with trace.open() as f:
            for row in csv.DictReader(f):
                if row["event"] == "retire":
                    frames = after
                if row["event"] == "tft_end":
                    frames.append(int(row["value"]))
        require(len(set(before)) >= 25, "Missing library or progress frames")
        require(len(after) >= 3 and after[0] == OPENING["tft"], "Wrong opening from SD")
        print("Library and load frames", len(before), "opening", after)


if __name__ == "__main__":
    exercise(*map(Path, sys.argv[1:]))
