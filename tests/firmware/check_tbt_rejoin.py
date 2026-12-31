"""Run TBT with a simulated viewer while local pins pause and relaunch Doom."""

import csv
import hashlib
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, network, symbols_for
from check_tbt_pace import PANEL


def play(viewer, *, card=False):
    viewer.ping()
    viewer.connect(split=True)
    first = None
    quiet = 0
    for i in range(9000):
        # Even at a static page, keep the input lease alive. The simulator
        # advances by up to 2,000,000 clocks per quiet packet exchange.
        send = i % 51 == 0 or quiet >= 6
        packet = b""
        if send:
            quiet = 0
            # Start neutral, then hold Fire and Forward and turn at Home.
            # Keep the keys down across launch so a missing baseline is visible.
            if not card and viewer.frames:
                packet = viewer.input(i, 0b101, 0b101, yaw=700)
            else:
                packet = viewer.input(i, 0, 0)
        if not viewer.step(packet):
            quiet += 1
        require(not viewer.fin, "Console closed a live viewer")
        if card and first and len(viewer.frames) == first + 38:
            return
        if not viewer.part and viewer.panels[-1] == OPENING["tft"]:
            if first is None:
                first = len(viewer.frames)
                require(first >= 2, "No Home frame before the game")
            elif not card and len(viewer.frames) > first + 10:
                return
    raise AssertionError("No complete second opening on the original session")


def mirrored(rows, viewer, hz=65_000_000):
    frames = []
    shared = False
    for row in rows:
        if row["event"] == "stream_present":
            require(not shared or row["value"] == "0", "Panel-only write during a live session")
            shared = row["value"] == "0"
        elif shared and row["event"] == "tft_end":
            frames.append((int(row["count"]), int(row["value"])))
    require([value for _, value in frames] == viewer.panels[1:], "TFT and Ethernet disagree")
    gaps = [b[0] - a[0] for a, b in zip(frames, frames[1:])]
    require(gaps and max(gaps) <= 2 * hz, "No complete picture for two seconds")
    print("Matched", len(frames), "panel frames. Longest gap", max(gaps), flush=True)
    return frames


def check(dump, root, guest):
    address = symbols_for(dump, guest)
    names = ("launcher_wait", "remote_command", "launcher_pause", "foreground_game", "doom_run")
    pcs = [address(n) for n in names]
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, trace = [Path(tmp) / n for n in ("pins", "panel.csv")]
        # UART yields to the MII peer at launcher_wait. Anchor all later
        # button presses to the initial prompt, including both Home chords.
        edges = [
            (20, 96),
            (75, 0),
            (120, 1),
            (124, 0),
            (155, 96),
            (210, 0),
            (219, 64),
            (223, 0),
            (237, 1),
            (241, 0),
            (257, 1),
            (261, 0),
        ]
        pins.write_text(
            f"initial 0\nafter {PROMPT.hex()}\n62000000 1\n67000000 0\n"
            + "".join(f"{(160 + t) * 1000000} {mask}\n" for t, mask in edges)
        )
        runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        with network(
            guest, runner, rom, trace, pcs, "tft", pins=pins, cycles=645_000_000
        ) as viewer:
            play(viewer)
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    times = {
        n: [int(r["count"]) for r in rows if r["event"] == "retire" and int(r["pc"]) == int(pc, 16)]
        for n, pc in zip(names, pcs)
    }
    frames = mirrored(rows, viewer)
    pauses = times["launcher_pause"]
    entries = times["foreground_game"]
    require(len(pauses) == 2 and len(entries) == 3 and len(times["doom_run"]) == 2, "Lost session")
    # The opening is already on screen before the first input sample.
    # Compare draws 2 through 36 with the no-input pace check.
    first_tick = times["remote_command"][0]
    game = [v for t, v in frames if first_tick < t < pauses[0]]
    digest = hashlib.sha256(",".join(map(str, game[1:36])).encode()).hexdigest()
    require(len(game) >= 36 and digest == PANEL, "Menu input leaked into play")
    for a, b in zip(pauses, entries[1:]):
        require(a < b and not any(a < t < b for t in times["remote_command"]), "Tic while paused")
        require(any(a < t < b for t, _ in frames), "Pause page was not mirrored")
    print("One viewer through Home, pause, resume and relaunch", pauses, entries, flush=True)


def card_game(dump, root, guest, wad, hz):
    from check_tbt_storage import fat32

    symbol = symbols_for(dump, guest)
    pcs = list(map(symbol, ("launcher_wait", "storage_run", "doom_run", "console_advance")))
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, trace, card = [Path(tmp) / n for n in ("pins", "panel.csv", "sd")]
        fat32(card, wad)
        # Home, Library, first card entry, then load and verify it.
        pins.write_text(
            f"initial 0\nafter {PROMPT.hex()}\n"
            "62000000 4\n67500000 0\n107000000 64\n112000000 0\n150000000 1\n155000000 0\n"
        )
        runner = root / "arty-storage-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        options = ["--sd", card, "--meter-fixture", "--flash", guest]
        with network(
            guest, runner, rom, trace, pcs, "tft", pins=pins, options=options, cycles=1_200_000_000
        ) as viewer:
            play(viewer, card=True)
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    frames = mirrored(rows, viewer, hz)

    def times(pc):
        return [
            int(r["count"]) for r in rows if r["event"] == "retire" and int(r["pc"]) == int(pc, 16)
        ]

    (start,) = times(pcs[1])
    (game,) = times(pcs[2])
    require(len({v for t, v in frames if start < t < game}) >= 5, "No library progress")
    tics = times(pcs[3])
    require(len(tics) >= 37, "Too few connected tics")
    elapsed = tics[36] - tics[1]
    print("35 connected card tics", elapsed, "target", hz, flush=True)
    require(abs(elapsed - hz) <= hz // 100, "Lost 35 Hz pacing with a viewer")


if __name__ == "__main__":
    if len(sys.argv) == 4:
        check(*map(Path, sys.argv[1:]))
    else:
        card_game(*map(Path, sys.argv[1:5]), int(sys.argv[5]))
