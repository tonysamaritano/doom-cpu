"""Verify both override switches and cold boot before enabling board use."""

from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_flash import shell_override
from check_nuttx_telnet import require


def main(objdump, root, guest, slot, mirror="pico"):
    require(mirror in ("pico", "tft"), "Unknown mirror")
    variant = "stream-tft" if mirror == "tft" else "stream"
    root, guest, slot = map(Path, (root, guest, slot))
    shell_override(root, guest, root / f"arty-console-{variant}-sim/app/arty_game_sim")
    rom = root / "arty-flash-rom"
    command = [root / f"arty-flash-{variant}-sim/app/arty_game_sim", "--flash", slot, "--console"]
    with tempfile.TemporaryDirectory(dir=rom) as scratch:
        pins = Path(scratch) / "pins"
        pins.write_text("initial 128\n")
        rescue = subprocess.run(
            [*command, "--pins", pins, "--stop-on-line", "RECOVERY", "--cycles", "2000000"],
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
        boot = subprocess.run(
            [
                *command,
                "--events",
                Path(scratch) / "cold.csv",
                entry,
                "--frame-pc",
                entry,
                "--stop-after-frames",
                "1",
                "--cycles",
                "750000000",
            ],
            cwd=rom,
            capture_output=True,
        )
        sys.stdout.buffer.write(boot.stdout)
        sys.stderr.buffer.write(boot.stderr)
        boot.check_returncode()
        status = f"Flash words {slot.stat().st_size // 4}, LCD frames 1, executing 1"
        require(
            boot.stdout.startswith(b"FLASH OK\n")
            and b"telnetd [" in boot.stdout
            and b"doom\r\n" in boot.stdout
            and b" adding doom1.wad\r\n" in boot.stdout
            and status.encode() in boot.stderr.splitlines(),
            "Missing flash boot or stream listener",
        )


if __name__ == "__main__":
    main(*sys.argv[1:])
