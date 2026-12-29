"""Compare successive E1M1 sessions, including one with live pin input."""

import csv
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, symbols_for
from check_tbt import hangar, reference


def play(root, guest, names):
    start = b"ST_Init: Init status bar."
    turns = []
    for i in range(4):
        # Relaunch the second game by releasing BTN0 with SW2 still high.
        if i != 1:
            turns.append((PROMPT, b"doom"))
        turns += [
            (start, b"doom"),
            (PROMPT, b"usleep 1400000"),
            (PROMPT, b"doom quit"),
            (b"TBT HOME", b"free"),
            (PROMPT, b"cat /proc/meminfo"),
        ]
    turns.append((PROMPT, b"echo DONE"))
    # Walk and fire, then open the game menu in session two. Key edges
    # are timed from UART messages rather than absolute boot clocks.
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, trace = (Path(tmp) / name for name in ("pins", "dialog", "events.csv"))
        pins.write_text(
            f"initial 128\nafter {b'TBT HOME'.hex()}\n10000 8\n8000000 9\n11000000 8\nafter {start.hex()}\n"
            "18000000 5\n49000000 0\n56000000 128\n62000000 0\n"
        )
        dialog.write_text("".join(f"{a.hex()} {b.hex()}0d\n" for a, b in turns))
        runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
        run = subprocess.run(
            [
                runner,
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--events",
                trace,
                ",".join(names),
                "--stop-on-line",
                "DONE\r",
                "--cycles",
                "700000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    return run.stdout, rows


def sessions(dump, root, guest, preview):
    symbol = symbols_for(dump, guest)
    calls = [
        "game_heap_open",
        "doom_stack_start",
        "doom_prepare_memory",
        "doom_run",
        "doom_release",
        "doom_stack_intact",
        "game_heap_close",
        "menu_draw",
    ]
    transfers = [
        "foreground_game",
        "foreground_menu",
        "console_drain_tp1",
        "wait_idle",
        "foreground_color",
        "foreground_palette",
        "foreground_present",
    ]
    names = {symbol(k): k for k in [*calls, *transfers, "remote_command"]}
    uart, rows = play(root, guest, names)
    require(uart.count(b"Console busy") == 4 and uart.count(b"TBT HOME") == 4, "Bad session count")
    require(b"Remote play unavailable" not in uart, "Lost stream listener")
    heaps = [line.split() for line in uart.splitlines() if line.endswith(b"Umem")]
    require(len(heaps) == 8 and len({(h[2], h[4], h[5], h[6]) for h in heaps}) == 1, "Heap drift")
    events, frames, tics = [], [], []
    order = []
    for row in rows:
        if row["event"] == "retire":
            name = names[f"{int(row['pc']):08x}"]
            if name in transfers:
                if not order or order[-1] != name:
                    order.append(name)
                continue
            if name == "remote_command":
                tics[-1] += 1
            else:
                events.append(name)
                if name == "doom_run":
                    frames.append([])
                    tics.append(0)
        if row["event"] == "tft_end" and frames:
            frames[-1].append(int(row["value"]))
    # Every ownership change must pass through idle. Collapse repeated
    # calls for palette entries and consecutive frames during play.
    for i, name in enumerate(order):
        if name == "foreground_game":
            require(
                order[i + 1 : i + 4] == ["wait_idle", "foreground_palette", "foreground_present"],
                f"Game transfer {order}",
            )
        if name == "console_drain_tp1":
            require(
                order[i + 1 : i + 5]
                == ["wait_idle", "foreground_menu", "wait_idle", "foreground_color"],
                f"Menu transfer {order}",
            )
    require(
        order.count("foreground_game") == order.count("console_drain_tp1") == 4, "Missing transfer"
    )
    print("Display transfers", order, flush=True)
    require(events == ["menu_draw"] + calls * 4, f"Teardown order {events}")
    print("Game tics", tics, "free, largest", heaps[-1][2], heaps[-1][4])
    require(min(tics) >= 35 and min(map(len, frames)) >= 37, "Short session")
    require(frames[0][0] == OPENING["tft"], "Wrong opening")
    require(frames[0][:36] == frames[2][:36] == frames[3][:36], "Stale state on relaunch")
    require(frames[1][:36] != frames[0][:36], "Missing physical input")
    pages = reference(preview)
    # This capture ends at the next doom_run. Only the second launch uses
    # BTN0, so its Hangar screen follows the first return to Home.
    for index, captured in enumerate(frames):
        tail = [pages[0]]
        if index == 0 and len(pages) > 7:
            tail.extend(hangar(pages))
        require(
            captured[-len(tail) :] == tail,
            f"Wrong launch sequence {captured[-len(tail) :]} vs {tail}",
        )
    print("Home verified after all four sessions", flush=True)


if __name__ == "__main__":
    sessions(*map(Path, sys.argv[1:]))
