"""Check work per tic independently of the 35 Hz pacing loop."""

import csv
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import symbols_for

# c9af423, preloaded guest. The TFT digests include the palette.
PANEL = "4cd87ac39a66aa8ba5fd4c2fc14125e8380094035ba899e12691887fda38472e"
CALLBACKS = ("panel_read", "panel_write", "panel_ioctl", "buttons_read", "perf_read", "power_read")


def measure(trace, names, budget, hz):
    tics, presents, frames, calls = [], [], [], []
    with trace.open() as file:
        for row in csv.DictReader(file):
            clock = int(row["count"])
            if row["event"] == "retire":
                name = names[int(row["pc"])]
                if name == "console_advance":
                    tics.append(clock)
                elif name in CALLBACKS:
                    calls.append((clock, name))
            elif row["event"] == "stream_present":
                presents.append(clock)
            elif row["event"] == "tft_end":
                frames.append((clock, row["value"]))

    # Skip the first draw. Stop on tic 38 so that the last measured draw
    # (tic 36) has finished crossing the physical panel interface.
    require(len(tics) == 38, f"Unexpected tic count {len(tics)}")
    during = [name for t, name in calls if tics[1] <= t < tics[36]]
    require(not during, f"Device file operations during play: {during}")
    submissions = []
    for start, end in zip(tics[1:36], tics[2:37]):
        accepted = [t for t in presents if start < t < end]
        require(len(accepted) == 1, f"Expected one PRESENT after clock {start}")
        submissions.append(accepted[0])
    work = sum(t - start for t, start in zip(submissions, tics[1:36]))
    pixels = [value for t, value in frames if submissions[0] < t < tics[37]]
    digest = hashlib.sha256(",".join(pixels).encode()).hexdigest()
    elapsed = tics[36] - tics[1]
    print("35 tics", elapsed, "work", work, "budget", budget, "TFT", digest, flush=True)
    require(len(pixels) == 35 and digest == PANEL, "Changed panel output")
    require(abs(elapsed - hz) <= hz // 100, "Lost 35 Hz pacing")
    require(work <= budget, f"Render work increased by {work - budget} clocks")


def exercise(dump, root, game, runner, options, budget, hz):
    address = symbols_for(dump, game)
    names = {int(address(k), 16): k for k in ("console_advance", "remote_command", *CALLBACKS)}
    with tempfile.TemporaryDirectory(dir=game.parent) as tmp:
        turns, trace = Path(tmp) / "dialog", Path(tmp) / "panel.csv"
        turns.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        subprocess.run(
            [
                root / runner / "app/arty_game_sim",
                *options,
                "--console",
                game,
                "--preload",
                "--dialog",
                turns,
                "--events",
                trace,
                ",".join(f"{pc:x}" for pc in names),
                "--frame-pc",
                address("remote_command"),
                "--stop-after-frames",
                "38",
                "--cycles",
                "230000000",
            ],
            cwd=root / "arty-console-preload-rom",
            check=True,
        )
        measure(trace, names, budget, hz)


if __name__ == "__main__":
    dump, root, game = map(Path, sys.argv[1:4])
    hz = int(sys.argv[4])
    meter = ["--meter-fixture", "--flash", game, "--mii-off"]
    if game.stem == "nuttx-library":
        # Worst of five menu sizes on the storage kernel plus 0.11%.
        exercise(dump, root, game, "arty-storage-tft-sim", meter, 38_960_000, hz)
        sys.exit(0)
    exercise(dump, root, game, "arty-console-stream-tft-sim", [], 38_742_584, hz)
    exercise(dump, root, game, "arty-power-tft-sim", meter, 38_762_672, hz)
