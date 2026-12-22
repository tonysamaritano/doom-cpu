"""Compare guest DEMO1 frames with native Doom and report RTL measurements."""

import argparse
import csv
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
from uuid import uuid4


sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim" / "doom-index-bench"))
import benchmark_symbols
from benchmark_symbols import symbol_addresses


FRAME_BYTES = 320 * 200
FRAME_COUNT = 40
NATIVE_GOLDEN = Path(__file__).with_name("doomgeneric_index.sha256")
INPUTS = ("sim", "rom", "elf", "objdump", "reference", "wad")
RESULTS = ("intervals.csv", "frames.sha256")
TEXEL_COUNTERS = (
    "engine_busy_clocks",
    "fence_wait_clocks",
    "submit_stall_clocks",
    "cpu_sram_grants",
    "dma_sram_grants",
    "tp0_sram_grants",
)
TP1_COUNTERS = (*TEXEL_COUNTERS[:-1], "tp1_sram_grants", "pixel_busy_clocks", "setup_busy_clocks")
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


def benchmark_inputs(args):
    return {
        **{name: file_digest(getattr(args, name)) for name in INPUTS},
        "checker": file_digest(Path(__file__)),
        "benchmark_symbols": file_digest(Path(benchmark_symbols.__file__)),
        "native_golden": file_digest(NATIVE_GOLDEN),
    }


def invocation_sources():
    root = Path(__file__).resolve().parents[2]
    return {
        "doom_cpu": source_state(root),
        "llvm": source_state(root / "toolchain/llvm-project"),
        "doomgeneric": source_state(root / "third_party/doomgeneric"),
    }


def benchmark_request(args):
    request = {
        "profile": args.profile,
        "memory_model": args.memory_model,
        "frames": args.frames,
        "warmup": args.warmup,
        "cycle_limit": args.cycle_limit_scale * (100_000_000 + (args.frames - 1) * 50_000_000),
        "require_tier1": args.require_tier1,
        "input_sha256": benchmark_inputs(args),
    }
    if args.texel_metrics:
        request["texel_metrics"] = True
        if args.texel_metrics == "tp1":
            request["texel_version"] = 1
    return request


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


def install_result_aliases(scratch, output, generations):
    filenames = (*RESULTS, RECEIPT)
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


def verify_expected_outputs(digests, expected_outputs, location):
    if expected_outputs is None:
        return
    for name, expected in zip(RESULTS, expected_outputs):
        if digests[name] != expected:
            raise ValueError(
                f"{name} SHA-256 is {digests[name]}, expected {expected} in {location}"
            )


def publish_results(
    staging, output, request, native_digest, completed, sources=None, expected_outputs=None
):
    receipt = {
        "version": 1,
        "request": request,
        "invocation_sources": sources,
        "native_frame_sha256": native_digest,
        "completion_marker_verified": completed,
        "output_sha256": {name: file_digest(staging / name) for name in RESULTS},
    }
    verify_expected_outputs(receipt["output_sha256"], expected_outputs, staging)
    staged_receipt = staging / RECEIPT
    staged_receipt.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    for name in (*RESULTS, RECEIPT):
        sync_path(staging / name)
    sync_path(staging)

    with (output / ".publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        generations = output / GENERATIONS
        generations.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".publish-", dir=output) as temporary:
            scratch = Path(temporary)
            install_result_aliases(scratch, output, generations)
            generation = generations / f"run-{uuid4().hex}"
            staging.replace(generation)
            sync_path(generations)
            point_to_generation(scratch, output, generation)


def verify_receipt(output, request, expected_outputs=None):
    # Resolve once so a concurrent publication cannot change any path below us.
    generation = (output / CURRENT).resolve(strict=True)
    path = generation / RECEIPT
    receipt = json.loads(path.read_text(encoding="utf-8"))
    if (
        not isinstance(receipt, dict)
        or receipt.get("version") != 1
        or not isinstance(receipt.get("request"), dict)
        or not isinstance(receipt.get("output_sha256"), dict)
        or set(receipt["output_sha256"]) != set(RESULTS)
    ):
        raise ValueError(f"Invalid benchmark receipt in {path}")
    if request is not None and receipt["request"] != request:
        raise ValueError(
            f"No matching successful benchmark receipt in {path} for the requested inputs"
        )
    for name, digest in receipt["output_sha256"].items():
        if file_digest(generation / name) != digest:
            raise ValueError(f"{name} does not match {path}")
    verify_expected_outputs(receipt["output_sha256"], expected_outputs, path)
    return path


def check_tier1_opcodes(objdump, elf, texel_metrics):
    required = {"FixedMul": {"d.fixmul": 1}, "FixedDiv": {"d.fixdiv": 1}}
    if not texel_metrics:
        required.update(
            {
                "R_DrawColumn": {"d.lbux": 2},
                "R_DrawSpan": {"d.spot": 1, "d.lbux": 2},
            }
        )
    for symbol, expected in required.items():
        listing = subprocess.check_output(
            [
                objdump,
                "--mattr=+m,+dfix,+dspot,+dlbux",
                "--no-show-raw-insn",
                f"--disassemble-symbols={symbol}",
                elf,
            ],
            text=True,
        )
        opcodes = re.findall(r"^\s*[0-9a-f]+:\s+([\w.]+)", listing, re.MULTILINE)
        for opcode, count in expected.items():
            if opcodes.count(opcode) < count:
                raise ValueError(
                    f"Expected at least {count} {opcode} instruction(s) in {symbol} in {elf}"
                )


def frame_hashes(directory, frames):
    hashes = []
    aggregate = hashlib.sha256()
    for frame in range(1, frames + 1):
        pixels = (directory / f"frame-{frame}.idx").read_bytes()
        if len(pixels) != FRAME_BYTES:
            raise ValueError(
                f"{directory.name} frame {frame} has {len(pixels)} bytes, expected {FRAME_BYTES}"
            )
        hashes.append(hashlib.sha256(pixels).hexdigest())
        aggregate.update(pixels)
    return hashes, aggregate.hexdigest()


def validate_timing_counters(counters, frame):
    cycles, instructions, *texel = counters
    if not 0 < instructions <= cycles:
        raise ValueError(f"Invalid timing counters at frame {frame}")
    if texel:
        busy, fence_wait, submit_stall, cpu, dma, tp0, *units = texel
        if units and not (0 <= min(units) <= max(units) <= busy <= sum(units)):
            raise ValueError(f"Invalid TP1 setup/pixel counters at frame {frame}")
        if (
            not 0 <= busy <= cycles
            or not 0 <= fence_wait <= cycles
            or not 0 <= submit_stall <= busy
            or fence_wait + submit_stall > cycles
            or min(cpu, dma, tp0) < 0
            or cpu + dma + tp0 > cycles
            or tp0 > busy
        ):
            raise ValueError(f"Invalid texel timing counters at frame {frame}")


def frame_intervals(totals, frames, warmup, texel_metrics=False, tp1=False):
    markers = [tuple(map(int, line.split(","))) for line in totals.splitlines()]
    if len(markers) != frames:
        raise ValueError(f"Recorded {len(markers)} frame markers, expected {frames}")
    width = 2 + (len(TP1_COUNTERS if tp1 else TEXEL_COUNTERS) if texel_metrics else 0)
    if any(len(marker) != width for marker in markers):
        if texel_metrics:
            raise ValueError(f"Each texel frame marker must give {width} counter totals")
        raise ValueError("Each frame marker must give cycle and retired instruction totals")
    if texel_metrics:
        validate_timing_counters(markers[0], 1)
    intervals = []
    for frame, (before, after) in enumerate(zip(markers, markers[1:]), start=2):
        counters = tuple(end - start for start, end in zip(before, after))
        validate_timing_counters(counters, frame)
        if frame > warmup:
            intervals.append((frame, *counters))
    return intervals


def add_profile_options(parser):
    parser.add_argument(
        "--require-tier1",
        action="store_true",
        help="check for Tier 1 instructions in the intended Doom routines",
    )
    parser.add_argument(
        "--texel-metrics",
        nargs="?",
        const="tp0",
        choices=("tp0", "tp1"),
        help="record engine, fence, stall and SRAM counters, plus setup and pixel clocks for TP1",
    )


def benchmark_command(options, output):
    command = [sys.executable, "-B", str(Path(__file__).resolve())]
    for name in (*INPUTS, "profile", "memory_model", "frames", "warmup", "cycle_limit_scale"):
        command.extend(["--" + name.replace("_", "-"), str(getattr(options, name))])
    if options.require_tier1:
        command.append("--require-tier1")
    if options.texel_metrics:
        command.append("--texel-metrics")
        if options.texel_metrics == "tp1":
            command.append("tp1")
    return [*command, "--output", str(output)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in INPUTS:
        parser.add_argument(f"--{name}", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--profile", help="SoC profile used by the simulation")
    parser.add_argument("--memory-model", help="timing model used by the simulation")
    parser.add_argument("--frames", type=int)
    parser.add_argument("--warmup", type=int)
    parser.add_argument(
        "--cycle-limit-scale",
        type=int,
        help="multiply the simulated-cycle watchdog for a slower CPU",
    )
    add_profile_options(parser)
    parser.add_argument(
        "--verify-receipt",
        action="store_true",
        help="verify published outputs; repeat the run arguments to also check their identity",
    )
    parser.add_argument(
        "--expect-output-sha256",
        nargs=2,
        metavar=("INTERVALS", "FRAMES"),
        help="require the interval CSV and frame manifest to match baseline hashes",
    )
    args = parser.parse_args()

    request_fields = (*INPUTS, "frames", "warmup", "cycle_limit_scale", "profile", "memory_model")
    wants_request = (
        not args.verify_receipt
        or args.require_tier1
        or args.texel_metrics
        or any(getattr(args, name) is not None for name in request_fields)
    )

    try:
        request = None
        if wants_request:
            missing = [f"--{name}" for name in (*INPUTS, "frames") if getattr(args, name) is None]
            if missing:
                parser.error(f"Required run arguments: {', '.join(missing)}")
            if args.warmup is None:
                args.warmup = 1
            if args.cycle_limit_scale is None:
                args.cycle_limit_scale = 1
            if not 1 <= args.warmup < args.frames <= FRAME_COUNT:
                parser.error(f"Require 1 <= warmup < frames <= {FRAME_COUNT}")
            if args.cycle_limit_scale < 1:
                parser.error("Require a positive cycle limit scale")
            for name in ("sim", "objdump"):
                executable = shutil.which(str(getattr(args, name)))
                if executable:
                    setattr(args, name, Path(executable).resolve())
            request = benchmark_request(args)

        if args.verify_receipt:
            receipt = verify_receipt(args.output, request, args.expect_output_sha256)
            print(f"Verified benchmark receipt {receipt}")
            return

        sources = invocation_sources()
        args.output.mkdir(parents=True, exist_ok=True)
        addresses = symbol_addresses(args.objdump, args.elf)
        if args.require_tier1:
            check_tier1_opcodes(args.objdump, args.elf, args.texel_metrics)
            routines = "fixed-point" if args.texel_metrics else "fixed-point and renderer"
            print(f"Verified Tier 1 instructions in Doom {routines} routines")
        completed = args.frames == FRAME_COUNT
        completion = ["--require-completion"] if completed else []
        report, manifest = (args.output / name for name in RESULTS)
        with tempfile.TemporaryDirectory(dir=args.output) as directory:
            staging = Path(directory).resolve()
            native = staging / "native"
            guest = staging / "guest"
            native.mkdir()
            guest.mkdir()
            subprocess.run(
                [args.reference.absolute(), args.wad.absolute(), native], cwd=staging, check=True
            )
            expected, native_digest = frame_hashes(native, FRAME_COUNT)
            golden_digest = NATIVE_GOLDEN.read_text().splitlines()[-1]
            if native_digest != golden_digest:
                raise ValueError(
                    f"Native DEMO1 SHA-256 is {native_digest}, expected {golden_digest}"
                )
            totals = subprocess.check_output(
                [
                    args.sim,
                    args.rom,
                    guest,
                    str(args.frames),
                    str(request["cycle_limit"]),
                    *addresses,
                    *completion,
                ],
                text=True,
            )
            actual, _ = frame_hashes(guest, args.frames)
            for frame, (digest, reference) in enumerate(zip(actual, expected), start=1):
                if digest != reference:
                    raise ValueError(
                        f"Frame {frame} SHA-256 is {digest}, native Doom rendered {reference}"
                    )
            tp1 = args.texel_metrics == "tp1"
            intervals = frame_intervals(totals, args.frames, args.warmup, args.texel_metrics, tp1)
            result = staging / "results"
            result.mkdir()
            staged_report = result / report.name
            with staged_report.open("w", newline="") as csvfile:
                writer = csv.writer(csvfile)
                columns = (
                    (
                        "frame",
                        "cpu_clocks",
                        "retired_instructions",
                        *(TP1_COUNTERS if tp1 else TEXEL_COUNTERS),
                    )
                    if args.texel_metrics
                    else ("frame", "cycles", "retired_instructions")
                )
                writer.writerow(columns)
                writer.writerows(intervals)
            staged_manifest = result / manifest.name
            hash_lines = (
                f"{digest}  frame-{frame}.idx\n" for frame, digest in enumerate(actual, start=1)
            )
            staged_manifest.write_text("".join(hash_lines))
            if benchmark_inputs(args) != request["input_sha256"]:
                raise ValueError("Benchmark inputs changed during the run")
            publish_results(
                result,
                args.output,
                request,
                native_digest,
                completed,
                sources,
                expected_outputs=args.expect_output_sha256,
            )
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")

    cycles = [row[1] for row in intervals]
    instructions = [row[2] for row in intervals]
    print(f"Verified {args.frames} indexed DEMO1 frames (320 × 200) against native Doom")
    print(
        f"Frames {args.warmup + 1}–{args.frames} average "
        f"{statistics.mean(cycles):,.1f} cycles and "
        f"{statistics.mean(instructions):,.1f} retired instructions per frame"
    )
    print(f"Cycle range {min(cycles):,}–{max(cycles):,}")
    if args.texel_metrics:
        means = [statistics.mean(values) for values in zip(*(row[3:] for row in intervals))]
        busy, fence, stall, cpu, dma, grants, *units = means
        device = "TP1" if tp1 else "TP0"
        print(
            f"Per frame, {device} was busy for {busy:,.1f} clocks, fences waited {fence:,.1f} clocks "
            f"and full-queue submissions stalled {stall:,.1f} clocks"
        )
        print(
            f"Mean SRAM grants per frame were {cpu:,.1f} CPU, {dma:,.1f} DMA and {grants:,.1f} {device}"
        )
        if units:
            pixel, setup = units
            print(
                f"TP1 pixel engine {pixel:,.1f} clocks/frame, setup {setup:,.1f}, "
                f"overlapping {pixel + setup - busy:,.1f}"
            )
    print(f"Per-frame measurements in {report}")
    print(f"Verified frame hashes in {manifest}")
    print(f"Benchmark receipt in {args.output / RECEIPT}")


if __name__ == "__main__":
    main()
