"""Exercise the browser pipe without a display, socket, game data or board."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "src/doom-stream"))
from relay import CONTROL, Relay


def handoff():
    class Pipe:
        def is_closing(self):
            return False

        def write(self, data):
            sent.append(CONTROL.unpack(data))

    sent = []
    game = Relay(Pipe())
    desktop = game.join("desktop")
    game.control(desktop, CONTROL.pack(1, 1, 8))
    phone = game.join("phone")
    game.control(desktop, CONTROL.pack(2, 3, 12))
    game.control(phone, CONTROL.pack(0, 0, 0))
    game.control(phone, CONTROL.pack(4, 4, 0xFFFFFFFD))
    game.leave("phone")
    game.control(desktop, CONTROL.pack(0, 3, 12))
    game.control(desktop, CONTROL.pack(1, 2, 14))
    game.leave("desktop")
    if sent != [
        (1, 1, 8),
        (0, 1, 8),  # Release fire on takeover.
        (0, 1, 8),  # Phone starts at zero with no turn or tap.
        (4, 5, 5),
        (0, 5, 5),
        (0, 5, 5),  # Ignore desktop input from the spectator period.
        (1, 4, 7),
        (0, 4, 7),
    ]:
        raise RuntimeError(f"Controller handoff changed input history: {sent}")

    for n in range(4):
        phone.offer(n)
        desktop.offer(n)
        if desktop.frames.get_nowait() != n:
            raise RuntimeError("Stalled phone blocked desktop video")
    if phone.frames.get_nowait() != 3 or not phone.frames.empty():
        raise RuntimeError("Stalled phone queued old frames")


def replay(client):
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
    if len(sys.argv) == 1:
        handoff()
    else:
        replay(sys.argv[1])
