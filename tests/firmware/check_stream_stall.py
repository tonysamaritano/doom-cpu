"""Stop MII TX mid-picture with a live control lease, then resume without reset."""

from pathlib import Path
import csv
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import require
from check_stream import network, picture, symbols_for
import stream_wire


def clock(viewer, command):
    viewer.proc.stdin.write(command + b"\n")
    viewer.proc.stdin.flush()
    require(viewer.proc.stdout.readline() == b"MII " + command + b"\n", "Clock command failed")


def recover(viewer):
    # The MAC can drain packets already committed before the timeout.
    pixels = bytearray()
    next_part = 0
    sequence = None
    for _ in range(80):
        raw = viewer.raw_packet()
        if not raw:
            continue
        frame, part, body = stream_wire.packet(raw, viewer.session)
        if frame == 0:
            require(sequence is None and part == viewer.part < 50, "Torn first picture")
            viewer.part += 1
            continue
        if sequence is None:
            sequence = frame
        require((frame, part) == (sequence, next_part), "Torn picture after recovery")
        if part == 50:
            return frame, picture(viewer.mirror, pixels, struct.unpack("!256H", body))
        pixels.extend(body)
        next_part += 1
    raise AssertionError("No complete picture after restarting TX")


def main(objdump, game, simulator, rom, mirror):
    game = Path(game)
    trace = game.with_suffix(f".{mirror}.stall.csv")
    entry = symbols_for(objdump, game)("remote_command")
    with network(game, simulator, rom, trace, [entry], mirror) as viewer:
        viewer.ping()
        viewer.connect()
        for _ in range(30):
            if viewer.part == 10:
                break
            viewer.step()
        require(viewer.part == 10 and not viewer.frames, "Did not interrupt picture zero")
        clock(viewer, b"tx-stop")
        for n in range(4):
            require(not viewer.raw_packet(viewer.input(n, 0, 128)), "TX active while clock stopped")
        clock(viewer, b"tx-resume")
        sequence, digest = recover(viewer)
    with trace.open() as source:
        events = [(int(r["count"]), r["event"], int(r["value"])) for r in csv.DictReader(source)]
    controls = [t for t, event, size in events if event == "mii_in" and size == 78]
    offers = [t for t, event, local in events if event == "stream_present" and not local]
    require(len(controls) == 4 and offers, "Missing controls or mirror request")
    panels = [(t, v) for t, event, v in events if event == "tft_end" and t >= offers[0]]
    require(len(panels) == len(offers) == sequence + 1, "Lost or reused a picture number")
    require(sequence >= 2 and panels[-1][1] == digest, "Panel and recovered video disagree")
    require(
        panels[1][0] - controls[0] <= (1 << 18) + 2 * 65000000 // 35,
        "Next local picture exceeded timeout plus two tics",
    )
    during = {v for t, v in panels if controls[0] < t < controls[-1]}
    require(len(during) >= 2, "Panel froze during TX loss")
    print(f"Recovered on picture {sequence}, {len(during)} distinct TFT pictures with TX stopped")


if __name__ == "__main__":
    main(*sys.argv[1:])
