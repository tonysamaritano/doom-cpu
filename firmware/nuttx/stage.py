"""Stage already verified releases without editing the source archives."""

import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tarfile
import tempfile


PORT = Path(__file__).resolve().parent
REGISTRATION = "nuttx/arch/Kconfig"


def register(source, patch):
    """Only insert lines in arch/Kconfig at the exact unified diff positions."""
    lines = source.splitlines(keepends=True)
    diff = patch.splitlines(keepends=True)
    if diff[:2] != [b"--- a/arch/Kconfig\n", b"+++ b/arch/Kconfig\n"]:
        raise ValueError("Unexpected registration patch target")
    cursor, index = 0, 2
    result = []
    while index < len(diff):
        header = re.fullmatch(rb"@@ -(\d+),(\d+) \+(\d+),(\d+) @@\n", diff[index])
        if not header:
            raise ValueError("Invalid registration hunk")
        old, before, new, after = map(int, header.groups())
        result.extend(lines[cursor : old - 1])
        if old <= cursor or new != len(result) + 1 or not 0 < before < after:
            raise ValueError("Invalid registration position")
        body = diff[index + 1 : index + 1 + after]
        context = [line[1:] for line in body if line.startswith(b" ")]
        cursor = old - 1 + before
        if (
            len(body) != after
            or not all(line.startswith((b"+", b" ")) for line in body)
            or len(context) != before
            or context != lines[old - 1 : cursor]
        ):
            raise ValueError(f"Registration context mismatch at arch/Kconfig:{old}")
        result.extend(line[1:] for line in body)
        index += 1 + after
    if not cursor:
        raise ValueError("Empty registration patch")
    return b"".join(result + lines[cursor:])


def digest(data):
    return hashlib.sha256(data).hexdigest()


def inventory(directory):
    """Record directory membership, links without following them, and file contents."""
    files = {}
    for root, dirs, names in os.walk(directory):
        for name in dirs + names:
            path = Path(root) / name
            key = path.relative_to(directory).as_posix()
            if path.is_symlink():
                files[key] = "link " + os.readlink(path)
            elif path.is_dir():
                files[key] = "directory"
            else:
                files[key] = digest(path.read_bytes())
    return files


def verify(directory, expected):
    actual = inventory(directory)
    if actual != expected:
        changed = sorted(
            k for k in actual.keys() | expected.keys() if actual.get(k) != expected.get(k)
        )
        raise ValueError(f"Staged source changed at {', '.join(changed[:4])}")


def write_if_changed(path, data):
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def stage(work, os_archive, apps_archive):
    patch = (PORT / "patches/0001-rd32i.patch").read_bytes()
    overlays = {PORT / "arch/rd32i": "nuttx/arch/rd32i", PORT / "boards": "boards"}
    files = {root: inventory(root) for root in overlays}
    # Isolate pin, patch and membership changes. Editing a port source
    # updates only its copy, leaving all other modification times alone.
    pins = (PORT / "Inputs.cmake").read_bytes() + (PORT / "Release.cmake").read_bytes()
    names = json.dumps([sorted(tree) for tree in files.values()]).encode()
    key = digest(pins + patch + names)[:20]
    work.mkdir(parents=True, exist_ok=True)
    generation = work / key
    if not generation.exists():
        pending = Path(tempfile.mkdtemp(dir=work))
        src = pending / "src"
        for archive in (os_archive, apps_archive):
            with tarfile.open(archive) as release:
                release.extractall(src, filter="data")
        expected = inventory(src)
        target = src / REGISTRATION
        target.write_bytes(register(target.read_bytes(), patch))
        expected[REGISTRATION] = digest(target.read_bytes())
        (pending / "upstream.json").write_text(json.dumps(expected, sort_keys=True))
        pending.rename(generation)

    src = generation / "src"
    expected = json.loads((generation / "upstream.json").read_text())
    for root, relative in overlays.items():
        destination = src / relative
        if relative in expected or destination.is_symlink() or destination.parent.is_symlink():
            raise ValueError(f"Unexpected overlay at {relative}")
        expected[relative] = "directory"
        destination.mkdir(exist_ok=True)
        for path, value in files[root].items():
            name = f"{relative}/{path}"
            target = src / name
            if name in expected or target.is_symlink() or value.startswith("link "):
                raise ValueError(f"Unexpected overlay at {name}")
            if value == "directory":
                target.mkdir(exist_ok=True)
            else:
                write_if_changed(target, (root / path).read_bytes())
            expected[name] = value
    verify(src, expected)
    write_if_changed(generation / "manifest.json", json.dumps(expected, sort_keys=True).encode())
    write_if_changed(work / "source.txt", str(src).encode())
    print(f"Verified {len(expected)} entries in {src}")


if __name__ == "__main__":
    try:
        stage(*map(Path, sys.argv[1:]))
    except (OSError, ValueError, tarfile.TarError) as error:
        sys.exit(f"NuttX staging failed: {error}")
