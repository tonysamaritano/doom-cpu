"""Compare indexed DEMO1 receipts at hypothetical CPU clock frequencies."""

import argparse
import json
import math
import tempfile
from pathlib import Path

from check_doom_index import FRAME_COUNT, NATIVE_GOLDEN
from microarch_sweep import MEMORY_MODEL, checked_receipt, compare, shared_input_digests


def compare_clocks(variants, clocks):
    """Use the first profile at the first clock as the throughput baseline."""
    if len(variants) < 2 or len({profile for profile, _ in variants}) != len(variants):
        raise ValueError("Provide at least two distinct profiles")
    if not clocks or any(not math.isfinite(mhz) or mhz <= 0 for mhz in clocks):
        raise ValueError("Clock frequencies must be finite and positive")

    native = NATIVE_GOLDEN.read_text(encoding="utf-8").splitlines()[-1]
    rows = []
    simulators = set()
    for profile, directory in variants:
        path, intervals, hashes = checked_receipt(Path(directory), None, FRAME_COUNT, complete=True)
        receipt = json.loads(path.read_text(encoding="utf-8"))
        request = receipt["request"]
        if (
            request["profile"] != profile
            or request["frames"] != FRAME_COUNT
            or request["warmup"] != 1
            or request["memory_model"] != MEMORY_MODEL
            or receipt["native_frame_sha256"] != native
        ):
            raise ValueError(f"Unexpected benchmark or native reference for {profile} in {path}")
        simulator = request["input_sha256"]["sim"]
        if simulator in simulators:
            raise ValueError(f"Repeated simulator for {profile}")
        simulators.add(simulator)
        if not rows:
            shared = shared_input_digests(request)
            reference, frames = intervals, hashes
        elif shared_input_digests(request) != shared:
            raise ValueError(f"Shared benchmark inputs differ for {profile}")
        else:
            compare(profile, intervals, hashes, reference, frames)

        cycles, retired = map(sum, zip(*intervals.values()))
        per_frame = cycles / len(intervals)
        if not rows:
            baseline = per_frame
        rows.append(
            [
                profile.removesuffix("-index-bench"),
                f"{per_frame:,.1f}",
                f"{retired / len(intervals):,.1f}",
                f"{cycles / retired:.3f}",
                f"{clocks[0] * per_frame / baseline:.2f}",
                *(f"{mhz * 1e6 / per_frame:.2f}" for mhz in clocks),
            ]
        )

    headings = [
        "Core",
        "Cycles/frame",
        "Retired/frame",
        "CPI",
        "Break-even MHz",
        *(f"FPS at {mhz:g} MHz" for mhz in clocks),
    ]
    return "\n".join(
        [
            (
                f"Indexed DEMO1 frames 2–{FRAME_COUNT} with one-cycle ROM and SRAM. "
                f"All {FRAME_COUNT} frame hashes and all per-frame retirement counts match."
            ),
            "",
            (
                f"Break-even matches {rows[0][0]} at {clocks[0]:g} MHz. "
                "Projected FPS excludes display scanout and assumes the stated clock is achievable."
            ),
            "",
            *("| " + " | ".join(row) + " |" for row in [headings, ["---"] * len(headings), *rows]),
            "",
            f"ROM SHA-256 `{shared['rom']}`",
            "",
        ]
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--variant", nargs=2, action="append", required=True, metavar=("PROFILE", "RECEIPT_DIR")
    )
    parser.add_argument(
        "--mhz",
        type=float,
        nargs="+",
        default=[52, 60, 65, 70, 75],
        help="Projection frequencies, starting with the baseline (default %(default)s)",
    )
    args = parser.parse_args()
    try:
        table = compare_clocks(args.variant, args.mhz)
        args.output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=args.output) as staging:
            path = Path(staging) / "table.md"
            path.write_text(table, encoding="utf-8")
            path.replace(args.output / "table.md")
        print(table, end="")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Clock comparison failed to verify inputs. {error}\n")


if __name__ == "__main__":
    main()
