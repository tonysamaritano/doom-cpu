"""Pack a boot slot for the read-only serial NOR loader. No programmer access."""

from pathlib import Path
import struct
import sys

from pixels import digest


def pack(payload, magic, limit):
    if not payload or len(payload) > limit:
        raise ValueError("guest outside the DDR boot window")
    data = payload + bytes(-len(payload) % 4)
    if len(data) > limit:
        raise ValueError("padded guest exceeds DDR boot window")
    size = len(data)
    return struct.pack("<4I", magic, size, size ^ 0xFFFFFFFF, digest(data)) + data


if __name__ == "__main__":
    guest, output, magic, limit = sys.argv[1:]
    slot = pack(Path(guest).read_bytes(), int(magic, 0), int(limit, 0))
    dst = Path(output)
    if not dst.is_file() or dst.read_bytes() != slot:
        dst.write_bytes(slot)
