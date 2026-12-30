"""Exercise the real NuttX MMC/SD and FAT stack through the shield pins."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require


def fat32(path, wad=None):
    boot = bytearray(512)
    boot[:11] = b"\xeb\x58\x90MSDOS5.0"
    struct.pack_into("<HBHBHHBHHHII", boot, 11, 512, 1, 32, 2, 0, 0, 248, 0, 63, 255, 0, 131072)
    struct.pack_into("<IHHIHH", boot, 36, 1024, 0, 0, 2, 1, 6)
    boot[64] = 128
    boot[66] = 41
    boot[71:90] = b"NO NAME    FAT32   "
    boot[510:] = b"\x55\xaa"
    blocks = (wad.stat().st_size + 511) // 512 if wad else 0
    used = 1 + (1 + blocks if wad else 0)
    info = bytearray(512)
    struct.pack_into("<I", info, 0, 0x41615252)
    struct.pack_into("<III12xI", info, 484, 0x61417272, 131072 - 2080 - used, used + 2, 0xAA550000)
    with path.open("wb") as card:
        card.truncate(131072 * 512)
        for start in (0, 6):
            card.seek(512 * start)
            card.write(boot + info)
        for start in (32, 1056):
            card.seek(512 * start)
            entries = [0xFFFFFF8, 0xFFFFFFF, 0xFFFFFFF]
            if wad:
                entries += [0xFFFFFFF, *range(5, 4 + blocks), 0xFFFFFFF]
            card.write(struct.pack(f"<{len(entries)}I", *entries))
        if wad:
            card.seek(512 * 2080)
            card.write(struct.pack("<11sB14xHI", b"DOOMOS     ", 16, 3, 0))
            card.seek(512 * 2081)
            card.write(struct.pack("<11sB14xHI", b".          ", 16, 3, 0))
            card.write(struct.pack("<11sB14xHI", b"..         ", 16, 0, 0))
            card.write(struct.pack("<11sB14xHI", b"DOOM1   WAD", 32, 4, wad.stat().st_size))
            card.seek(512 * 2082)
            card.write(wad.read_bytes())


def probe(root, guest, case):
    install = case.startswith("install") or case in ("duplicate", "conflict", "whole")
    fixture = (
        case in ("write", "slow")
        or case.startswith("cut-")
        or case in ("bad-read", "bad-write", "full")
    )
    if fixture:
        guest = guest.with_name("nuttx-library-volume.bin")
    if install:
        guest = guest.with_name(
            "nuttx-library-whole.bin" if case == "whole" else "nuttx-library-install.bin"
        )
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, card = (Path(tmp) / name for name in ("pins", "dialog", "sd"))
        pins.write_text("initial 8\n")
        cmd = b"doom sd" if case == "load" else b"doom card"
        dialog.write_text(f"{PROMPT.hex()} {cmd.hex()}0d\n")
        options = []
        if case != "missing":
            wad = root.parent / "downloads/doom-shareware/doom1.wad"
            if case in ("duplicate", "conflict"):
                sample = bytearray(wad.read_bytes()[:17921])
                if case == "conflict":
                    sample[-1] ^= 1
                wad = Path(tmp) / "sample"
                wad.write_bytes(sample)
            fat32(card, wad if case in ("load", "list", "duplicate", "conflict") else None)
            if case == "invalid":
                with card.open("r+b") as out:
                    out.seek(510)
                    out.write(b"\0\0")
            options = ["--sd", card]
            if case in ("low", "slow", "install-slow"):
                options += ["--sd-fault", "low" if case == "low" else "slow:2048"]
            if case.startswith("cut-"):
                options += ["--sd-fault", case[4:]]
            if case in ("bad-read", "bad-write"):
                # Cluster 4 starts the 16 KiB prefix. The second file
                # follows 32 sectors later in the synthetic volume.
                options += ["--sd-fault", case[4:] + ":2115"]
            if case == "install-corrupt":
                # Inside the file body, beyond the directory cluster.
                options += ["--sd-fault", "read:2096"]
            if case == "full":
                with card.open("r+b") as out:
                    out.seek(512 + 488)
                    out.write(struct.pack("<I", 0))
        stop = "SD verified" if case == "load" else "SD done"
        if fixture or install:
            stop = "TBT HOME"
        limit = {"whole": 3_500_000_000, "load": 1_000_000_000, "low": 210_000_000}
        run = subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                *options,
                "--meter-fixture",
                "--flash",
                guest,
                "--mii-off",
                "--console",
                guest,
                "--preload",
                "--pins",
                pins,
                *([] if fixture or install else ["--dialog", dialog]),
                "--stop-on-line",
                stop + "\r",
                "--cycles",
                str(limit.get(case, 150_000_000)),
            ],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        print(
            run.stdout.decode("ascii", "replace"),
            run.stderr.decode("ascii", "replace"),
            flush=True,
        )
        run.check_returncode()
        expected = b"SD FAT32 64 MiB" if case == "valid" else b"SD unavailable"
        if case == "list":
            expected = b"game candidate"
        if case == "load":
            expected = b"SD verified"
        if install:
            require(b"TBT HOME" in run.stdout, "did not recover after installation")
            if case == "install-corrupt":
                require(b"SD commit -5" in run.stdout, "corrupt readback accepted")
                require(b"SD saved" not in run.stdout, "reported corrupt save")
            elif case == "duplicate":
                require(b"SD commit 1" in run.stdout, "did not detect duplicate")
                require(b"writes 0 changed 0" in run.stderr, "rewrote a duplicate")
            else:
                name = b"DOOM1A.WAD" if case == "conflict" else b"DOOM1.WAD"
                require(b"SD saved /mnt/sd/DOOMOS/" + name in run.stdout, "wrong slot")
                require(b"SD commit 0" in run.stdout, "failed to verify installation")
                require(b"writes 0 changed 0" not in run.stderr, "missing save")
            return
        if fixture:
            require(b"TBT HOME" in run.stdout, "did not recover to Home")
            require(b"SD remounted clean" in run.stdout, "could not remount safely")
        if case == "full":
            expected = b"SD test -28"
        if case.startswith("cut-"):
            require(
                b"SD removed" in run.stderr and b"SD test -" in run.stdout, "removal not observed"
            )
            return
        if fixture and case != "full":
            expected = b"SD test 0" if case in ("write", "slow") else b"SD test -104"
            require(b"writes 0 changed 0" not in run.stderr, "no writes")
        else:
            require(b"writes 0 changed 0" in run.stderr, "unexpected SD write")
        require(expected in run.stdout, f"SD {case} failed")


if __name__ == "__main__":
    for case in sys.argv[3:] or ("valid", "invalid", "missing"):
        cases = (f"cut-{i}" for i in range(51)) if case == "cuts" else [case]
        for name in cases:
            print("Testing", name, flush=True)
            probe(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), name)
