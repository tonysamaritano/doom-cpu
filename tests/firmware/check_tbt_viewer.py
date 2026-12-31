"""Check local play through disconnects and replace a silent viewer at Home."""

import csv
from pathlib import Path
import subprocess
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
    # Finish the handshake and require the resident listener to close the
    # extra socket itself. A reset from the client would mask a leaked peer.
    refused = reply(other, other.tcp(16, b""), closing=True)
    _, data = other.check_segment(refused)
    require(not data, "Second viewer received session data")
    step(other.tcp(20, b""))
    for _ in range(100):
        step()
    main.check_segment(reply(main, main.tcp(17, b""), closing=True))
    step(main.tcp(16, b""))
    for _ in range(32):
        step()


def check_log(root, guest, dialog):
    # Let the idle listener run for a second. Exercise NSH's real RAM log.
    turns = [
        (PROMPT, b"doom"),
        (b"ST_Init: Init status bar.", b"usleep 1100000"),
        (PROMPT, b"dmesg"),
        (PROMPT, b"echo LOG-END"),
    ]
    dialog.write_text("".join(f"{a.hex()} {b.hex()}0d\n" for a, b in turns))
    run = subprocess.run(
        [
            root / "arty-console-stream-tft-sim/app/arty_game_sim",
            "--console",
            guest,
            "--preload",
            "--dialog",
            dialog,
            "--stop-on-line",
            "LOG-END\r",
            "--cycles",
            "260000000",
        ],
        cwd=root / "arty-console-preload-rom",
        capture_output=True,
        check=True,
    )
    log = run.stdout.split(b"dmesg")[-1]
    require(b"dmesg" in run.stdout and b"LOG-END" in log, "Missing dmesg output")
    require(
        b"accept failed: -11" not in log,
        f"Idle accepts flooded dmesg: {log.count(b'accept failed: -11')}",
    )


def check(dump, root, guest):
    symbol = symbols_for(dump, guest)
    entry, accept = symbol("remote_command"), symbol("accept4")
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        trace, dialog = (Path(tmp) / name for name in ("panel.csv", "dialog"))
        check_log(root, guest, dialog)
        dialog.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
        rom = root / "arty-console-preload-rom"
        with network(guest, runner, rom, trace, [entry, accept], "tft", dialog=dialog) as main:
            close_viewers(main)
        with trace.open() as file:
            rows = list(csv.DictReader(file))

        # Join after Home has already been drawn. Without any input packets
        # the board must close this session and mirror Home to a new peer.
        with network(
            guest, runner, rom, trace, [symbol("launcher_wait")], "tft", cycles=390_000_000
        ) as idle:
            idle.ping()
            idle.connect()
            idle.reconnect(silent=True)
            require(len(idle.frames) >= 2, "Missing video in the first session")
            require(idle.frames[-1] == idle.frames[0], "Home indices changed on reconnect")
            require(idle.panels[-1] == idle.panels[1], "Home colors changed on reconnect")
    # The connected path rejects a second viewer. It must also leave an
    # empty backlog alone. Telnet already waits at accept before MII starts.
    accepts = sum(r["event"] == "retire" and int(r["pc"]) == int(accept, 16) for r in rows)
    require(1 <= accepts <= 3, f"Repeated idle accept during play: {accepts}")
    end = max(int(r["count"]) for r in rows if r["event"] == "mii_in")
    after = [r for r in rows if int(r["count"]) > end]
    ticks = sum(r["event"] == "retire" and int(r["pc"]) == int(entry, 16) for r in after)
    frames = [r["value"] for r in after if r["event"] == "tft_end"]
    require(ticks > 8 and len(set(frames)) > 2, "No play after viewer close")
    print("After both viewers closed", ticks, "tics,", len(frames), "TFT frames")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
