"""Read the two-tone UAC door marking from the pinned shareware IWAD at build time."""

from pathlib import Path
from struct import iter_unpack, unpack_from
import sys


def door_mark(wad):
    magic, count, start = unpack_from("<4sII", wad)
    directory = wad[start : start + 16 * count]
    if magic != b"IWAD" or len(directory) != 16 * count:
        raise ValueError("Expected the shareware IWAD directory")
    for offset, size, name in iter_unpack("<II8s", directory):
        if name.rstrip(b"\0") == b"DOOR2_1":
            patch = wad[offset : offset + size]
            break
    else:
        raise ValueError("Missing DOOR2_1")
    if unpack_from("<HH", patch) != (96, 96):
        raise ValueError("Unexpected DOOR2_1 dimensions")

    # Only this door's opaque single-post columns. Preserve its edge shades.
    shades = {149: 0, 148: 1, 147: 2, 137: 2, 146: 3}
    for x in range(21, 75):
        pos = unpack_from("<I", patch, 8 + x * 4)[0]
        if patch[pos : pos + 2] != bytes([0, 96]) or patch[pos + 100] != 255:
            raise ValueError("Unexpected DOOR2_1 post")
        yield [shades[pixel] for pixel in patch[pos + 3 + 33 : pos + 3 + 60]]


if __name__ == "__main__":
    source, target = map(Path, sys.argv[1:])
    with target.open("w", encoding="ascii") as out:
        print("static const uint8_t mark[54][27] = {", file=out)
        for column in door_mark(source.read_bytes()):
            print("{" + ",".join(map(str, column)) + "},", file=out)
        print("};", file=out)
