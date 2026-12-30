"""Launch with BTN0 while Ethernet TX is stopped halfway through a Home picture."""

import csv
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, network, symbols_for
from check_stream_stall import clock, recover


def check(dump, root, guest):
    symbol = symbols_for(dump, guest)
    pcs = [symbol("launcher_wait"), symbol("doom_run")]
    runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
    rom = root / "arty-console-preload-rom"
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, trace = [Path(tmp) / name for name in ("pins", "panel.csv")]
        pins.write_text(f"initial 0\nafter {PROMPT.hex()}\n62000000 1\n67000000 0\n")
        with network(guest, runner, rom, trace, pcs, "tft", pins=pins) as viewer:
            viewer.ping()
            viewer.connect()
            for _ in range(80):
                if viewer.part == 10:
                    break
                viewer.step()
            require(viewer.part == 10 and not viewer.frames, "Missing first Home picture")
            clock(viewer, b"tx-stop")
            # Keep RX and the original viewer lease alive through the handoff.
            for n in range(60):
                require(not viewer.raw_packet(viewer.input(n, 0, 0)), "TX while stopped")
            clock(viewer, b"tx-resume")
            sequence, digest = recover(viewer)
        with trace.open() as file:
            rows = list(csv.DictReader(file))

    controls = [int(r["count"]) for r in rows if r["event"] == "mii_in" and r["value"] == "78"]
    (start,) = (
        int(r["count"]) for r in rows if r["event"] == "retire" and int(r["pc"]) == int(pcs[1], 16)
    )
    require(controls[0] < start < controls[-1], "TX did not stop across launch")
    first = next(
        int(r["count"]) for r in rows if r["event"] == "stream_present" and r["value"] == "0"
    )
    panels = [
        (int(r["count"]), int(r["value"]))
        for r in rows
        if r["event"] == "tft_end" and int(r["count"]) > first
    ]
    require(
        any(start < t < controls[-1] and v == OPENING["tft"] for t, v in panels),
        "No local game while TX stopped",
    )
    require(
        sequence < len(panels) and panels[sequence][1] == digest,
        "Recovered picture differs from TFT",
    )
    print("Game started with TX stopped. Recovered on picture", sequence)


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
