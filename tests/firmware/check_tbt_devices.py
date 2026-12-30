"""Exercise the NuttX device namespace and file operations on both SoCs."""

from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require


def check_devices(root, guest, collision=False):
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog = (Path(tmp) / name for name in ("pins", "dialog"))
        # Bypass the splash. Registration must not depend on entering Home.
        pins.write_text("initial 4\n" if collision else "initial 8\n")
        commands = [b"ls /dev", b"doom" if collision else b"rdperf", b"echo DEVICES-DONE"]
        dialog.write_text("".join(f"{PROMPT.hex()} {cmd.hex()}0d\n" for cmd in commands))
        run = subprocess.run(
            [
                root / "arty-console-stream-tft-sim/app/arty_game_sim",
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--stop-on-line",
                "DEVICES-DONE\r",
                "--cycles",
                "40000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
    if collision:
        require(
            b"Console devices unavailable" in run.stdout and b"Console unavailable" in run.stdout,
            "Registration failure did not leave the shell available",
        )
        require(
            b"rdpower0" in run.stdout
            and not any(name in run.stdout for name in (b"rdpanel0", b"rdbuttons0", b"rdperf0")),
            "Wrong driver registration rollback",
        )
        return
    for device in (b"rdpanel0", b"rdbuttons0", b"rdpower0", b"rdperf0"):
        require(run.stdout.count(device) == 1, f"Missing or duplicate {device!r}")
    require(b"cycles " in run.stdout and b" CPI " in run.stdout, "No counter sample")


def check_reads(root, guest, metered):
    runner = "arty-power-tft-sim" if metered else "arty-console-stream-tft-sim"
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins = Path(tmp) / "pins"
        pins.write_text("initial 16\n" if metered else "initial 0\n")
        options = ["--meter-fixture", "--flash", guest, "--mii-off"] if metered else []
        run = subprocess.run(
            [
                root / runner / "app/arty_game_sim",
                *options,
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--stop-on-line",
                # The first read check can share a line with the NSH prompt.
                # The duplicate launch after the checks always starts a line.
                "Console busy\r",
                "--cycles",
                "40000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
        require(
            b"IWAD WINDOW OK" in run.stdout
            and b"DEVICE CHECK OK" in run.stdout
            and (b"METER CHECK OK" in run.stdout) == metered,
            "Driver read check failed",
        )


if __name__ == "__main__":
    root, guest, stress = map(Path, sys.argv[1:])
    check_devices(root, guest)
    check_devices(root, stress, collision=True)
    for metered in (False, True):
        check_reads(root, stress, metered)
