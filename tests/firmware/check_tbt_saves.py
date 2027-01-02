"""Drive the stock game menus on the storage guest with disposable FAT32 media."""

import csv
import struct
import zlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, require
from check_stream import symbols_for
from check_tbt_storage import fat32


def full_menu(card, mode):
    conflicts = mode == "conflicts"
    # Populate all six shareware slots, leaving every Heretic slot empty.
    # Copy slot three's A file over B.
    block = 5
    with card.open("r+b") as f:

        def entry(name, mode, cluster, size=0):
            f.write(struct.pack("<11sB14xHI", name.ljust(11), mode, cluster, size))

        f.seek(2080 * 512)
        entry(b"DOOMOS", 16, 3)
        for parent, current in ((2, 3), (3, 4)):
            f.seek((2078 + current) * 512)
            entry(b".", 16, current)
            entry(b"..", 16, parent if parent > 2 else 0)
        entries = f.tell()
        f.seek(2081 * 512 + 64)
        entry(b"SAVES", 16, 4)
        end = 0x0FFFFFFF
        chain = [end, end]
        for i in range(12):
            slot, bank = divmod(i, 2)
            which = 4 if i == 5 and mode != "ties" else i
            data = bytes([65 + which]) + bytes(0x2C000 - 2) + b"\x1d"
            generation = which + 1
            if conflicts:
                # Slot 4 loses A, slot 5 loses B, slot 6 is genuinely ambiguous.
                data = data[:99] + b"\x1d"
                if i == 0:
                    generation = 3
                if slot == 5:
                    generation = 11
            body = struct.pack("<4sIII", b"UAC1", 0, slot, generation) + data
            checksum = zlib.crc32(body, 0xFFFFFFFF) ^ 0xFFFFFFFF
            file = struct.pack("<I", checksum) + body
            if conflicts and i in (0, 3):
                # Damage the first title byte of the newer copy in each bank order.
                file = file[:20] + b"\0" + file[21:]
            if (mode == "ties" and bank) or (conflicts and i in (6, 9)):
                file = file[:16] + struct.pack("<I", (i ^ 1) + 1) + file[20:]
            f.seek(entries + i * 32)
            entry(f"SHR_{slot + 1}{'AB'[bank]}  SAV".encode(), 32, block, len(file))
            f.seek((2078 + block) * 512)
            if i == 3:
                bad = 2078 + block
            f.write(file)
            count = (len(file) + 511) // 512
            chain.extend(range(block + 1, block + count))
            chain.append(end)
            block += count
        for table in (32, 1056):
            f.seek(table * 512 + 12)
            f.write(struct.pack(f"<{len(chain)}I", *chain))
        for info in (1, 7):
            f.seek(info * 512 + 488)
            f.write(struct.pack("<II", 131072 - 2080 - (block - 2), block))
    return f"error:{bad}" if mode == "menu" else None


def slots(root, guest, fault=None, stop="Slot recovery OK"):
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        card, dialog, pins = [Path(tmp) / n for n in ("sd", "dialog", "pins")]
        fat32(card)
        if fault in ("menu", "conflicts", "ties"):
            fault = full_menu(card, fault)
        dialog.write_text(f"{PROMPT.hex()} {b'doom'.hex()}0d\n")
        pins.write_text("initial 8\n")
        run = subprocess.run(
            [
                root / "arty-storage-tft-sim/app/arty_game_sim",
                "--sd",
                card,
                *(["--sd-fault", str(fault)] if fault is not None else []),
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
                stop + "\r",
                "--cycles",
                "500000000",
            ],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        if run.returncode or stop.encode() not in run.stdout:
            print(run.stdout.decode("ascii", "replace"), flush=True)
            print(run.stderr.decode("ascii", "replace")[-500:], flush=True)
            raise AssertionError(f"Failed at fault {fault}")
        if stop == "Full conflicts OK":
            # Bound the exceptional twelve-archive scan separately from
            # the 500 ms prefix-only menu check in the guest.
            elapsed = re.search(rb"Six full conflicts (\d+) ms", run.stdout)
            require(elapsed and int(elapsed[1]) < 4500, "Full conflict scan stalled")
        if isinstance(fault, int):
            require(b"SD removed" in run.stderr, "Cut not reached")
        writes = int(re.search(rb"SD reads \d+ writes (\d+)", run.stderr)[1])
        print(f"{stop} fault={fault} writes={writes}", flush=True)
        if fault is None or isinstance(fault, str):
            print(run.stdout.decode("ascii", "replace"), flush=True)
        return writes


def sweep(root, guest):
    stop = "Slot writes OK"
    writes = slots(root, guest, stop=stop)
    for i in range(writes):
        slots(root, guest, i, stop)


def check_gaps(frames, requests):
    require([op for op, _ in requests] == ["list", "write", "list", "read"], "Unexpected save I/O")
    for op, clock in requests:
        # One picture may already be on its way to the panel when the
        # request starts. Include the next complete interval too.
        i = next(i for i, frame in enumerate(frames) if frame > clock)
        require(0 < i < len(frames) - 1, "Missing adjacent pictures")
        gap = max(frames[i] - frames[i - 1], frames[i + 1] - frames[i])
        print(f"Panel gap at {op}: {gap} clocks", flush=True)
        require(gap < 130_000_000, "No picture for two seconds")


def exercise(dump, root, guest):
    if guest.stem.endswith("-slots"):
        slots(root, guest)
        # Leave a zero-length file at the reserved name, then reuse it.
        slots(root, guest, 11, "Slot writes OK")
        slots(root, guest, "menu", "Full menu OK")
        slots(root, guest, "conflicts", "Slot conflicts OK")
        return slots(root, guest, "ties", "Full conflicts OK")
    symbol = symbols_for(dump, guest)
    names = {
        int(symbol(k), 16): k
        for k in (
            "M_SaveGame",
            "M_SaveSelect",
            "archive_save",
            "M_LoadSelect",
            "G_DoLoadGame",
            "P_UnArchivePlayers",
            "saves_recovered",
        )
    }
    operations = {int(symbol("saves_" + op), 16): op for op in ("list", "write", "read")}
    start = b"ST_Init: Init status bar."
    steps = [
        (PROMPT, b"doom"),
        (b"SD saved slot", b"usleep 200000"),
        (PROMPT, b"doom quit"),
        (b"TBT HOME", b"doom"),
        (b"SD loaded slot", b"usleep 200000"),
        (PROMPT, b"doom quit"),
        (b"TBT HOME", b"echo DONE"),
    ]
    keyboard = guest.stem.endswith("-keyboard")
    edges = ["initial 0"]
    # SW3 opens the menu, SW1 moves down, BTN0 selects and confirms.
    for save in [] if keyboard else [True, False]:
        edges.append(f"after {start.hex()}")
        taps = [(32, 128), (40, 16), (48, 16)]
        if save:
            taps.append((56, 16))
        taps.extend([(64, 1), (109, 1)])
        if save:
            taps.append((117, 1))
        for t, key in taps:
            edges.extend([f"{t * 1000000} {key}", f"{(t + 4) * 1000000} 0"])
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, dialog, card, trace = [Path(tmp) / n for n in ("pins", "dialog", "sd", "trace")]
        fat32(card)
        pins.write_text("\n".join(edges) + "\n")
        dialog.write_text("".join(f"{a.hex()} {b.hex()}0d\n" for a, b in steps))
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
                "--events",
                trace,
                ",".join(f"{pc:x}" for pc in names | operations),
                "--stop-on-line",
                "DONE\r",
                "--cycles",
                "650000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
        )
        print(run.stdout.decode("ascii", "replace"), flush=True)
        with trace.open() as stream:
            frames, calls, requests = [], [], []
            for row in csv.DictReader(stream):
                clock = int(row["count"])
                if row["event"] == "tft_end":
                    frames.append(clock)
                if row["event"] == "retire":
                    pc = int(row["pc"])
                    if pc in names:
                        calls.append(names[pc])
                    else:
                        requests.append((operations[pc], clock))
        check_gaps(frames, requests)
        print("Menu and archive calls", calls, flush=True)
        require(calls == list(names.values()), "Missing game save or load")
        run.check_returncode()
        if keyboard:
            require(b"Damaged partner installed" in run.stdout, "Missing damaged save")
            require(b"Keyboard events OK" in run.stdout, "Second keyboard not exercised")
        levels = re.findall(rb"SD (?:saved|loaded) slot 1 tic (\d+)", run.stdout)
        require(
            len(levels) == 2 and levels[0] == levels[1] and int(levels[0]) > 0, "Lost level time"
        )


if __name__ == "__main__":
    if sys.argv[-1] == "--cuts":
        sweep(*map(Path, sys.argv[2:4]))
    else:
        exercise(*map(Path, sys.argv[1:]))
