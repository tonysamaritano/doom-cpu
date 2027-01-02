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

FAT_DIRECTORY = "nuttx/fs/fat/fs_fat32dirent.c"
# NuttX 13.1.1 counts the dot against the on-disk key length. Keep this
# correction pinned to the exact upstream block until the next OS upgrade.
FAT_ORIGINAL = b"""      if (strlen((FAR const char *)dirinfo->fd_lfname) <= DIR_MAXFNAME)
        {
          /* Get short file name for given path */

          char name[DIR_MAXFNAME];
          FAR const char *tmp;

          memcpy(name, dirinfo->fd_lfname, DIR_MAXFNAME);
          tmp = (FAR const char *)name;
"""
FAT_FIXED = b"""      /* The dotted 8.3 spelling includes one extra character. Parse the
       * original terminated component, not a truncated eleven-byte copy.
       */

      if (strlen((FAR const char *)dirinfo->fd_lfname) <= DIR_MAXFNAME + 1)
        {
          FAR const char *tmp = (FAR const char *)dirinfo->fd_lfname;

"""


def fix_fat(source):
    if source.count(FAT_ORIGINAL) != 1:
        raise ValueError("Unexpected FAT short-name parser")
    return source.replace(FAT_ORIGINAL, FAT_FIXED)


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


def verify(directory, expected, pending=None):
    """A stopped update may have installed any subset of the planned changes."""
    actual = inventory(directory)
    if actual == expected:
        return actual
    changed = []
    for name in actual.keys() | expected.keys():
        old, found = expected.get(name), actual.get(name)
        if found == old:
            continue
        if pending is not None:
            new = pending.get(name)
            # Changing a directory into a file or vice versa requires a move first.
            if found == new or (found is None and old != new and "directory" in (old, new)):
                continue
        changed.append(name)
    if changed:
        raise ValueError(f"Staged source changed at {', '.join(sorted(changed)[:4])}")
    return actual


def publish(path, data, scratch):
    # Partial files must stay outside the tree that we verify on restart.
    with tempfile.NamedTemporaryFile(dir=scratch, delete=False) as temp:
        temp.write(data)
    Path(temp.name).replace(path)


def write_if_changed(path, data):
    if not path.exists() or path.read_bytes() != data:
        publish(path, data, path.parent)


def plan_overlay(overlays, release):
    expected = release.copy()
    inputs = {}
    for root, relative in overlays.items():
        parent = Path(relative).parent.as_posix()
        if relative in expected or (parent != "." and release.get(parent) != "directory"):
            raise ValueError(f"Unexpected overlay at {relative}")
        expected[relative] = "directory"
        for path, value in inventory(root).items():
            name = f"{relative}/{path}"
            if name in expected or value.startswith("link "):
                raise ValueError(f"Unexpected overlay at {name}")
            expected[name] = value
            inputs[name] = root / path
    return expected, inputs


def retire(src, current, expected, release):
    """Move only verified port paths that disappeared or changed type."""
    retired = None
    for name in sorted(current.keys() - release.keys()):
        new = expected.get(name)
        if new is not None and (current[name] == "directory") == (new == "directory"):
            continue
        if not (src / name).exists():  # A parent moved with all its children.
            continue
        if retired is None:
            retired = Path(tempfile.mkdtemp(dir=src.parent, prefix="retired-"))
        (retired / name).parent.mkdir(parents=True, exist_ok=True)
        (src / name).rename(retired / name)


def update_port(generation, overlays):
    src = generation / "src"
    manifest = generation / "manifest.json"
    pending = generation / "pending.json"
    release = json.loads((generation / "upstream.json").read_text())
    expected, inputs = plan_overlay(overlays, release)
    previous = json.loads(manifest.read_text()) if manifest.exists() else release
    interrupted = json.loads(pending.read_text()) if pending.exists() else None
    current = verify(src, previous, interrupted)
    if not release.items() <= current.items():
        raise ValueError("Staged release drifted from its registered manifest")
    if interrupted is not None:
        # Checkpoint the valid partial tree, even if inputs changed since the stop.
        publish(manifest, json.dumps(current, sort_keys=True).encode(), generation)
    if current == expected and interrupted is None:
        return len(expected)

    publish(pending, json.dumps(expected, sort_keys=True).encode(), generation)
    retire(src, current, expected, release)
    for name, value in expected.items():
        if current.get(name) == value:
            continue
        if value == "directory":
            (src / name).mkdir()
        else:
            publish(src / name, inputs[name].read_bytes(), generation)
    verify(src, expected)
    pending.replace(manifest)
    return len(expected)


def stage(work, os_archive, apps_archive):
    patch = (PORT / "patches/0001-rd32i.patch").read_bytes()
    overlays = {
        PORT / "arch/rd32i": "nuttx/arch/rd32i",
        PORT / "libc/rd32i": "nuttx/libs/libc/machine/rd32i",
        PORT / "apps": "apps/external",
        PORT / "boards": "boards",
    }
    # Only the pinned inputs and OS patches require a new extraction.
    pins = (PORT / "Inputs.cmake").read_bytes() + (PORT / "Release.cmake").read_bytes()
    key = digest(pins + patch + FAT_ORIGINAL + FAT_FIXED)[:20]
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
        target = src / FAT_DIRECTORY
        target.write_bytes(fix_fat(target.read_bytes()))
        expected[FAT_DIRECTORY] = digest(target.read_bytes())
        (pending / "upstream.json").write_text(json.dumps(expected, sort_keys=True))
        pending.rename(generation)

    src = generation / "src"
    count = update_port(generation, overlays)
    write_if_changed(work / "source.txt", str(src).encode())
    print(f"Verified {count} entries in {src}")


if __name__ == "__main__":
    try:
        stage(*map(Path, sys.argv[1:]))
    except (OSError, ValueError, tarfile.TarError) as error:
        sys.exit(f"NuttX staging failed: {error}")
