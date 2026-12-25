"""A real LCD mismatch must leave the measured prefix, including the bad frame."""

import csv
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(simulator, guest, reference):
    with TemporaryDirectory(dir=".") as work:
        directory = Path(work)
        trace = directory / "frames.csv"
        # Change only the expected second digest. Scanout can still be active.
        digests = bytearray((reference / "hashes.bin").read_bytes())
        correct = int.from_bytes(digests[4:8], "little")
        digests[4] ^= 1
        (directory / "hashes.bin").write_bytes(digests)
        (directory / "palettes.bin").symlink_to((reference / "palettes.bin").resolve())
        result = subprocess.run(
            [simulator, "--demo1-timed", guest, directory, trace, "--short"],
            stderr=subprocess.PIPE,
            text=True,
        )
        if not result.returncode or "DEMO1 frame mismatch" not in result.stderr:
            sys.exit(f"Expected frame 2 mismatch. Simulator output follows.\n{result.stderr}")
        with trace.open(newline="") as stream:
            rows = list(csv.DictReader(stream, strict=True))
        if (
            [row["frame"] for row in rows] != ["1", "2"]
            or not rows[0]["spi_clocks"]
            or rows[1]["digest"] != f"{correct:08x}"
        ):
            sys.exit(f"Lost the failing marker or its predecessor. Got {rows!r}")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
