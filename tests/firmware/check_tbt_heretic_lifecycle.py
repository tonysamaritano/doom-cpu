"""Exercise Heretic's game menus and held controls on disposable simulated media."""

import csv
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import symbols_for
from check_tbt_storage import fat32


def drive(pins, dialog):
    start = b"HERETIC E1M1\r\n"
    edges = ["initial 8"]
    steps = []
    for save in (True, False):
        edges.extend([f"after {start.hex()}", "100000 0"])
        # Enter Game Files, select Save or Load, then confirm slot one.
        actions = [(25, 128), (36, 16), (47, 16), (58, 1)]
        actions += [(76, 16), (89, 1), (123, 1), (137, 1)] if save else [(84, 1), (123, 1)]
        for t, key in actions:
            edges.extend([f"{t * 1000000} {key}", f"{(t + 5) * 1000000} 0"])
        steps.extend([(start, b"usleep 3100000"), (PROMPT, b"heretic quit")])
    edges.extend([f"after {start.hex()}", "100000 0"])
    pins.write_text("\n".join(edges) + "\n")
    dialog.write_text("".join(f"{m.hex()} {c.hex()}0d\n" for m, c in steps))


def run(dump, root, guest, wad, base):
    address = symbols_for(dump, guest)
    image = guest.read_bytes()
    offset = int(address("__iwad_start"), 16) - base
    limit = int(address("__iwad_end"), 16) - base
    require(len(image) <= offset and 0 < wad.stat().st_size <= limit - offset, "Invalid DDR layout")
    # Compare against the edition digest in this guest, without a second pin.
    digest = int(address("heretic"), 16) - base
    content = wad.read_bytes()
    require(
        hashlib.sha256(content).digest() == image[digest : digest + 32], "Unsupported Heretic IWAD"
    )
    print("Lifecycle guest SHA256", hashlib.sha256(image).hexdigest(), flush=True)
    calls = (
        "heretic_run",
        "heretic_G_DoSaveGame",
        "heretic_raven_store",
        "heretic_G_DoLoadGame",
        "heretic_raven_load",
        "heretic_P_UnArchivePlayers",
    )
    pcs = {int(address(name), 16): name for name in calls}
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        preload, card, pins, dialog, trace = (
            Path(tmp) / name for name in ("ddr", "card", "pins", "dialog", "trace")
        )
        preload.write_bytes(image.ljust(offset, b"\0") + content)
        fat32(card)
        drive(pins, dialog)
        result = subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                "--sd",
                card,
                "--meter-fixture",
                "--flash",
                guest,
                "--mii-off",
                "--console",
                preload,
                "--preload",
                "--pins",
                pins,
                "--dialog",
                dialog,
                "--events",
                trace,
                ",".join(f"{pc:x}" for pc in pcs),
                "--stop-on-line",
                "TEST FINISHED\r",
                "--cycles",
                "950000000",
            ],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        out = result.stdout
        print(out.decode("ascii", "replace"), flush=True)
        if result.returncode:
            print(result.stderr.decode("ascii", "replace")[-800:])
        result.check_returncode()
        with trace.open() as rows:
            seen = [pcs[int(row["pc"])] for row in csv.DictReader(rows) if row["event"] == "retire"]
        require(seen == [*calls[:3], calls[0], *calls[3:], calls[0]], f"Wrong lifecycle {seen}")
        for tag in (
            b"HERETIC DAMAGED PARTNER",
            b"RECOVERY MESSAGE OK",
            b"LOCAL REPLAY OK",
            b"VIEWER REPLAY OK",
            b"PITCH OK",
            b"CENTER OK",
            b"TEST FINISHED",
        ):
            require(tag in out, f"Missing {tag!r}")
        for tag in (b"CHORD REPLAY OK", b"RELEASE OK", b"TBT HOME"):
            require(out.count(tag) == 2, f"Expected two {tag!r}")


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:5]), int(sys.argv[5], 0))
