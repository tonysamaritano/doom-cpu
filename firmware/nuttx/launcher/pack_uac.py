"""Build the launcher atlas from the same shareware IWAD as the game.

The loading screen must work before the second flash record is in DDR.
Keep the small set of indexed surfaces needed by the OS in the first record.
"""

from collections import Counter
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from pack_mark import read_wad

BLACK = (3, 8, 12)
WHITE = (225, 247, 247)
ICE = (145, 203, 216)
RAIL = (47, 84, 94)
AMBER = (255, 180, 67)
INKS = [BLACK, WHITE, ICE, RAIL, AMBER, (137, 236, 174), (10, 21, 27), (255, 105, 66)]
# Episode one animation origins in wi_stuff.c. The three phases are small
# opaque replacements for the corresponding locations on WIMAP0.
BEACONS = [
    (224, 104),
    (184, 160),
    (112, 136),
    (72, 112),
    (88, 96),
    (64, 48),
    (192, 40),
    (136, 16),
    (80, 16),
    (64, 24),
]


def mix(a, b, f):
    return tuple(round(x + (y - x) * f) for x, y in zip(a, b))


def word(c):
    r, g, b = c
    return (r >> 3) << 11 | (g >> 2) << 5 | b >> 3


def artwork(source):
    pal, patch = read_wad(source.read_bytes())
    door = patch("DOOR2_1", 96, 96)
    wall = patch("W28_5", 64, 64)
    lamp = patch("W46_38", 8, 16)
    track = patch("DOORTRAK", 8, 128)
    mountains = patch("SKY1", 256, 128)
    atlas = {}

    def surface(name, w, h, fn):
        atlas[name] = [[fn(x, y) for x in range(w)] for y in range(h)]

    def mark(x, y, scale, bg):
        # Keep the coverage of the four edge tones in the painted door logo.
        strength = {137: 0.72, 146: 1, 147: 0.69, 148: 0.31, 149: 0}
        tone = door[33 + y // scale][21 + x // scale]
        shade = mix(
            (238, 255, 255),
            (119, 173, 190),
            y // scale / 32 + (0.11 if scale > 1 and y % scale == scale - 1 else 0),
        )
        return mix(bg, shade, strength[tone])

    def boot(x, y):
        glow = max(0, 1 - ((x - 159.5) / 188) ** 2 - ((y - 86) / 108) ** 2)
        c = mix(BLACK, RAIL, glow * glow * 0.64)
        if x % 24 == 16 or y % 20 == 6:
            c = mix(c, ICE, 0.045 * glow)
        if y % 2:
            c = mix(c, BLACK, 0.12)
        if 79 <= x < 241 and 36 <= y < 117:
            c = mark(x - 79, y - 36, 3, c)
        return c

    def header(x, y):
        c = mix((39, 62, 71), BLACK, y / 34)
        if 10 <= x < 64 and 4 <= y < 31:
            c = mark(x - 10, y - 4, 1, c)
        return c

    def chart(index, x):
        shade = max(0, 1 - min(x, 319 - x) / 44)
        return mix(mix(pal[index], RAIL, 0.18), BLACK, 0.09 + 0.48 * shade)

    def gate(x, y):
        u = min(x, 319 - x)
        if u < 48:
            p = pal[wall[(y // 2) % 64][u // 2 + 17]]
            if 17 <= u < 33 and 73 <= y < 137:
                p = pal[lamp[((y - 73) % 32) // 2][(u - 17) // 2]]
                if p[0] > 2 * p[1] and p[0] > 40:
                    return mix((9, 57, 42), (200, 255, 206), min(1, ((p[0] - 40) / 128) ** 1.45))
                return p
            c = mix(p, BLACK, 0.45 + 0.3 * (1 - u / 48))
            dist = ((u - 24) ** 2 / 100 + (max(abs(y - 105) - 24, 0) / 11) ** 2) ** 0.5
            return mix(c, (57, 220, 126), 0.21 * max(0, 1 - dist / 1.9) ** 2)
        if u < 64:
            return mix(pal[track[y // 2][(u - 48) // 2]], BLACK, 0.4)
        p = pal[door[(y - 4) // 2][(x - 64) // 2]]
        return mix(
            p, BLACK, min(0.86, 0.44 * ((x - 159.5) / 96) ** 4 + 0.55 * ((y - 100) / 93) ** 4)
        )

    surface("splash", 320, 200, boot)
    surface("header", 320, 35, header)
    world = patch("WIMAP0", 320, 200)
    surface("phobos", 320, 200, lambda x, y: chart(world[y][x], x))
    surface("gate", 320, 144, lambda x, y: gate(x, y + 26))
    surface("sky", 256, 144, lambda x, y: mix(pal[mountains[14 + y * 3 // 4][x]], BLACK, 0.1))
    lights = []
    for i, (left, top) in enumerate(BEACONS):
        for frame in range(3):
            name = f"WIA0{i:02}{frame:02}"
            w, h = (24 if i == 1 else 8), (16 if i in (2, 3, 7, 8) else 8)
            tile = patch(name, w, h)
            if frame == 0:
                lights.extend((left, top, w, h))
            surface(name, w, h, lambda x, y: chart(tile[y][x], x + left))
    for name, a, b, h in (
        ("active", (255, 210, 139), (233, 148, 40), 23),
        ("rest", (44, 68, 76), (16, 28, 33), 23),
        ("lit", (255, 216, 141), AMBER, 5),
        ("dark", RAIL, (22, 47, 55), 5),
    ):
        surface(name, 1, h, lambda x, y: mix(a, b, y / (h - 1)))
    return atlas, lights


def quantize(atlas):
    # Median cut in the panel's color space. Preserve the control inks
    # exactly and reserve 255 for the unpainted-pixel test.
    hist = Counter(c for rows in atlas.values() for row in rows for c in row)
    bins = [list(sorted(hist))]

    def split(group):
        spans = [max(c[i] for c in group) - min(c[i] for c in group) for i in range(3)]
        return max(spans) * sum(hist[c] for c in group) ** 0.5, spans.index(max(spans))

    while len(bins) < 255 - len(INKS):
        group = max(bins, key=lambda g: split(g)[0])
        bins.remove(group)
        axis = split(group)[1]
        group.sort(key=lambda c: c[axis])
        total = sum(hist[c] for c in group)
        count = 0
        for i, c in enumerate(group[:-1], 1):
            count += hist[c]
            if count * 2 >= total:
                break
        bins.extend((group[:i], group[i:]))
    palette = INKS.copy()
    lookup = {}
    for group in bins:
        n = sum(hist[c] for c in group)
        lookup.update(dict.fromkeys(group, len(palette)))
        palette.append(tuple(round(sum(c[i] * hist[c] for c in group) / n) for i in range(3)))
    lookup.update({c: i for i, c in enumerate(INKS)})

    def closest(c):
        return min(
            range(len(palette)), key=lambda i: sum((v - w) ** 2 for v, w in zip(palette[i], c))
        )

    return palette, lookup, closest


def pack(source, target):
    atlas, lights = artwork(source)
    colors, lookup, nearest = quantize(atlas)
    with target.open("w", encoding="ascii") as out:

        def array(name, rows, kind="uint8_t"):
            print(f"static const {kind} {name}[] = {{", file=out)
            for row in rows:
                print(",".join(map(str, row)) + ",", file=out)
            print("};", file=out)

        array("palette", [[word(c) for c in colors] + [0]], "uint16_t")
        array("grid", [[nearest(mix(c, ICE, 0.13)) for c in colors]])
        array("shadow", [[nearest(mix(c, BLACK, 0.48)) for c in colors]])
        array("lamps", [lights])
        for name, rows in atlas.items():
            array(name, ([lookup[c] for c in row] for row in rows))
        print("static const uint8_t *const phases[] = {", file=out)
        print(",".join(name for name in atlas if name.startswith("WIA")), file=out)
        print("};", file=out)


if __name__ == "__main__":
    pack(*map(Path, sys.argv[1:]))
