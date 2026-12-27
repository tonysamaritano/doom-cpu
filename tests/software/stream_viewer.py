"""Exercise the browser pipe without a display, socket, game data or board."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def main(client):
    pixels = bytes(range(256)) * 250
    palette = struct.pack("!256H", *(i * 256 + 255 - i for i in range(256)))
    stripes = [pixels[i : i + 1280] for i in range(0, 64000, 1280)] + [palette]
    # The recorder includes 50 bytes before the UDP payload and a 4-byte CRC.
    # The RTL wire test checks these fields independently.
    with tempfile.TemporaryDirectory(dir=".") as directory:
        recording = Path(directory) / "viewer.mii"
        with recording.open("w") as out:
            for number in (7, 8, 9):
                for part in reversed(range(51)):
                    if number == 8 and part == 11:
                        continue
                    header = struct.pack("!4sIIH", b"IDX1", 0x12345678, number, part)
                    print((bytes(50) + header + stripes[part] + bytes(4)).hex(), file=out)
        args = ["--replay", recording]
        frames = subprocess.check_output([client, "--pipe", *args], timeout=10)
        expected = b"".join(struct.pack("!I", n) + palette + pixels for n in (7, 9))
        if frames != expected:
            raise RuntimeError("Browser pipe changed byte order or emitted an incomplete picture")
        report = subprocess.check_output([client, "--headless", *args], timeout=10)
        if not report.startswith(b"2 complete frames, 1 skipped, "):
            raise RuntimeError(f"Unexpected frame count {report!r}")


if __name__ == "__main__":
    main(sys.argv[1])
