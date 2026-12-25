"""Copy one successful DEMO1 run privately and export only validated measurements."""

import argparse
from datetime import datetime, timezone
import json
import math
from pathlib import Path
import re
from tempfile import TemporaryDirectory

from bitstream import sha, write_json
import demo1

ARCHIVE = Path(__file__).resolve().parents[2] / "build/targets/arty-archive"
HASHES = "image_sha256 bit_sha256 configuration_sha256 netlist_sha256 boot_mem_sha256 route_sha256 frame_sha256".split()
PRIVATE = set(
    """attempt_id baud clocks_mhz git_untracked height image image_bytes load_and_verify_s
    padded_word_digest part programming_verified raw_frames run_revision target uart width""".split()
)
COMMON = {
    "utc",
    "mode",
    "frames",
    "verified_digests",
    "route_seed",
    "git_commit",
    "git_dirty",
    "panel_visibility",
    *HASHES,
}


def require(condition, field):
    if not condition:
        raise ValueError(f"Invalid DEMO1 {field}")


def read(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Expected a regular file at {path}")
    return path.read_bytes()


def revision(record, public, prefix):
    commit = record["git_commit"]
    dirty = record["git_dirty"]
    require(commit is None or re.fullmatch("[0-9a-f]{40}", commit), "commit")
    require(dirty is None or type(dirty) is bool, "dirty flag")
    public[prefix + "_commit"] = commit
    public[prefix + "_dirty"] = dirty


def extract(record, files):
    """Never forward free text, names, paths or dictionaries from a receipt."""
    frames = record["frames"]
    mode = record["mode"]
    require(type(frames) is int and frames in (40, demo1.TICS), "frame count")
    require(mode in ("verify", "timed"), "mode")
    verified = mode == "verify"
    require(record["programming_verified"] is True, "programming status")
    require(record["target"] in ("arty-a7-100t-game", "arty-a7-100t-lcd"), "target")
    require(
        type(record["verified_digests"]) is int
        and record["verified_digests"] == (frames if verified else 0),
        "digest count",
    )
    panel = record.get("panel_visibility", "unknown")
    require(panel in ("unknown", "pass", "fail"), "panel observation")
    when = datetime.fromisoformat(record["utc"])
    require(when.tzinfo == timezone.utc, "UTC")
    seed = record["route_seed"]
    require((type(seed) is int and seed >= 0) or seed == "default", "route seed")
    public = dict(
        utc=when.isoformat(),
        mode=mode,
        frames=frames,
        verified_digests=record["verified_digests"],
        panel_visibility=panel,
        route_seed=seed,
        receipt_sha256=sha(files["result.json"]),
    )
    for key in HASHES:
        require(re.fullmatch("[0-9a-f]{64}", record[key]), key)
        public[key] = record[key]
    revision(record, public, "git")
    run = record["run_revision"]
    require(run.keys() <= {"git_commit", "git_dirty", "git_untracked"}, "run revision fields")
    revision(run, public, "playback")
    for clock in record["clocks_mhz"].values():
        require(clock.keys() == {"achieved", "constraint"}, "clock fields")
    require(record["clocks_mhz"].keys() == {"clk", "cpu_clk", "gfx_clk"}, "clock domains")

    allowed = COMMON | PRIVATE
    if record["target"] == "arty-a7-100t-lcd":
        require(
            record["lcd_mode"] in demo1.LCD_MODES and record["lcd_speed"] in demo1.LCD_SPEEDS,
            "LCD setup",
        )
        allowed.update(("lcd_mode", "lcd_speed"))
        public.update(lcd_mode=record["lcd_mode"], lcd_speed=record["lcd_speed"])
    if verified:
        allowed.add("digests_sha256")
        digest = record["digests_sha256"]
        require(re.fullmatch("[0-9a-f]{64}", digest), "digest stream")
        if frames == demo1.TICS:
            require(digest == demo1.PINS["native"]["hashes.bin"], "native digest stream")
        public["digests_sha256"] = digest
    else:
        allowed.update(("elapsed_s", "measured_intervals", "fps"))
        seconds = record["elapsed_s"]
        require(
            math.isfinite(seconds)
            and seconds > 0
            and record["measured_intervals"] == frames - 1
            and math.isclose(record["fps"], (frames - 1) / seconds),
            "timing",
        )
        public.update(measured_intervals=frames - 1, elapsed_s=seconds, fps=record["fps"])
        if "frame_clocks" in record:
            require(record["target"] == "arty-a7-100t-game", "frame clock source")
            allowed.add("frame_clocks")
            stats = demo1.frame_stats(files["frame_clocks.bin"], frames, record["baud"], 30)
            require(stats == record["frame_clocks"], "frame clocks")
            demo1.check_duration(stats, seconds)
            public["frame_clocks"] = stats
    require(record.keys() <= allowed, "receipt fields")

    checkpoints = sorted({*demo1.CHECKPOINTS, frames}) if verified else [frames]
    require(record["raw_frames"] == checkpoints, "checkpoint list")
    public["checkpoint_sha256"] = {}
    for number in checkpoints:
        name = f"frame-{number}.idx"
        digest = sha(files["frame.idx" if number == frames else name])
        require(digest == demo1.PINS["native"][name], name)
        public["checkpoint_sha256"][str(number)] = digest
    require(public["frame_sha256"] == digest, "final frame")
    return public


def archive(directory, root=ARCHIVE):
    require(not directory.is_symlink() and directory.is_dir(), "run directory")
    raw = read(directory / "result.json")
    record = json.loads(raw)
    names = {"result.json", "frame.idx"}
    if record["mode"] == "verify":
        names.update(f"frame-{i}.idx" for i in demo1.CHECKPOINTS if i != record["frames"])
    if "frame_clocks" in record:
        names.add("frame_clocks.bin")
    require({p.name for p in directory.iterdir()} == names, "run files")
    files = {name: read(directory / name) for name in sorted(names)}
    require(files["result.json"] == raw, "receipt changed during export")
    public = extract(record, files)
    destination = root / sha(raw)
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    with TemporaryDirectory(prefix=".pending-", dir=root) as folder:
        staging = Path(folder)
        save(staging, files, public)
        staging.rename(destination)
    return destination / "public.json"


def save(staging, files, public):
    private = staging / "private"
    private.mkdir(mode=0o700)
    sums = []
    for name, data in files.items():
        copy = private / name
        with copy.open("xb") as stream:
            stream.write(data)
        require(read(copy) == data, "private copy")
        sums.append(f"{sha(data)}  {name}\n")
    (private / "SHA256SUMS").write_text("".join(sums))
    write_json(staging / "public.json", public)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path, help="immutable runs/<id> directory, never latest")
    try:
        print(archive(parser.parse_args().run))
    except (OSError, ValueError, TypeError, KeyError, RuntimeError) as error:
        parser.error(str(error))
