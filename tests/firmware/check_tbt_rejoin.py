"""Run TBT with a simulated viewer while local pins pause and relaunch Doom."""

import csv
from pathlib import Path
import struct
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import Viewer, network, symbols_for


def until_home(viewer):
    first = len(viewer.frames)
    for i in range(2400):
        if viewer.fin:
            break
        viewer.step(viewer.input(i, 0, 0) if i % 80 == 0 else b"")
    require(viewer.fin and not viewer.part and len(viewer.frames) > first, "Missing detach at Home")
    viewer.step(viewer.tcp(17, b""))
    print("Detached after", len(viewer.frames), "complete pictures", flush=True)


def rejoin(viewer, wait):
    for _ in range(wait):
        raw = viewer.raw_packet()
        require(not raw or raw[31] != 17, "Video while detached")
    viewer.port += 2
    viewer.ack = 0
    viewer.fin = False
    viewer.session += 2
    viewer.connect()


def play(viewer):
    viewer.ping()
    viewer.connect()
    until_home(viewer)
    for _ in range(6):
        viewer.raw_packet()
    # A window tries to join the paused game and leaves before Resume.
    other = Viewer(viewer.proc, viewer.mirror)
    other.port = viewer.port + 1
    other.segment(other.tcp(2, b""), syn=True)
    hello = b"DCS1" + struct.pack("!I", viewer.session + 1)
    _, data = other.segment(other.tcp(24, hello))
    require(not data, "Paused game accepted a new viewer")
    other.raw_packet(other.tcp(20, b""))  # Abrupt viewer exit.
    print("Waiting window exited abruptly during pause", flush=True)
    rejoin(viewer, 28)
    until_home(viewer)
    rejoin(viewer, 55)
    first = len(viewer.frames)
    for _ in range(100):
        if len(viewer.frames) > first:
            break
        viewer.step()
    require(len(viewer.frames) == first + 1, "Missing video on relaunch")


def check(dump, root, guest):
    address = symbols_for(dump, guest)
    names = ("remote_command", "launcher_pause", "foreground_game", "doom_run")
    pcs = [address(n) for n in names]
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, trace = [Path(tmp) / n for n in ("pins", "dialog", "panel.csv")]
        dialog.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        # All offsets are measured from status bar initialization, before
        # the peer takes over. Buttons are driven during MII traffic.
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
            f"initial 0\nafter {b'ST_Init: Init status bar.'.hex()}\n"
            + "".join(f"{t * 1000000} {mask}\n" for t, mask in edges)
        )
        runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        with network(guest, runner, rom, trace, pcs, "tft", dialog=dialog, pins=pins) as viewer:
            play(viewer)
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    times = {
        n: [int(r["count"]) for r in rows if r["event"] == "retire" and int(r["pc"]) == int(pc, 16)]
        for n, pc in zip(names, pcs)
    }
    pauses = times["launcher_pause"]
    entries = times["foreground_game"]
    require(len(pauses) == 2 and len(entries) == 3 and len(times["doom_run"]) == 2, "Lost session")
    for a, b in zip(pauses, entries[1:]):
        require(a < b and not any(a < t < b for t in times["remote_command"]), "Tic while paused")
        require(
            not any(
                a < int(r["count"]) < b and r["event"] == "stream_present" and r["value"] == "0"
                for r in rows
            ),
            "Menu mirrored",
        )
    print("Viewer rejoined after resume and relaunch", pauses, entries, flush=True)


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
