"""Run the indexed Doom simulation with the shareware IWAD's base palette."""

import argparse
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from benchmark_symbols import symbol_addresses


def base_palette(path):
    with path.open("rb") as wad:
        header = wad.read(12)
        if len(header) != 12 or header[:4] != b"IWAD":
            raise ValueError(f"{path} is missing its IWAD header")
        count, offset = struct.unpack_from("<II", header, 4)
        size = wad.seek(0, 2)
        if offset > size or count > (size - offset) // 16:
            raise ValueError(f"Invalid lump directory in {path}")
        wad.seek(offset)
        for _ in range(count):
            start, length, name = struct.unpack("<II8s", wad.read(16))
            if name.rstrip(b"\0") == b"PLAYPAL":
                if length < 768 or start + length > size:
                    raise ValueError(f"Invalid PLAYPAL in {path}")
                wad.seek(start)
                return wad.read(768)
    raise ValueError(f"Missing PLAYPAL in {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sim", "rom", "elf", "objdump", "wad"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument(
        "--frames",
        type=int,
        help="stop after this many frames (default: continuous window, 40 for export)",
    )
    parser.add_argument("--framebuffer-window", action="store_true")
    parser.add_argument("--framebuffer-out", type=Path)
    args = parser.parse_args()
    if not (args.framebuffer_window or args.framebuffer_out is not None):
        parser.error("select --framebuffer-window, --framebuffer-out, or both")
    if args.frames is not None and args.frames < 1:
        parser.error("--frames must be positive")
    frames = args.frames if args.frames is not None else (0 if args.framebuffer_window else 40)

    try:
        markers = symbol_addresses(args.objdump, args.elf)
        palette = base_palette(args.wad)
        cycle_limit = 100_000_000 + (frames - 1) * 50_000_000 if frames else 0
        with tempfile.TemporaryDirectory(prefix="doom-index-display-") as directory:
            palette_path = Path(directory) / "playpal.rgb"
            palette_path.write_bytes(palette)
            command = [
                args.sim.resolve(),
                args.rom,
                "-",
                str(frames),
                str(cycle_limit),
                *markers,
                "--palette",
                palette_path,
            ]
            if args.framebuffer_window:
                command.extend(("--framebuffer-window", "--live-stats"))
            if args.framebuffer_out is not None:
                command.extend(("--framebuffer-out", args.framebuffer_out))
            return subprocess.run(command, check=False).returncode
    except KeyboardInterrupt:
        return 130
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
