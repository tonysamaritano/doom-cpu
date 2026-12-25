"""Replay one pinned Doom ROM on the three video cores and compare their timings."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import json
from pathlib import Path
import re
import statistics
import subprocess
import tempfile

import check_doom_index as benchmark


# Zone diagnostics use repository-relative source paths in all guests.
ROM_SHA256 = "7a65fcde98893f1abcb27723e42163853b799235e655e6ce37200ddf0bf64342"
FRAME_MANIFEST_SHA256 = "0a97e24628fbd788a55b3d3fce80babac210e468579ee2d4d9c9455de2fbf462"
# Stock TP0 receipt intervals for DEMO1 frames 2–40, using LLVM c11305f23.
RETIRED = (
    525202,
    524075,
    528006,
    521190,
    521622,
    516101,
    534060,
    554958,
    520591,
    539597,
    529538,
    554987,
    538841,
    527045,
    523298,
    551884,
    568195,
    538117,
    526962,
    505771,
    495160,
    522484,
    490148,
    477801,
    473353,
    446354,
    471475,
    440745,
    436216,
    443347,
    437530,
    456019,
    440501,
    445107,
    447601,
    437047,
    463510,
    437281,
    433216,
)


def checked_clocks(report):
    with report.open(encoding="utf-8", newline="") as stream:
        intervals = list(csv.DictReader(stream))
    frames = [int(row["frame"]) for row in intervals]
    if frames != list(range(2, benchmark.FRAME_COUNT + 1)):
        raise ValueError(f"Expected intervals for frames 2–{benchmark.FRAME_COUNT} in {report}")
    for frame, row in zip(frames, intervals):
        retired = int(row["retired_instructions"])
        expected = RETIRED[frame - 2]
        if retired != expected:
            raise ValueError(
                f"Frame {frame} retired {retired:,} instructions, expected {expected:,} in {report}"
            )
    return [int(row["cpu_clocks"]) for row in intervals]


def replay(output, options, request):
    print(f"Replaying {options.profile}", flush=True)
    subprocess.run(benchmark.benchmark_command(options, output), check=True)
    receipt_path = benchmark.verify_receipt(output, request)
    receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
    if not receipt["completion_marker_verified"]:
        raise ValueError(f"Missing DEMO1 completion marker in {receipt_path}")
    if receipt["output_sha256"]["frames.sha256"] != FRAME_MANIFEST_SHA256:
        raise ValueError(f"Unexpected native frame hashes in {receipt_path}")
    return checked_clocks(receipt_path.with_name("intervals.csv"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("rom", "elf", "objdump", "reference", "wad", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument(
        "--variant", nargs=2, action="append", required=True, metavar=("PROFILE", "RUNNER")
    )
    args = parser.parse_args()
    profiles = [profile for profile, _ in args.variant]
    if (
        len(profiles) != 3
        or len(set(profiles)) != 3
        or any(re.fullmatch(r"[a-z0-9-]+", profile) is None for profile in profiles)
    ):
        parser.error("Provide three distinct SoC profiles")

    try:
        runners = [Path(runner).resolve(strict=True) for _, runner in args.variant]
        if len(set(runners)) != 3:
            parser.error("Provide a different simulator for each SoC profile")

        shared = {
            name: getattr(args, name).resolve(strict=True)
            for name in benchmark.INPUTS
            if name != "sim"
        }
        runs = []
        shared_hashes = []
        for profile, runner in zip(profiles, runners):
            options = argparse.Namespace(
                **shared,
                sim=runner,
                profile=profile,
                frames=benchmark.FRAME_COUNT,
                warmup=1,
                cycle_limit_scale=1,
                memory_model="one-cycle-rom-sram",
                require_tier1=True,
                texel_metrics=True,
            )
            request = benchmark.benchmark_request(options)
            if request["input_sha256"]["rom"] != ROM_SHA256:
                raise ValueError(f"Expected pinned TP0 ROM SHA-256 {ROM_SHA256} at {options.rom}")
            runs.append((args.output / profile, options, request))
            shared_hashes.append(
                {key: digest for key, digest in request["input_sha256"].items() if key != "sim"}
            )

        if not all(hashes == shared_hashes[0] for hashes in shared_hashes[1:]):
            raise ValueError("Shared benchmark inputs changed while preparing the runs")

        with ThreadPoolExecutor(max_workers=len(runs)) as pool:
            futures = [pool.submit(replay, *run) for run in runs]
            measurements = [future.result() for future in futures]

        table = [
            f"# TP0 Doom DEMO1 frames 2–{benchmark.FRAME_COUNT}",
            "",
            "| SoC profile | CPU clocks/frame | Min | Max | Retired/frame | CPI |",
            "| --- | ---: | ---: | ---: | ---: | ---: |",
        ]
        retired = statistics.mean(RETIRED)
        for profile, clocks in zip(profiles, measurements):
            mean = statistics.mean(clocks)
            table.append(
                f"| {profile} | {mean:,.1f} | {min(clocks):,} | {max(clocks):,} | "
                f"{retired:,.1f} | {mean / retired:.4f} |"
            )
        report = "\n".join(table) + "\n"
        with tempfile.TemporaryDirectory(dir=args.output) as temporary:
            staged = Path(temporary) / "table.md"
            staged.write_text(report, encoding="utf-8")
            staged.replace(args.output / staged.name)
        print(report, end="")
        print(
            f"Verified all {benchmark.FRAME_COUNT} native frames and pinned retirements on all three variants"
        )
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
