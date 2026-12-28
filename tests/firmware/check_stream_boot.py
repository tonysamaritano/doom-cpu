"""Verify both override switches and cold boot before enabling board use."""

from pathlib import Path
import csv
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_flash import shell_override
from check_nuttx_telnet import require
from check_stream import OPENING, startup


def local_pictures(rows, mirror):
    end = "tft_end" if mirror == "tft" else "lcd_end"
    pictures = [int(row["value"]) for row in rows if row["event"] == end]
    presents = [int(row["value"]) for row in rows if row["event"] == "stream_present"]
    require(
        pictures[:2] == [startup(mirror), OPENING[mirror]]
        and len(pictures) >= 6
        and len(set(pictures[1:])) > 1
        and len(pictures) - 1 <= len(presents) <= len(pictures)
        and all(value == 1 for value in presents),
        f"Missing local E1M1 playback before attach: {pictures}, {presents}",
    )
    return len(pictures)


def main(objdump, root, guest, slot, mirror="pico", clocks="running"):
    require(mirror in ("pico", "tft"), "Unknown mirror")
    require(clocks in ("running", "stopped"), "Unknown MII mode")
    variant = "stream-tft" if mirror == "tft" else "stream"
    root, guest, slot = map(Path, (root, guest, slot))
    shell_override(root, guest, root / f"arty-console-{variant}-sim/app/arty_game_sim")
    rom = root / "arty-flash-rom"
    command = [root / f"arty-flash-{variant}-sim/app/arty_game_sim", "--flash", slot]
    with tempfile.TemporaryDirectory(dir=rom) as scratch:
        pins = Path(scratch) / "pins"
        pins.write_text("initial 128\n")
        rescue = subprocess.run(
            [
                *command,
                "--console",
                "--pins",
                pins,
                "--stop-on-line",
                "RECOVERY",
                "--cycles",
                "2000000",
            ],
            cwd=rom,
            check=True,
            capture_output=True,
        )
        require(
            rescue.stdout.startswith(b"RECOVERY\n") and b"Flash words 0," in rescue.stderr,
            "SW3 must bypass the entire slot",
        )
        table = subprocess.check_output([objdump, "-t", guest.with_suffix(".elf")], text=True)
        (entry,) = re.findall(r"^([0-9a-f]+).*\bremote_command$", table, re.M)
        trace = Path(scratch) / "cold.csv"
        wire = Path(scratch) / "out.hex"
        boot = subprocess.run(
            [
                *command,
                "--wire",
                wire,
                *(["--mii-off"] if clocks == "stopped" else []),
                "--console",
                "--events",
                trace,
                entry,
                "--frame-pc",
                entry,
                "--stop-after-frames",
                "6",
                "--cycles",
                "750000000",
            ],
            cwd=rom,
            capture_output=True,
        )
        sys.stdout.buffer.write(boot.stdout)
        sys.stderr.buffer.write(boot.stderr)
        boot.check_returncode()
        with trace.open() as source:
            rows = list(csv.DictReader(source))
        count = local_pictures(rows, mirror)
        require(
            all(len(bytes.fromhex(packet)) < 580 for packet in wire.read_text().splitlines()),
            "Video transmitted before a client attached",
        )
        status = f"Flash words {slot.stat().st_size // 4}, LCD frames {count}, executing 1"
        require(
            boot.stdout.startswith(b"FLASH OK\n")
            and b"telnetd [" in boot.stdout
            and b"doom\r\n" in boot.stdout
            and b" adding doom1.wad\r\n" in boot.stdout
            and status.encode() in boot.stderr.splitlines(),
            "Missing flash boot or local play",
        )
        print(f"Offline {mirror}, MII {clocks}: {count - 1} game pictures without a viewer")


if __name__ == "__main__":
    main(*sys.argv[1:])
