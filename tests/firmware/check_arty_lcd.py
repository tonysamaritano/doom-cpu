"""Compare the ST7789 serial capture against native DEMO1 and the original IWAD."""

from pathlib import Path
import sys

from check_doom_index_display import read_playpal


def check_display(raster, frame, wad):
    data = raster.read_bytes()
    indices = frame.read_bytes()
    if len(data) != 240 * 240 * 2 or len(indices) != 320 * 200:
        raise ValueError("Truncated or oversized LCD capture or source frame")
    palette = read_playpal(wad)
    # The first gameplay frame uses PLAYPAL bank zero. These are the
    # actual high/low bytes sent on the wire, including the black border.
    for y in range(240):
        for x in range(240):
            color = 0
            if 30 <= y < 210:
                source = ((y - 30) * 200 // 180) * 320 + x * 320 // 240
                offset = 3 * indices[source]
                r, g, b = palette[offset : offset + 3]
                color = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            pos = (240 * y + x) * 2
            actual = int.from_bytes(data[pos : pos + 2], "big")
            if actual != color:
                raise ValueError(f"LCD pixel ({x}, {y}) expected {color:04x}, got {actual:04x}")
    print("Verified all 57,600 ST7789 pixels against native frame 1 and PLAYPAL")


if __name__ == "__main__":
    check_display(*(Path(arg) for arg in sys.argv[1:]))
