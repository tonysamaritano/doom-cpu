"""Exercise the production ROM through NOR pins, including UART rescue."""

from pathlib import Path
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/arty"))
from flash import pack


def check(simulator, guest, magic, limit):
    with TemporaryDirectory(dir=".") as directory:
        slot = Path(directory) / "slot.bin"
        pins = Path(directory) / "switches"
        pins.write_text("initial 128\n")
        payload = guest.read_bytes()
        good = pack(payload, magic, limit)
        if good[:4] != b"RD01" or pack(b"abc", magic, limit)[16:] != b"abc\0":
            raise ValueError("Unexpected slot layout")
        for invalid, size in [(b"", limit), (payload, 4), (b"abc", 3)]:
            try:
                pack(invalid, magic, size)
            except ValueError:
                continue
            raise ValueError("Packer accepted invalid size")

        def boot(data, reads, *, bypass=False, upload=False):
            slot.write_bytes(data)
            args = [simulator, "--flash", slot, "--console"]
            if upload:
                # The simulator requires RECOVERY, probes BOOT, tries a
                # premature G, then transfers and verifies the timer guest.
                args.append(guest)
            if bypass:
                args.extend(["--pins", pins])
            success = not bypass and data == good
            marker = "OK" if success or upload else "RECOVERY"
            args.extend(["--stop-on-line", marker, "--cycles", "3000000"])
            result = subprocess.run(args, capture_output=True, timeout=20)
            uart = (b"FLASH OK\n" if success else b"") + marker.encode() + b"\n"
            state = f"Flash words {reads}, LCD frames 0, executing {int(success or upload)}"
            if (
                result.returncode
                or result.stdout != uart
                or state.encode() not in result.stderr.splitlines()
            ):
                raise RuntimeError(
                    f"Expected {uart!r}, {state}: {result.stdout!r} {result.stderr!r}"
                )

        count = len(good) // 4
        boot(good, count)
        boot(good, 0, bypass=True, upload=True)
        boot(b"", 1, upload=True)
        boot(b"BAD!" + good[4:], 1)
        for size in (0, 1, limit + 4):
            boot(struct.pack("<3I", magic, size, size ^ 0xFFFFFFFF), 2)
        boot(good[:8] + good[4:8] + good[12:], 3)
        boot(good[:-4], count)
        boot(good[:-1] + bytes([good[-1] ^ 1]), count, upload=True)


if __name__ == "__main__":
    sim, timer, magic, size = sys.argv[1:]
    check(sim, Path(timer), int(magic, 0), int(size))
