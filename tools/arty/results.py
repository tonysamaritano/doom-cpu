"""Bind an Arty run to the packaged hardware and publish complete results atomically."""

from contextlib import contextmanager
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
from uuid import uuid4


from bitstream import configuration, revision, sha, write_json


def snapshot(bit):
    """Load the exact bytes we hashed even if a simultaneous rebuild replaces the target."""
    hardware = json.loads((bit.parent / "image.json").read_text())
    data = bit.read_bytes()
    digest = sha(data)
    route = (bit.parent / "route.json").read_bytes()
    if (
        bit.stem != hardware["target"]
        or digest != hardware["bit_sha256"]
        or sha(configuration(data)) != hardware["configuration_sha256"]
        or sha(route) != hardware["route_sha256"]
        or json.loads(route)["fmax"] != hardware["clocks_mhz"]
    ):
        raise RuntimeError(f"Bitstream or route differs from image.json for {bit.name}")
    image = bit.parent / "images" / f"{digest}.bit"
    image.parent.mkdir(exist_ok=True)
    if not image.exists():
        temp = image.with_suffix(f".{uuid4().hex}.tmp")
        temp.write_bytes(data)
        temp.replace(image)
    if sha(image.read_bytes()) != digest:
        raise RuntimeError(f"Corrupt bitstream snapshot {image}")
    return image, {**hardware, "run_revision": revision()}


@contextmanager
def attempt(out, mode, hardware):
    """Journal the write before the FPGA can change, including runs without a receipt."""
    hardware["attempt_id"] = uuid4().hex
    path = out / "attempts" / (hardware["attempt_id"] + ".json")
    path.parent.mkdir(parents=True, exist_ok=True)
    record = dict(started_utc=datetime.now(timezone.utc).isoformat(), mode=mode, status="running")

    def stage(name):
        record["stage"] = name
        write_json(path, {**hardware, **record})

    stage("program")
    try:
        yield stage
    except BaseException as error:
        record.update(status="failed", error_type=type(error).__name__, error=str(error))
        raise
    else:
        record["status"] = "success"
    finally:
        record["finished_utc"] = datetime.now(timezone.utc).isoformat()
        write_json(path, {**hardware, **record})


def link(path, destination):
    temp = path.with_name(f".{path.name}-{uuid4().hex}")
    temp.symlink_to(os.path.relpath(destination, path.parent))
    temp.replace(path)


class Run:
    """One attempt. A single latest link selects the receipt and all associated files."""

    def __init__(self, out, hardware, *, receipt=None, ask_panel=False):
        self.out = out
        self.receipt = receipt or out / "receipt.json"
        self.ask_panel = ask_panel
        self.files = {}
        self.ready = False
        now = datetime.now(timezone.utc)
        self.path = out / "runs" / f"{now:%Y%m%dT%H%M%S.%fZ}-{uuid4().hex[:8]}"
        self.metadata = {
            "utc": now.isoformat(),
            "panel_visibility": "unknown",
            "bit_sha256": None,
            "configuration_sha256": None,
            "target": None,
            "git_commit": None,
            "git_dirty": None,
            "git_untracked": None,
            "route_seed": None,
            "clocks_mhz": None,
            **(hardware or {}),
        }

    def __enter__(self):
        # A UART-only transfer to an already configured FPGA has no verified
        # hardware identity. Keep its output absent until a result or dump exists.
        if self.metadata["bit_sha256"]:
            self.path.mkdir(parents=True)
        return self

    def publish(self, report, files=None):
        self.path.mkdir(parents=True, exist_ok=True)
        self.files = files or {}
        self.metadata.update(report)
        for name, data in self.files.items():
            (self.path / name).write_bytes(data)
        if self.ask_panel:
            while True:
                try:
                    answer = input("Panel visible throughout? [pass/fail/unknown] ").strip().lower()
                except EOFError:
                    answer = "unknown"
                if answer in ("pass", "fail", "unknown", ""):
                    self.metadata["panel_visibility"] = answer or "unknown"
                    break
        report.update(self.metadata)
        if report["panel_visibility"] == "fail":
            raise RuntimeError(f"Panel visibility failed. Saved {self.path}")
        self.ready = True

    def __exit__(self, exc_type, error, traceback):
        if exc_type is not None or not self.ready:
            if not self.path.exists():
                return
            write_json(self.path / "failure.json", {**self.metadata, "error": str(error)})
            for dump in self.path.glob("mismatch-*.idx"):
                alias = self.out / dump.name
                if alias.is_file() and not alias.is_symlink():
                    shutil.copy2(alias, self.path / ("previous-" + dump.name))
                link(alias, dump)
            return

        write_json(self.path / "result.json", self.metadata)
        latest = self.out / "latest"
        aliases = {self.receipt: "result.json", **{self.out / name: name for name in self.files}}
        # Preserve flat results from older builds before redirecting their paths.
        legacy = self.path.with_name("legacy-" + self.path.name)
        for path, name in aliases.items():
            if path.is_file() and not path.is_symlink():
                legacy.mkdir(exist_ok=True)
                shutil.copy2(path, legacy / name)
        if legacy.exists() and not latest.exists():
            link(latest, legacy)
        for path, name in aliases.items():
            if not path.is_symlink() or path.readlink() != Path(
                os.path.relpath(latest / name, path.parent)
            ):
                link(path, latest / name)
        link(latest, self.path)
