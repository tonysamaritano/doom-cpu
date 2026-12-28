"""Compile the launcher's indexed sprite sheet into read-only C arrays."""

from pathlib import Path
from struct import unpack_from
import sys
import zlib


def unpack(png):
    # The source format is deliberately narrow: 8-bit indexed, noninterlaced,
    # no per-row predictors. The firmware needs neither PNG nor a decoder.
    if png[:8] != b"\x89PNG\r\n\x1a\n" or unpack_from(">2I5B", png, 16) != (
        512,
        696,
        8,
        3,
        0,
        0,
        0,
    ):
        raise ValueError("Expected a 512 x 696 indexed sheet")
    chunks = {}
    pos = 8
    while pos < len(png):
        length, name = unpack_from(">I4s", png, pos)
        end = pos + 8 + length
        if zlib.crc32(png[pos + 4 : end]) != unpack_from(">I", png, end)[0]:
            raise ValueError(f"Damaged {name!r} chunk")
        chunks[name] = chunks.get(name, b"") + png[pos + 8 : end]
        pos = end + 4
    if len(chunks[b"PLTE"]) != 256 * 3:
        raise ValueError("Expected a full 256-entry palette")
    pixels = zlib.decompress(chunks[b"IDAT"])
    if len(pixels) != 696 * 513 or any(pixels[::513]):
        raise ValueError("Export with PNG filter 0")
    if chunks[b"tRNS"] != b"\xff" * 255 + b"\0" or set(pixels).intersection(range(223, 255)):
        raise ValueError("Reserve 223..254 for UI colors and 255 for transparency")
    return chunks[b"PLTE"][: 223 * 3], pixels


def pack(source, target):
    palette, pixels = unpack(source.read_bytes())
    sprites = [
        ("sky", 0, 0, 512, 140),
        ("towers", 0, 140, 512, 112),
        ("gate", 0, 252, 168, 136),
        ("chip", 168, 252, 168, 136),
        ("terminal", 336, 252, 168, 136),
        ("title", 0, 388, 252, 108),
        ("badge", 252, 388, 136, 58),
        ("hangar", 0, 496, 320, 200),
    ]
    with target.open("w", encoding="ascii") as out:
        print("#include <stdint.h>", file=out)
        print("static const uint8_t colors[] = {" + ",".join(map(str, palette)) + "};", file=out)
        for name, x, y, w, h in sprites:
            print(f"static const uint8_t {name}[{h}][{w}] = {{", file=out)
            for row in range(y, y + h):
                start = 513 * row + x + 1
                print("{" + ",".join(map(str, pixels[start : start + w])) + "},", file=out)
            print("};", file=out)


if __name__ == "__main__":
    pack(*map(Path, sys.argv[1:]))
