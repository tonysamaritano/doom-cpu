"""Exercise the real NuttX MMC/SD and FAT stack through the shield pins."""

import struct
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require


def fat32(path, wad=None, *, large=False, alias=b"DOOM1   WAD"):
    boot = bytearray(512)
    boot[:11] = b"\xeb\x58\x90MSDOS5.0"
    # Use a sparse 12 GiB card to exercise totals above the RD32 word size.
    sectors, cluster, table = (12 * 2048 * 1024, 64, 3072) if large else (131072, 1, 1024)
    start_data = 32 + 2 * table
    clusters = (sectors - start_data) // cluster
    struct.pack_into(
        "<HBHBHHBHHHII", boot, 11, 512, cluster, 32, 2, 0, 0, 248, 0, 63, 255, 0, sectors
    )
    struct.pack_into("<IHHIHH", boot, 36, table, 0, 0, 2, 1, 6)
    boot[64] = 128
    boot[66] = 41
    boot[71:90] = b"NO NAME    FAT32   "
    boot[510:] = b"\x55\xaa"
    blocks = (wad.stat().st_size + 511) // 512 if wad else 0
    used = 1 + (1 + blocks if wad else 0)
    info = bytearray(512)
    struct.pack_into("<I", info, 0, 0x41615252)
    struct.pack_into("<III12xI", info, 484, 0x61417272, clusters - used, used + 2, 0xAA550000)
    with path.open("wb") as card:
        card.truncate(sectors * 512)
        for start in (0, 6):
            card.seek(512 * start)
            card.write(boot + info)
        for start in (32, 32 + table):
            card.seek(512 * start)
            entries = [0xFFFFFF8, 0xFFFFFFF, 0xFFFFFFF]
            if wad:
                entries += [0xFFFFFFF, *range(5, 4 + blocks), 0xFFFFFFF]
            card.write(struct.pack(f"<{len(entries)}I", *entries))
        if wad:
            require(not large, "WAD fixture uses single-sector clusters")
            card.seek(512 * 2080)
            card.write(struct.pack("<11sB14xHI", b"DOOMOS     ", 16, 3, 0))
            card.seek(512 * 2081)
            card.write(struct.pack("<11sB14xHI", b".          ", 16, 3, 0))
            card.write(struct.pack("<11sB14xHI", b"..         ", 16, 0, 0))
            card.write(struct.pack("<11sB14xHI", alias, 32, 4, wad.stat().st_size))
            card.seek(512 * 2082)
            card.write(wad.read_bytes())


def add_long_name(path, offset, filename, alias):
    # Insert a single VFAT entry before the corresponding 8.3 record.
    name = filename.encode("utf-16-le")
    if len(name) < 26:
        name = (name + b"\0\0").ljust(26, b"\xff")
    checksum = 0
    for byte in alias[:11]:
        checksum = (((checksum & 1) << 7) + (checksum >> 1) + byte) & 0xFF
    with path.open("r+b") as card:
        card.seek(offset)
        card.write(
            struct.pack("<B10sBxB12s2x4s", 0x41, name[:10], 15, checksum, name[10:22], name[22:])
        )
        card.write(alias)


# Exercise the storage profile's read-only shell on synthetic cards only.
DEVICE_REDIRECTS = tuple(
    b"echo TEST " + op + b" /dev/" + device
    for device in (b"mmcsd0", b"sd0")
    for op in (b">", b">>")
)
BACKGROUND_ERRORS = (
    b"echo TEST > /mnt/sd/x &",
    b"echo TEST > /nope/x &",
    b"echo TEST > /dev/null &",
    b"cat < /nope/input &",
)


def shell_dialog(path):
    commands = (
        b"\x1b[A",  # Startup commands must not enter interactive history.
        *DEVICE_REDIRECTS,
        *BACKGROUND_ERRORS,
        b"cat /etc/init.d/rcS",
        b"ls /mnt",
        b"cd /mnt/sd",
        b"pwd",
        b"echo TEST > NOFILE.TXT",
        b"ls",
        b"cd DOOMOS",
        b"echo TEST > DOOM1.WAD",
        b"pwd",
        b"ls -l",
        b"cd ..",
        b"pwd",
        b"df -h",
        b"echo HISTORY",
        b"\x1b[A",  # Up repeats the previous command.
        b"ec\t EDIT",
        b"echo " + b"x" * 122 + b"echo FRAGMENT",
        b"doom card",
    )
    # The scan runs on the supervisor after NSH has already prompted.
    steps = [(PROMPT, command) for command in commands]
    steps += [(b"TBT HOME\r\n", b"ls"), (PROMPT, b"echo DONE")]
    path.write_text("".join(f"{marker.hex()} {command.hex()}0d\n" for marker, command in steps))


def check_shell(output):
    require(output.count(b"telnetd [") == 1, "Up repeated the startup script")
    require(
        output.count(b"nsh: echo: open failed: 6\r\n") == len(DEVICE_REDIRECTS),
        "raw devices must not be shell files",
    )
    require(
        output.count(b"nsh: sh: launch failed: ") == len(BACKGROUND_ERRORS),
        "missing background command failure",
    )
    require(b"command not found" not in output, "missing shell command")
    require(b"\r\ntelnetd &\r\n" in output, "no firmware startup script")
    require(b"\r\n sd/\r\n" in output, "missing card at boot")
    require(output.count(b"\r\n/mnt/sd\r\n") == 2, "wrong working directory after cd ..")
    require(b"\r\n/mnt/sd/DOOMOS\r\n" in output, "relative cd failed")
    require(b"/mnt/sd/DOOMOS \x1b[1;36mUAC\x1b[0m " + PROMPT in output, "wrong prompt")
    require(b" NOFILE.TXT\r\n" not in output.partition(b"ls\r\n")[2], "cached a forbidden create")
    require(
        output.count(b"nsh: echo: open failed: 30\r\n") == 2,
        "expected EROFS on create and truncate",
    )
    require(b"Read This.txt" in output, "lost long filename")
    require(b"4196020 DOOM1.WAD" in output, "missing game in long listing")
    usage = output.partition(b"df -h\r\n")[2].partition(b"\x1b")[0]
    require(b"vfat" in usage and b"/mnt/sd\r\n" in usage, "no disk usage")
    require(output.count(b"\r\nHISTORY\r\n") == 2, "history did not recall last command")
    require(b"\r\nEDIT\r\n" in output, "command completion failed")
    require(
        b"Line too long" in output and b"\r\nFRAGMENT\r\n" not in output, "split overlong command"
    )
    require(b"game candidate" in output, "library scan failed")
    require(b"DOOMOS/" in output.partition(b"TBT HOME\r\n")[2], "card not restored after scan")


def probe(root, guest, case):
    named = case == "load-named"
    if named:
        case = "load"
    install = case.startswith("install") or case in ("duplicate", "conflict", "whole")
    fixture = (
        case in ("write", "slow", "fence")
        or case.startswith("cut-")
        or case in ("bad-read", "bad-write", "full")
    )
    edition = case.startswith("edition")
    if edition:
        guest = guest.with_name("nuttx-library-edition.bin")
    if fixture:
        guest = guest.with_name("nuttx-library-volume.bin")
    if install:
        guest = guest.with_name(
            "nuttx-library-whole.bin" if case == "whole" else "nuttx-library-install.bin"
        )
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, card = (Path(tmp) / name for name in ("pins", "dialog", "sd"))
        # The simulated volume fixture uses normal Home for the block guard,
        # dashboard bypass for its existing file and removal checks.
        pins.write_text("initial 0\n" if case == "fence" else "initial 8\n")
        cmd = b"doom sd" if case == "load" else b"doom card"
        if named:
            cmd = b"doom sd MYDOOM19.WAD"
        if edition:
            # The shell must select the second edition even with shareware first.
            steps = [b"doom transfer", b"doom sd DOOM.WAD"]
            if case == "edition-bad":
                steps = steps[1:]
            elif case == "edition-heretic":
                steps = [b"heretic"]
            elif case == "edition-full":
                steps = steps[:1]
            dialog.write_text(
                "".join(
                    f"{mark.hex()} {line.hex()}0d\n"
                    for mark, line in zip((PROMPT, b"TBT HOME\r\n"), steps)
                )
            )
        elif case == "shell":
            shell_dialog(dialog)
        elif case == "large":
            dialog.write_text(
                f"{PROMPT.hex()} {b'df -h'.hex()}0d\n{PROMPT.hex()} {b'echo DONE'.hex()}0d\n"
            )
        else:
            dialog.write_text(f"{PROMPT.hex()} {cmd.hex()}0d\n")
        options = []
        if case != "missing":
            wad = root.parent / "downloads/doom-shareware/doom1.wad"
            existing = case in (
                "fence",
                "edition",
                "edition-bad",
                "edition-heretic",
                "duplicate",
                "conflict",
                "install-broken",
                "install-read",
                "install-lower",
            )
            if existing:
                sample = bytearray(wad.read_bytes()[:17921])
                if case == "edition-bad":
                    sample = b"\xa5" * 20480 + b"\xa4"
                if case == "edition-heretic":
                    sample = struct.pack("<4sII", b"IWAD", 1, 12) + b"\xa5" * (20482 - 12)
                if case == "conflict":
                    sample[-1] ^= 1
                wad = Path(tmp) / "sample"
                wad.write_bytes(sample)
            alias = b"HERETICAWAD" if case == "edition-heretic" else b"DOOM1   WAD"
            fat32(
                card,
                wad if existing or case in ("load", "list", "shell") else None,
                large=case == "large",
                alias=b"MYDOOM19WAD" if named else alias,
            )
            if case == "edition":
                # Interrupted installations may occupy all four slots at boot.
                with card.open("r+b") as out:
                    out.seek(512 * 2081 + 96)
                    for suffix in b" ABC":
                        out.write(struct.pack("<7sB3sB20x", b"HERETIC", suffix, b"WAD", 32))
            if case == "shell":
                alias = struct.pack("<11sB20x", b"READTH~1TXT", 32)
                add_long_name(card, 512 * 2080 + 32, "Read This.txt", alias)
            if case == "edition-bad":
                with card.open("r+b") as out:
                    out.seek(512 * 2081 + 64)
                    out.write(b"DOOM    WAD")
            if case == "install-lower":
                alias = struct.pack("<11sB14xHI", b"DOOM1   WAD", 32, 4, wad.stat().st_size)
                add_long_name(card, 512 * 2081 + 64, "doom1.wad", alias)
            if case == "install-broken":
                # Valid length in the directory, but only one readable cluster.
                with card.open("r+b") as out:
                    for first in (32, 1056):
                        out.seek(512 * first + 4 * 4)
                        out.write(struct.pack("<I", 0x0FFFFFFF))
            if case == "invalid":
                with card.open("r+b") as out:
                    out.seek(510)
                    out.write(b"\0\0")
            options = ["--sd", card]
            if case in ("low", "slow", "install-slow"):
                options += ["--sd-fault", "low" if case == "low" else "slow:2048"]
            if case == "fence":
                options += ["--sd-fault", "0"]  # Remove at the first permitted write.
            if case.startswith("cut-"):
                options += ["--sd-fault", case[4:]]
            if case in ("bad-read", "bad-write"):
                # Cluster 4 starts the 16 KiB prefix. The second file
                # follows 32 sectors later in the synthetic volume.
                options += ["--sd-fault", case[4:] + ":2115"]
            if case == "install-read":
                options += ["--sd-fault", "error:2082"]
            if case == "install-corrupt":
                # Inside the file body, beyond the directory cluster.
                options += ["--sd-fault", "read:2096"]
            if case in ("full", "edition-full"):
                with card.open("r+b") as out:
                    out.seek(512 + 488)
                    out.write(struct.pack("<I", 0))
        stop = "SD verified doom1.wad" if case == "load" else "SD done"
        if case in ("shell", "large"):
            stop = "DONE"
        if case == "edition":
            stop = "SD edition ready"
        if fixture or install or case in ("edition-bad", "edition-full", "edition-heretic"):
            stop = "TBT HOME"
        # Stuck MISO now exercises two distinct probes, boot and an explicit
        # rescan. A third automatic retry at Home would exceed this window.
        if case == "low":
            stop = "TBT HOME"
        limit = {"whole": 3_500_000_000, "load": 1_000_000_000, "low": 320_000_000}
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
            check=False,
            capture_output=True,
        )
        print(
            run.stdout.decode("ascii", "replace"),
            run.stderr.decode("ascii", "replace"),
            flush=True,
        )
        run.check_returncode()
        expected = b"SD FAT32 64 MiB" if case == "valid" else b"SD unavailable"
        if case == "edition":
            require(b"SD saved /mnt/sd/DOOMOS/DOOM.WAD" in run.stdout, "wrong edition slot")
            require(b"SD verified doom.wad" in run.stdout, "wrong edition selected")
            require(b"writes 0 changed 0" not in run.stderr, "no edition save")
            require(b"SD edition ready" in run.stdout, "wrong handoff")
            return
        if case == "edition-heretic":
            require(b"SD verified heretic.wad" in run.stdout, "wrong edition selected")
            require(b"SD heretic dispatched" in run.stdout, "wrong engine")
            require(b"TBT HOME" in run.stdout, "did not return to Home")
            require(b"writes 0 changed 0" in run.stderr, "unexpected card write")
            return
        if case in ("edition-bad", "edition-full"):
            require(b"SD verified" not in run.stdout, "published wrong edition")
            expected = b"SD unavailable -8" if case == "edition-bad" else b"SD selected -28"
        if case == "large":
            row = next(row for row in run.stdout.splitlines() if row.endswith(b" /mnt/sd"))
            require(row.split()[1:4] == [b"11G", b"32K", b"11G"], "incorrect large volume totals")
            expected = b"DONE\r\n"
        if case == "shell":
            check_shell(run.stdout)
            expected = b"DONE\r\n"
        if case == "list":
            expected = b"game candidate"
        if case == "load":
            # SW2 bypasses Home. Only the initial panel clear should finish.
            require(b"LCD frames 1," in run.stderr, "unexpected dashboard during SD load")
            expected = b"SD verified"
        if install:
            require(b"TBT HOME" in run.stdout, "did not recover after installation")
            if case == "install-read":
                require(b"SD commit -19" in run.stdout, "saved to a failing device")
                require(b"writes 0 changed 0" in run.stderr, "unexpected media write")
            elif case == "install-corrupt":
                require(b"SD commit -5" in run.stdout, "corrupt readback accepted")
                require(b"SD saved" not in run.stdout, "reported corrupt save")
            elif case in ("duplicate", "install-lower"):
                require(b"SD commit 1" in run.stdout, "did not detect duplicate")
                require(b"writes 0 changed 0" in run.stderr, "rewrote a duplicate")
            else:
                name = b"DOOM1A.WAD" if case in ("conflict", "install-broken") else b"DOOM1.WAD"
                require(b"SD saved /mnt/sd/DOOMOS/" + name in run.stdout, "wrong slot")
                require(b"SD commit 0" in run.stdout, "failed to verify installation")
                require(b"writes 0 changed 0" not in run.stderr, "missing save")
            return
        if fixture:
            require(b"TBT HOME" in run.stdout, "did not recover to Home")
            require(b"SD remounted clean" in run.stdout, "could not remount safely")
        if case == "fence":
            require(
                b"SD test 0" in run.stdout and b"SD removed" in run.stderr, "block guard failed"
            )
            require(b"writes 0 changed 0" in run.stderr, "unexpected media write")
            return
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
