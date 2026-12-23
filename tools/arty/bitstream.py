"""Capture the verified Series 7 image and its inputs at bitstream creation."""

import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import subprocess
import sys


def sha(data):
    return hashlib.sha256(data).hexdigest()


def revision():
    root = Path(__file__).resolve().parents[2]

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root)

    if not (root / ".git").exists():
        return {"git_commit": None, "git_dirty": None, "git_untracked": None}
    return {
        "git_commit": git("rev-parse", "HEAD").decode("ascii").strip(),
        "git_dirty": bool(
            git("status", "--porcelain", "--untracked-files=no", "--ignore-submodules=untracked")
        ),
        "git_untracked": [
            os.fsdecode(path)
            for path in git("ls-files", "--others", "--exclude-standard", "-z").split(b"\0")
            if path
        ],
    }


def write_json(path, data):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    temp.replace(path)


def configuration(data):
    """Return field e, independent of the design name, part, date and time."""
    stream = BytesIO(data)

    def length(size=2):
        raw = stream.read(size)
        if len(raw) != size:
            raise ValueError("Truncated .bit header")
        return int.from_bytes(raw, "big")

    if stream.read(length()) != b"\x0f\xf0" * 4 + b"\0" or length() != 1:
        raise ValueError("Invalid .bit header")
    for field in (b"a", b"b", b"c", b"d"):
        if stream.read(1) != field:
            raise ValueError(f"Missing .bit field {field!r}")
        stream.seek(length(), 1)
    if stream.read(1) != b"e":
        raise ValueError("Missing .bit configuration")
    size = length(4)
    payload = stream.read()
    if not size or len(payload) != size:
        raise ValueError("Incorrect .bit configuration length")
    return payload


def package(bit, target, part, seed, netlist):
    """Called by the bitstream rule after frame and timing checks."""
    route = (bit.parent / "route.json").read_bytes()
    boot = netlist.parent / "boot.mem"
    data = bit.read_bytes()
    hardware = {
        **revision(),
        "target": target,
        "part": part,
        "bit_sha256": sha(data),
        "configuration_sha256": sha(configuration(data)),
        "netlist_sha256": sha(netlist.read_bytes()),
        "boot_mem_sha256": sha(boot.read_bytes()) if boot.exists() else None,
        "route_sha256": sha(route),
        "route_seed": int(seed) if seed != "default" else "default",
        "clocks_mhz": json.loads(route)["fmax"],
    }
    write_json(bit.parent / "image.json", hardware)


if __name__ == "__main__":
    _, bit, target, part, seed, netlist = sys.argv
    package(Path(bit), target, part, seed, Path(netlist))
