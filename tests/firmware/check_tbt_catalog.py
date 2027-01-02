"""Index an ordinary FAT directory before NSH, with no writes or game launch."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_tbt_storage import add_long_name, fat32


def populate(card, wad):
    # Put the shareware image under a noncanonical long name. Directory
    # order is deliberately different from the order in the launcher.
    fat32(card, wad)
    first = 4 + (wad.stat().st_size + 511) // 512
    files = [
        (b"HERETIC WAD", b"IWAD", 12),
        (b"HERETICAWAD", b"IWAD", 12),
        (b"HERETICBWAD", b"IWAD", 12),
        (b"HERETICCWAD", b"IWAD", 12),
        (b"PATCH   WAD", b"PWAD", 12),
        (b"NOTES   TXT", b"IWAD", 12),
        (b"BROKEN  WAD", b"IWAD", 0xFFFFFFF0),
    ]
    with card.open("r+b") as f:
        for base in (32, 1056):
            f.seek(base * 512 + first * 4)
            f.write(struct.pack("<I", 0xFFFFFFF) * len(files))
        for base in (1, 7):
            f.seek(base * 512 + 488)
            used = first - 2 + len(files)
            f.write(struct.pack("<II", 131072 - 2080 - used, used + 2))
        directory = 2081 * 512 + 64
        for i, (name, tag, offset) in enumerate(files):
            cluster = first + i
            f.seek(directory + i * 32)
            f.write(struct.pack("<11sB14xHI", name, 32, cluster, 28))
            f.seek((2078 + cluster) * 512)
            f.write(struct.pack("<4sII16x", tag, 1, offset))
    alias = struct.pack("<11sB14xHI", b"MYDOOM~1WAD", 32, 4, wad.stat().st_size)
    add_long_name(card, directory + len(files) * 32, "My Doom.WaD", alias)


def check(root, guest, wad):
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        card, dialog, pins = [Path(tmp) / n for n in ("card", "dialog", "pins")]
        populate(card, wad)
        # SW2 bypasses the dashboard. Shell indexing must still work.
        pins.write_text("initial 8\n")
        commands = (b"doom list", b"doom sd Heretic.wad", b"echo DONE")
        dialog.write_text("".join(f"{PROMPT.hex()} {cmd.hex()}0d\n" for cmd in commands))
        run = subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                "--sd",
                card,
                "--meter-fixture",
                "--flash",
                guest,
                "--mii-off",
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
                "150000000",
            ],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        run.check_returncode()
        out = run.stdout
        require(0 <= out.find(b"SD index 7\r\n") < out.find(PROMPT), "Missing boot index")
        require(out.count(b"ENGINE NEEDED") == 5, "Shell accepted unsupported IWAD")
        require(b"TBT 0" not in out and b"DONE\r\n" in out, "Shell bypass failed")
        for name, kind in [
            (b"My Doom.WaD", b"SHAREWARE"),
            (b"HERETIC.WAD", b"ENGINE NEEDED"),
            *((f"HERETIC{suffix}.WAD".encode(), b"ENGINE NEEDED") for suffix in "ABC"),
            (b"PATCH.WAD", b"ADD-ON"),
            (b"BROKEN.WAD", b"INVALID"),
        ]:
            require(
                any(name in line and kind in line for line in out.splitlines()), f"Bad entry {name}"
            )
        require(b"NOTES.TXT" not in out and b"TBT GAME" not in out, "Unexpected entry or launch")
        require(b"writes 0 changed 0" in run.stderr, "Catalog modified the card")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
