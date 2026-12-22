"""Check SRAM-backed RGB output and unchanged guest timing in the TP0 runner."""

import argparse
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from check_doom_index import FRAME_BYTES, frame_intervals, symbol_addresses


def read_playpal(wad):
    data = wad.read_bytes()
    lump_count, directory = struct.unpack_from("<II", data, 4)
    for entry in range(directory, directory + 16 * lump_count, 16):
        offset, size, name = struct.unpack_from("<II8s", data, entry)
        if name == b"PLAYPAL\0" and size >= 768 and offset + 768 <= len(data):
            return data[offset : offset + 768]
    raise ValueError("Doom WAD has no complete PLAYPAL palette")


def expect_failure(command, diagnostic):
    result = subprocess.run(command, capture_output=True, text=True, check=False)
    if result.returncode == 0 or diagnostic not in result.stderr.lower():
        raise ValueError(
            f"Expected {diagnostic} error, got exit {result.returncode}:\n{result.stderr}"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("launcher", "sim", "rom", "elf", "objdump", "wad", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    addresses = symbol_addresses(args.objdump, args.elf)
    frame_count = 2
    options = [str(frame_count), "150000000", *addresses]

    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="memory-display-", dir=args.output) as directory:
        scratch = Path(directory)
        palette_path = scratch / "palette.rgb"
        colors = read_playpal(args.wad)
        display_dir = scratch / "display"
        display_dir.mkdir()
        image_path = display_dir / "frame.ppm"
        captures = scratch / "captures"
        captures.mkdir()

        baseline = subprocess.check_output([args.sim, args.rom, captures, *options], text=True)
        frame_intervals(baseline, frame_count, warmup=1, texel_metrics=True)
        displayed = subprocess.check_output(
            [
                sys.executable,
                "-B",
                args.launcher,
                "--sim",
                args.sim,
                "--rom",
                args.rom,
                "--elf",
                args.elf,
                "--objdump",
                args.objdump,
                "--wad",
                args.wad,
                "--frames",
                str(frame_count),
                "--framebuffer-out",
                image_path,
            ],
            cwd=display_dir,
            text=True,
        )
        if displayed != baseline:
            raise ValueError("Memory-backed display changed the TP0 frame marker counters")
        if any(display_dir.rglob("frame-*.idx")):
            raise ValueError("Display-only run wrote indexed captures")

        indexed = (captures / f"frame-{frame_count}.idx").read_bytes()
        if len(indexed) != FRAME_BYTES:
            raise ValueError("Indexed frame is missing pixels")
        palette = [colors[offset : offset + 3] for offset in range(0, len(colors), 3)]
        expected = b"P6\n320 200\n255\n" + b"".join(palette[index] for index in indexed)
        if image_path.read_bytes() != expected:
            raise ValueError("Displayed RGB pixels differ from palette-expanded SRAM indices")

        display_command = [
            args.sim,
            args.rom,
            "-",
            "1",
            "100000000",
            *addresses,
            "--palette",
            palette_path,
        ]
        palette_path.write_bytes(colors)
        expect_failure(
            [*display_command, "--framebuffer-out", scratch / "absent" / "frame.ppm"],
            "framebuffer image",
        )
        palette_path.write_bytes(colors[:-1])
        expect_failure([*display_command, "--framebuffer-out", image_path], "palette")


if __name__ == "__main__":
    main()
