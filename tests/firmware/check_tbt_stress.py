"""Run the supervisor against aborts, an early wake and two fatal exit paths."""

from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require


def exercise(root, guest, fault):
    runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
    fatal = b"Console unavailable. Reset required."
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins = Path(tmp) / "pins"
        pins.write_text(f"initial {fault}\n")
        dialog = Path(tmp) / "dialog"
        dialog.write_text(
            f"{fatal.hex()} {b'doom'.hex()}0d\n{PROMPT.hex()} {b'echo DONE'.hex()}0d\n"
        )
        run = subprocess.run(
            [
                runner,
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--stop-on-line",
                "DONE\r",
                "--cycles",
                "325000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        log = run.stdout
        print(log[:320], log[-250:], flush=True)
        run.check_returncode()
    require(log.count(b"DEVICE CHECK OK") == 1, "VFS checks did not complete")
    count = 10 if fault else 1000
    require(b"STRESS FAILED" not in log and log.count(b"TBT HOME") == count, "Lost a child")
    require(
        f"{count} REAPS".encode() in log and log.count(b"Console busy") == 4, "Concurrent launch"
    )
    require(b"Display unavailable" in log and b"Invalid game heap pointer" in log, "Lost fault")
    require([b"DRAIN BLOCKED", b"GUARD BLOCKED", b"STUCK CHILD"][fault] in log, "Wrong fault")
    require(log.count(fatal) == 2, "Unsafe restart accepted")


if __name__ == "__main__":
    root, guest = map(Path, sys.argv[1:3])
    for fault in range(3):
        exercise(root, guest, fault)
