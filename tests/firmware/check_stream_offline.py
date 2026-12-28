"""Check local E1M1 at the TFT pins after each failed network setup call."""

from pathlib import Path
import csv
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import require
from check_stream import symbols_for
from check_stream_boot import local_pictures


def probe(objdump, game, simulator, rom, fault):
    game = Path(game)
    addr = symbols_for(objdump, game)
    entry = addr("remote_command")
    accept = addr("accept4")
    with tempfile.TemporaryDirectory(dir=game.parent) as directory:
        trace = Path(directory) / "events.csv"
        pins = Path(directory) / "pins"
        # Clear the selector at the NSH echo, before the game samples controls.
        echo = b"doom\r\n"
        pins.write_text(f"initial {fault}\nafter {echo.hex()}\n1 0\n")
        result = subprocess.run(
            [
                simulator,
                "--console",
                game,
                "--preload",
                "--pins",
                pins,
                "--events",
                trace,
                f"{entry},{accept}",
                "--frame-pc",
                entry,
                "--stop-after-frames",
                "6",
                "--cycles",
                "65000000",
            ],
            cwd=rom,
            capture_output=True,
        )
        for line in result.stdout.splitlines():
            if b"Probe" in line or b"registration failed" in line:
                print(line.decode(), flush=True)
        if result.returncode:
            sys.stderr.buffer.write(result.stderr[-500:])
        result.check_returncode()
        with trace.open() as source:
            rows = list(csv.DictReader(source))
    record = re.search(rb"Probe (\d+) calls (\d+) sockets 0 ready 0", result.stdout)
    require(record and int(record[1]) == fault, "Fault missed or socket leaked")
    if fault:
        require(int(record[2]) == fault, "Socket setup continued after failure")
    else:
        require(b"Ethernet registration failed" in result.stdout, "Ethernet fault missed")
    # Exclude NSH's own accept call during startup.
    calls = [int(r["pc"]) for r in rows if r["event"] == "retire"]
    require(
        calls.count(int(entry, 16)) == 6
        and int(accept, 16) not in calls[calls.index(int(entry, 16)) :],
        "Polling failed listener during play",
    )
    count = local_pictures(rows, "tft")
    print(f"Fault {fault}: {count - 1} local game pictures", flush=True)


if __name__ == "__main__":
    for fault in (1, 2, 3, 4, 5, 0):
        probe(*sys.argv[1:], fault)
