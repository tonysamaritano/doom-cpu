"""Commit measured outputs and their receipt together, retaining earlier generations."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from uuid import uuid4

RECEIPT = "receipt.json"
CURRENT = ".current"
GENERATIONS = ".generations"


def file_digest(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def source_state(directory):
    if not (directory / ".git").exists():
        return None
    git = ["git", "--no-optional-locks", "-C", directory]
    try:
        revision = subprocess.check_output(
            [*git, "rev-parse", "HEAD"],
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
        status = subprocess.check_output(
            [*git, "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all"],
            stderr=subprocess.DEVNULL,
            text=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    return {"revision": revision, "tracked_changes": bool(status)}


def invocation_sources():
    root = Path(__file__).resolve().parents[2]
    return {
        "doom_cpu": source_state(root),
        "llvm": source_state(root / "toolchain/llvm-project"),
        "doomgeneric": source_state(root / "third_party/doomgeneric"),
    }


def sync_path(path):
    descriptor = os.open(path, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def point_to_generation(scratch, output, generation):
    pending = scratch / CURRENT
    pending.symlink_to(generation.relative_to(output), target_is_directory=True)
    pending.replace(output / CURRENT)
    sync_path(output)


def install_result_aliases(scratch, output, generations, results):
    filenames = (*results, RECEIPT)
    if not (output / CURRENT).is_symlink():
        existing = [name for name in filenames if (output / name).is_file()]
        if existing:
            legacy = generations / f"legacy-{uuid4().hex}"
            legacy.mkdir()
            for name in existing:
                shutil.copyfile(output / name, legacy / name)
                sync_path(legacy / name)
            sync_path(legacy)
            sync_path(generations)
            # During migration, converted aliases must still expose the old result.
            point_to_generation(scratch, output, legacy)

    for name in filenames:
        result = output / name
        alias = str(Path(CURRENT) / name)
        if not result.is_symlink() or os.readlink(result) != alias:
            pending = scratch / name
            pending.symlink_to(alias)
            pending.replace(result)


def publish(staging, output, receipt):
    results = receipt["output_sha256"]
    staged_receipt = staging / RECEIPT
    staged_receipt.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    for name in (*results, RECEIPT):
        sync_path(staging / name)
    sync_path(staging)

    with (output / ".publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        generations = output / GENERATIONS
        generations.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".publish-", dir=output) as temporary:
            scratch = Path(temporary)
            install_result_aliases(scratch, output, generations, results)
            generation = generations / f"run-{uuid4().hex}"
            staging.replace(generation)
            sync_path(generations)
            point_to_generation(scratch, output, generation)
