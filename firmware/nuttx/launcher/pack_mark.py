"""Read the two-tone UAC door marking from the pinned shareware IWAD at build time."""

from pathlib import Path
from struct import iter_unpack, unpack_from
import sys


def read_wad(raw):
    magic, count, start = unpack_from("<4sII", raw)
    table = raw[start : start + count * 16]
    if magic != b"IWAD" or len(table) != count * 16:
        raise ValueError("Expected the shareware IWAD")
    lumps = {}
    for at, size, name in iter_unpack("<II8s", table):
        if at + size > len(raw):
            raise ValueError("Truncated lump")
        lumps[name.rstrip(b"\0").decode("ascii")] = memoryview(raw)[at : at + size]
    palette = list(iter_unpack("3B", lumps["PLAYPAL"][:768]))

    def patch(name, w, h):
        data = lumps[name]
        if unpack_from("<HH", data) != (w, h):
            raise ValueError(f"Unexpected size of {name}")
        # Some full-height columns are split into several opaque posts.
        rows = [[0] * w for _ in range(h)]
        for x in range(w):
            pos = unpack_from("<I", data, 8 + 4 * x)[0]
            line = 0
            while pos < len(data) and data[pos] != 255:
                top, size = unpack_from("<BB", data, pos)
                if top != line or top + size > h or pos + size + 4 > len(data):
                    raise ValueError(f"Unexpected post in {name}")
                for y in range(size):
                    rows[top + y][x] = data[pos + 3 + y]
                line += size
                pos += size + 4
            if line != h or pos >= len(data):
                raise ValueError(f"Incomplete column in {name}")
        return rows

    return palette, patch


def door_mark(wad):
    _, patch = read_wad(wad)
    door = patch("DOOR2_1", 96, 96)
    shades = {149: 0, 148: 1, 147: 2, 137: 2, 146: 3}
    for x in range(21, 75):
        yield [shades[door[y][x]] for y in range(33, 60)]


if __name__ == "__main__":
    source, target = map(Path, sys.argv[1:])
    with target.open("w", encoding="ascii") as out:
        print("static const uint8_t mark[54][27] = {", file=out)
        for column in door_mark(source.read_bytes()):
            print("{" + ",".join(map(str, column)) + "},", file=out)
        print("};", file=out)
