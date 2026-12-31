"""Drive the library and its card selection through the Arty button pins."""

import csv
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, symbols_for
from check_tbt_catalog import populate
from check_tbt_storage import fat32


def exercise(dump, root, guest, wad):
    symbol = symbols_for(dump, guest)
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, card, trace = (Path(tmp) / x for x in ("pins", "sd", "trace"))
        populate(card, wad)
        edges = ["initial 0"]
        # Rescan, try the unsupported IWAD, then play the renamed shareware.
        for mark, key in (
            (PROMPT.decode(), 4),
            ("SD library 0 0", 32),
            ("SD library 3 5", 1),
            ("SD library 0 0", 64),
            ("SD library 1 0", 64),
            ("SD library 1 1", 1),
            ("SD library 1 1", 32),
            ("SD library 1 0", 1),
        ):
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
        require(run.stdout.count(b"SD index 4") == 2, "rescan failed")
        require(
            b"SD verified doom1.wad" in run.stdout and b"TBT GAME" in run.stdout, "selection failed"
        )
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


def shell(dump, root, guest, wad, *, transfer=False, bypass=False, complete=False):
    # Observe the actual display pins before the first block device operation.
    symbol = symbols_for(dump, guest)
    start, mount, home = map(symbol, ("storage_run", "volume_mount", "launcher_home"))
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, card, trace, dialog = (Path(tmp) / x for x in ("pins", "sd", "trace", "dialog"))
        if transfer or complete:
            fat32(card, wad)
            command = b"doom transfer" if transfer else b"doom sd DOOM1.WAD"
        else:
            populate(card, wad)
            command = b'doom sd "my DOOM.wad"'
        steps = [(PROMPT, command)]
        if bypass:
            # FTP's banner follows a prompt on the same line. Stop at an
            # exact line from NSH instead, while the listener is still open.
            steps.append((b"FTP ready 2121 IWAD ONLY\r\n", b"echo READY"))
        dialog.write_text("".join(f"{mark.hex()} {cmd.hex()}0d\n" for mark, cmd in steps))
        marker = b"FTP ready" if transfer else b"SD loading"
        if bypass:
            pins.write_text("initial 8\n")
            stop = "READY"
        elif complete:
            pins.write_text("initial 0\n")
            stop = "SD verified doom1.wad"
        else:
            pins.write_text(f"initial 0\nafter {marker.hex()}\n35000000 4\n37500000 0\n")
            stop = "TBT HOME"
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
                ",".join((start, mount, home, symbol("foreground_present"))),
                "--stop-on-line",
                stop + "\r",
                "--cycles",
                "800000000" if complete else "230000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        print(
            run.stdout.decode("ascii", "replace"), run.stderr.decode("ascii", "replace"), flush=True
        )
        with trace.open() as f:
            rows = list(csv.DictReader(f))

        def at(pc, first=0):
            return next(
                i
                for i, r in enumerate(rows)
                if i >= first and r["event"] == "retire" and int(r["pc"]) == int(pc, 16)
            )

        begin = at(start)
        end = len(rows) if bypass or complete or run.returncode else at(home, begin)
        frames = [i for i in range(begin, end) if rows[i]["event"] == "tft_end"]
        if bypass:
            # The panel may finish its initial hardware clear without a
            # dashboard. No supervisor frame may be submitted.
            present = int(symbol("foreground_present"), 16)
            require(
                not any(r["event"] == "retire" and int(r["pc"]) == present for r in rows),
                "unexpected dashboard during SW2 bypass",
            )
        else:
            require(
                frames and frames[0] < at(mount, begin), "no shell progress frame before SD probe"
            )
            distinct = len({rows[i]["value"] for i in frames})
            require(distinct >= (20 if complete else 2), "no visible progress")
            if not complete:
                require(
                    b"SD unavailable -125" in run.stdout and b"TBT HOME" in run.stdout,
                    "BTN1 failed",
                )
        require(b"writes 0 changed 0" in run.stderr, "unexpected SD write")
        run.check_returncode()
        print(command.decode(), "bypass", bypass, "progress frames", len(frames), flush=True)


if __name__ == "__main__":
    args = list(map(Path, sys.argv[1:]))
    shell(*args)
    shell(*args, transfer=True)
    shell(*args, transfer=True, bypass=True)
    shell(*args, complete=True)
    exercise(*args)
