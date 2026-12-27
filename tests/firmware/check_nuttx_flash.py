"""Check the standalone link's shell override and the full serial NOR boot."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def shell_override(root, guest, runner):
    with TemporaryDirectory(dir=root / "arty-console-preload-rom") as directory:
        switches = Path(directory) / "switches"
        dialog = Path(directory) / "dialog"
        switches.write_text("initial 8\n")
        prompt = b"nsh> \x1b[K"
        command = b"echo SHELL-OK\r"
        dialog.write_text(f"{prompt.hex()} {command.hex()}\n")
        # Skip the second long SPI copy. SW2 is sampled inside the guest.
        shell = subprocess.run(
            [
                runner,
                "--console",
                guest,
                "--preload",
                "--pins",
                switches,
                "--dialog",
                dialog,
                "--stop-on-line",
                "SHELL-OK\r",
                "--cycles",
                "12000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
            check=True,
        )
        if not shell.stdout.endswith(prompt + command + b"\nSHELL-OK\r\n"):
            raise RuntimeError(f"SW2 did not select NSH: {shell.stdout!r}")


def check(root, guest, slot):
    shell_override(root, guest, root / "arty-console-lcd-sim/app/arty_game_sim")
    cold = subprocess.run(
        [
            root / "arty-flash-sim/app/arty_game_sim",
            "--flash",
            slot,
            "--panel",
            "--console",
            "--stop-on-line",
            "ST_Init: Init status bar.\r",
            "--cycles",
            "750000000",
        ],
        cwd=root / "arty-flash-rom",
        capture_output=True,
    )
    sys.stdout.buffer.write(cold.stdout)
    sys.stderr.buffer.write(cold.stderr)
    cold.check_returncode()
    status = f"Flash words {slot.stat().st_size // 4}, LCD frames 1, executing 1"
    if (
        not cold.stdout.startswith(b"FLASH OK\n")
        or b"nsh> doom\r\n" not in cold.stdout
        or b" adding doom1.wad\r\n" not in cold.stdout
        or status.encode() not in cold.stderr.splitlines()
    ):
        raise RuntimeError("Expected one flash copy, NSH autostart and one complete LCD frame")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
