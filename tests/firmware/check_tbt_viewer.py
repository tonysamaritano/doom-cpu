"""Close two simulated viewers and check that local play continues on the TFT."""

import csv
from pathlib import Path
import struct
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import Viewer, network, symbols_for


def close_viewers(main):
    main.ping()
    main.connect()
    for _ in range(90):
        main.step()
        if main.frames:
            break
    require(main.frames, "Missing initial video")

    def step(packet=b""):
        # Both viewers use the same simulated MII pins. Video can still be
        # in flight while the windows close.
        raw = main.raw_packet(packet)
        if raw and raw[31] == 6:
            return main.ip_payload(raw[20:-4], 6)

    def reply(viewer, packet, closing=False):
        for _ in range(900):
            msg = step(packet)
            packet = b""
            if msg and int.from_bytes(msg[2:4], "big") == viewer.port:
                if not closing or msg[13] & 1:
                    return msg
        raise AssertionError("Missing simulated viewer response")

    other = Viewer(main.proc, main.mirror)
    other.port += 1
    other.session += 1
    other.check_segment(reply(other, other.tcp(2, b"")), syn=True)
    step(other.tcp(24, b"DCS1" + struct.pack("!I", other.session)))
    step(other.tcp(20, b""))  # Abrupt secondary exit.
    for _ in range(100):
        step()
    main.check_segment(reply(main, main.tcp(17, b""), closing=True))
    step(main.tcp(16, b""))
    for _ in range(32):
        step()


def check(dump, root, guest):
    entry = symbols_for(dump, guest)("remote_command")
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        trace, dialog = (Path(tmp) / name for name in ("panel.csv", "dialog"))
        dialog.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        with network(guest, runner, rom, trace, [entry], "tft", dialog=dialog) as main:
            close_viewers(main)
        with trace.open() as file:
            rows = list(csv.DictReader(file))
    end = max(int(r["count"]) for r in rows if r["event"] == "mii_in")
    after = [r for r in rows if int(r["count"]) > end]
    ticks = sum(r["event"] == "retire" for r in after)
    frames = [r["value"] for r in after if r["event"] == "tft_end"]
    require(ticks > 8 and len(set(frames)) > 2, "No play after viewer close")
    print("After both viewers closed", ticks, "tics,", len(frames), "TFT frames")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
