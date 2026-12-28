"""Pack executable and data as consecutive RD01 records for the TBT game slot."""

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools/arty"))
from flash import pack


def main(binary, wad, output, magic, limit):
    image = Path(binary).read_bytes()
    tail = Path(wad).read_bytes()
    tail += bytes(-len(tail) % 4)
    if not tail or not image.endswith(tail) or len(image) + 16 > limit:
        raise ValueError("Expected a complete word-aligned IWAD at end of game slot")
    prefix = image[: -len(tail)]
    slot = pack(prefix, magic, limit) + pack(tail, magic, limit)
    Path(output).write_bytes(slot)


if __name__ == "__main__":
    main(*sys.argv[1:4], int(sys.argv[4], 0), int(sys.argv[5], 0))
