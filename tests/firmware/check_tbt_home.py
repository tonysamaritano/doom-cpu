"""Pause the production game at the pins, then recover through both input paths."""

import csv
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, symbols_for
from check_tbt import hangar, reference


def exercise(dump, root, guest, pages, mode):
    symbol = symbols_for(dump, guest)
    names = {
        int(symbol(k), 16): k
        for k in (
            "remote_command",
            "launcher_pause",
            "foreground_game",
            "doom_release",
            "game_heap_close",
        )
    }
    start = b"ST_Init: Init status bar."
    paused = b"TBT PAUSED"
    resume = b"TBT RESUMED"
    home = b"TBT HOME"
    dialog = [(PROMPT, b"doom"), (paused, b"doom")]
    pins = ["initial 0", f"after {start.hex()}", "8500000 96", f"after {paused.hex()}", "100000 0"]
    if mode in ("resume", "kill"):
        # The resident viewer takes a task slot. Launch from the panel so
        # the first child is still PID 7, without an intervening NSH task.
        pins[1:1] = [f"after {PROMPT.hex()}", "1000000 1", "3900000 0"]
        dialog = [(paused, b"doom")]
    if mode == "resume":
        # Inspect Quit, then Back. A second Home selects Quit explicitly.
        pins += [
            "4000000 64",
            "6500000 0",
            f"after {b'TBT 6'.hex()}",
            "3000000 4",
            "5500000 0",
            f"after {resume.hex()}",
            "12000000 96",
            f"after {paused.hex()}",
            "100000 0",
            "4000000 32",
            "6500000 0",
            f"after {b'TBT 6'.hex()}",
            "3000000 1",
            "5500000 0",
        ]
    else:
        dialog += [(PROMPT, b"kill -9 7" if mode == "kill" else b"doom quit")]
    dialog += [
        (home, b"free"),
        (PROMPT, b"doom"),
        (start, b"usleep 1100000"),
        (PROMPT, b"doom quit"),
        (home, b"free"),
        (PROMPT, b"echo DONE"),
    ]
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        script, turns, trace = [Path(tmp) / n for n in ("pins", "dialog", "panel.csv")]
        script.write_text("\n".join(pins) + "\n")
        turns.write_text("".join(f"{a.hex()} {b.hex()}0d\n" for a, b in dialog))
        run = subprocess.run(
            [
                root / "arty-console-stream-tft-sim/app/arty_game_sim",
                "--console",
                guest,
                "--preload",
                "--pins",
                script,
                "--dialog",
                turns,
                "--events",
                trace,
                ",".join(f"{n:x}" for n in names),
                "--stop-on-line",
                "DONE\r",
                "--cycles",
                "400000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(mode, run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    events = [
        (int(row["count"]), names[int(row["pc"])]) for row in rows if row["event"] == "retire"
    ]
    frames = [(int(row["count"]), int(row["value"])) for row in rows if row["event"] == "tft_end"]

    def times(name):
        return [t for t, n in events if n == name]

    heaps = [line.split() for line in run.stdout.splitlines() if line.endswith(b"Umem")]
    require(
        len(heaps) == 2 and heaps[0][2:3] + heaps[0][4:] == heaps[1][2:3] + heaps[1][4:],
        "Paused heap drift",
    )
    require(
        run.stdout.count(b"Console busy") == 1 and run.stdout.count(home) == 2,
        "Bad paused command handling",
    )
    if mode == "kill":
        require(b"TBT GAME 7\r\n" in run.stdout, "Wrong victim")
    require(len(times("game_heap_close")) == 2 and len(times("doom_release")) == 2, "Unreaped game")
    entries = times("foreground_game")
    pauses = times("launcher_pause")
    ticks = times("remote_command")
    if mode == "resume":
        require(
            len(pauses) == 2 and len(entries) == 3 and run.stdout.count(resume) == 1,
            "Bad suspend count",
        )
        start_frames = [v for t, v in frames if t < entries[0]]
        launch = [pages["play"], *hangar(pages)]
        require(start_frames[-len(launch) :] == launch, "Missing Home or Hangar")
        require(frames[-1][1] == pages["play"], "Did not return to Home")
        before = [v for t, v in frames if t < pauses[0]][-1]
        after = next(v for t, v in frames if t > entries[1])
        print("Restored TFT", before, after, flush=True)
        require(before == after, "Pixels or palette changed")
        menus = [v for t, v in frames if pauses[0] < t < entries[1]]
        require(menus == [pages["resume"], pages["quit"]], f"Wrong paused pages {menus}")
        resumed = [t for t in ticks if entries[1] < t < pauses[1]]
        intervals = [b - a for a, b in zip(resumed, resumed[1:])]
        print("Resume intervals", intervals[:5], flush=True)
        require(
            len(intervals) >= 5 and all(1600000 < dt < 2100000 for dt in intervals[:5]),
            "Resume catch-up burst",
        )
        first = next(t for t in ticks if t > pauses[0])
        require(
            first > entries[1] and any(entries[1] < t < first for t, _ in frames),
            "Tic before restore",
        )
    else:
        require(
            len(pauses) == 1 and len(entries) == 2 and resume not in run.stdout, "Unexpected resume"
        )
    require(not any(pauses[-1] < t < entries[-1] for t in ticks), "Tic while suspended")
    fresh = [v for t, v in frames if t > entries[-1]]
    require(fresh[0] == OPENING["tft"] and len(fresh) > 35, "Missing relaunch")
    print(
        mode,
        "pauses",
        pauses,
        "entries",
        entries,
        "free",
        heaps[0][2],
        "relaunch",
        len(fresh),
        flush=True,
    )


if __name__ == "__main__":
    pages = reference(Path(sys.argv[4]))
    for mode in sys.argv[5:] or ("resume", "kill", "shell"):
        exercise(*map(Path, sys.argv[1:4]), pages, mode)
