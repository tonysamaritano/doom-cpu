"""Run a registered core ladder against one firmware image and one native reference."""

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


MEMORY_MODEL = "one-cycle-rom-sram"
FRAMES = 10
FIRST_INTERVAL = 3
# The longest rung combines serialized fetch, interlocks and radix-2 multiply.
WATCHDOG_SCALE = 4


def read_manifest(path, final):
    with path.open(encoding="utf-8", newline="") as stream:
        rungs = list(csv.DictReader(stream, delimiter="\t"))
    if not rungs or rungs[0]["kind"] != "start":
        raise ValueError("Ladder manifest is missing its starting rung")
    names = [rung["rung"] for rung in rungs]
    if len(names) != len(set(names)) or final not in names:
        raise ValueError("Ladder manifest has duplicate rungs or no final rung")
    if [rung["rung"] for rung in rungs if rung["kind"] != "branch"][-1] != final:
        raise ValueError("The final rung must end the cumulative sequence")
    return rungs


def bench_args(args, simulator, profile, frames, scale, flags):
    parser = argparse.ArgumentParser(add_help=False)
    benchmark.add_profile_options(parser)
    return argparse.Namespace(
        **{
            name: getattr(args, name).resolve(strict=True)
            for name in benchmark.INPUTS
            if name != "sim"
        },
        sim=Path(simulator).resolve(strict=True),
        **vars(parser.parse_args(flags.split())),
        profile=profile,
        memory_model=MEMORY_MODEL,
        frames=frames,
        warmup=1,
        cycle_limit_scale=scale,
    )


def checked_receipt(path, request, frame_count, complete=False):
    receipt_path = benchmark.verify_receipt(path, request)
    receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
    if complete and not receipt["completion_marker_verified"]:
        raise ValueError(f"Expected a completed benchmark receipt at {receipt_path}")
    intervals_path = receipt_path.with_name("intervals.csv")
    with intervals_path.open(encoding="utf-8", newline="") as stream:
        clock_field = "cpu_clocks" if receipt["request"].get("texel_metrics") else "cycles"
        reader = csv.DictReader(stream)
        if clock_field not in (reader.fieldnames or []):
            raise ValueError(f"Missing required clock field {clock_field!r} in {intervals_path}")
        intervals = {
            int(row["frame"]): (int(row[clock_field]), int(row["retired_instructions"]))
            for row in reader
        }
    if list(intervals) != list(range(2, frame_count + 1)):
        raise ValueError(f"Unexpected interval range in {intervals_path}")
    if any(cycles <= 0 or retired <= 0 for cycles, retired in intervals.values()):
        raise ValueError(f"Nonpositive interval in {intervals_path}")
    hashes = receipt_path.with_name("frames.sha256").read_text(encoding="utf-8").splitlines()
    expected_names = [f"frame-{index}.idx" for index in range(1, frame_count + 1)]
    if [line.split()[-1] for line in hashes] != expected_names:
        raise ValueError(f"Unexpected frame manifest in {receipt_path.parent}")
    return receipt_path, intervals, hashes


def shared_input_digests(request):
    return {name: digest for name, digest in request["input_sha256"].items() if name != "sim"}


def run_rung(args, rung, frames, shared_hashes):
    options = bench_args(args, rung["sim"], rung["profile"], frames, WATCHDOG_SCALE, rung["flags"])
    request = benchmark.benchmark_request(options)
    if shared_input_digests(request) != shared_hashes:
        raise ValueError(f"Shared benchmark input hashes differ for {rung['rung']}")
    output = args.output / "receipts" / rung["rung"]
    output.mkdir(parents=True, exist_ok=True)
    command = benchmark.benchmark_command(options, output)
    log = output / "runner.log"
    print(f"Measuring {rung['rung']}", flush=True)
    with log.open("w", encoding="utf-8") as stream:
        result = subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT, check=False)
    if result.returncode:
        raise ValueError(f"Benchmark failed for {rung['rung']}. See {log}")
    return checked_receipt(output, request, frames)


def chip_area(path, top):
    text = Path(path).read_text(encoding="utf-8")
    pattern = rf"^\s*Chip area for module '\\{re.escape(top)}': ([0-9]+(?:\.[0-9]+)?)\s*$"
    match = re.findall(pattern, text, re.MULTILINE)
    if len(match) != 1 or float(match[0]) <= 0:
        raise ValueError(f"Expected one positive {top} chip area in {path}")
    return float(match[0])


def xc7_estimates(path, top):
    report = json.loads(Path(path).read_text(encoding="utf-8"))
    creator = report.get("creator", "")
    modules = report.get("modules", {})
    if not creator.startswith("Yosys ") or f"\\{top}" not in modules:
        raise ValueError(f"Expected Yosys xc7 core statistics in {path}")
    cells = report.get("design", {}).get("num_cells_by_type", {})
    if not cells or any(type(count) is not int or count < 0 for count in cells.values()):
        raise ValueError(f"Invalid Yosys xc7 cell counts in {path}")
    if any(cell.startswith(("DSP", "RAM")) for cell in cells):
        raise ValueError(f"Unexpected dedicated arithmetic or memory cell in {path}")
    lut_types = {f"LUT{width}" for width in range(1, 7)} | {"LUT6_2"}
    return {
        "xc7_lut_estimate": sum(count for cell, count in cells.items() if cell in lut_types),
        "xc7_ff_estimate": sum(count for cell, count in cells.items() if cell.startswith("FD")),
        "xc7_carry4_estimate": cells.get("CARRY4", 0),
    }


def macro_bits(path, top, macros):
    """Count storage in the declared memory macros that the xc7 estimate excludes."""
    report = json.loads(Path(path).read_text(encoding="utf-8"))
    modules = report.get("modules", {})
    if f"\\{top}" not in modules:
        raise ValueError(f"Expected Yosys memory statistics for {top} in {path}")
    bits = 0
    for macro in filter(None, macros.split(",")):
        matches = [
            stats
            for name, stats in modules.items()
            if name == f"\\{macro}" or name.startswith(f"$paramod\\{macro}\\")
        ]
        if len(matches) != 1 or matches[0].get("num_memory_bits", 0) <= 0:
            raise ValueError(f"Expected one {macro} memory in {path}")
        bits += matches[0]["num_memory_bits"]
    return bits


def compare(rung_name, intervals, hashes, reference_intervals, reference_hashes):
    if hashes != reference_hashes[: len(hashes)]:
        raise ValueError(f"Frame hashes differ for {rung_name}")
    for frame, (_, retired) in intervals.items():
        if retired != reference_intervals[frame][1]:
            raise ValueError(f"Retired instructions differ for {rung_name} at frame {frame}")


def delta(value, reference):
    difference = value - reference
    return difference, difference * 100 / reference


def measure_rows(rungs, measurements, final):
    rows = []
    for rung, (receipt, intervals, _) in zip(rungs, measurements):
        report = [intervals[frame] for frame in range(FIRST_INTERVAL, FRAMES + 1)]
        cycles = statistics.mean(cycles for cycles, _ in report)
        retired = statistics.mean(retired for _, retired in report)
        rows.append(
            {
                **{field: rung[field] for field in ("rung", "label", "kind", "commit", "delta")},
                "clocks": cycles,
                "retired": retired,
                "cpi": cycles / retired,
                "area": chip_area(rung["stats"], rung["top"]),
                "hash_match": True,
                "receipt": str(receipt),
                **xc7_estimates(rung["xc7_stats"], rung["top"]),
                "macro_bits": macro_bits(rung["xc7_memories"], rung["top"], rung["xc7_macros"]),
            }
        )
    base = rows[0]
    final_row = next(row for row in rows if row["rung"] == final)
    previous = None
    for row in rows:
        branch = row["kind"] == "branch"
        comparison = final_row if branch else previous
        for name, reference in (("previous", comparison), ("base", base)):
            for field in ("clocks", "area"):
                change, percentage = (
                    delta(row[field], reference[field]) if reference else (None, None)
                )
                row[f"{field}_delta_{name}"] = change
                row[f"{field}_pct_{name}"] = percentage
        if not branch:
            previous = row
    return rows


# Source keys, report labels, and presentation formats share one column order.
COLUMNS = (
    ("rung", "Rung", "s"),
    ("label", "Label", "s"),
    ("commit", "Commit", "s"),
    ("delta", "Knob delta", "s"),
    ("clocks", "Clocks/frame", ",.1f"),
    ("retired", "Retired/frame", ",.1f"),
    ("cpi", "CPI", ".3f"),
    ("clocks_delta_previous", "Δ clocks vs prior", "+,.1f"),
    ("clocks_pct_previous", "Δ % vs prior", "+.2f"),
    ("clocks_delta_base", "Δ clocks vs base", "+,.1f"),
    ("clocks_pct_base", "Δ % vs base", "+.2f"),
    ("area", "Nangate45 µm²", ",.2f"),
    ("area_delta_previous", "Δ µm² vs prior", "+,.2f"),
    ("area_pct_previous", "Area Δ % vs prior", "+.2f"),
    ("area_delta_base", "Δ µm² vs base", "+,.2f"),
    ("area_pct_base", "Area Δ % vs base", "+.2f"),
    ("xc7_lut_estimate", "xc7 LUTs (Yosys estimate)", ",d"),
    ("xc7_ff_estimate", "xc7 FFs (Yosys estimate)", ",d"),
    ("xc7_carry4_estimate", "xc7 CARRY4s (Yosys estimate)", ",d"),
    ("macro_bits", "SRAM macro bits (not in xc7 counts)", ",d"),
    ("hash_match", "Native hashes match", "s"),
)


def publish(args, rows, reference_receipt):
    with tempfile.TemporaryDirectory(prefix=".sweep-", dir=args.output) as staging:
        temporary = Path(staging)
        headings = [label for _, label, _ in COLUMNS]
        with (temporary / "table.csv").open("w", encoding="utf-8", newline="") as stream:
            writer = csv.writer(stream)
            writer.writerow(headings)
            writer.writerows([row[field] for field, _, _ in COLUMNS] for row in rows)

        if args.expect_table_sha256:
            digest = benchmark.file_digest(temporary / "table.csv")
            if digest != args.expect_table_sha256:
                raise ValueError(
                    f"table.csv SHA-256 is {digest}, expected {args.expect_table_sha256}"
                )

        def markdown_cells(row):
            for field, _, style in COLUMNS:
                value = row[field]
                if value is None:
                    yield "—"
                elif field == "hash_match":
                    yield "yes" if value else "no"
                else:
                    yield format(value, style)

        table = [
            f"Intervals {FIRST_INTERVAL}–{FRAMES} with one-cycle ROM and SRAM. "
            "Base comparisons use the oldest rung. Branches use the final cumulative "
            "rung for the prior comparison. Nangate45 area includes any SRAM macro. "
            "The xc7 counts exclude it, because it is a RAM, not logic; "
            "its size is listed separately.",
            "",
            "| " + " | ".join(headings) + " |",
            "| " + " | ".join("---" for _ in headings) + " |",
            *["| " + " | ".join(markdown_cells(row)) + " |" for row in rows],
        ]
        if args.variant_stats:
            area = chip_area(args.variant_stats, args.variant_top)
            table.extend(
                [
                    "",
                    f"The area columns describe the core. The shared "
                    f"{args.variant_top} peripheral occupies {area:,.2f} µm² on Nangate45.",
                ]
            )
        (temporary / "table.md").write_text("\n".join(table) + "\n", encoding="utf-8")
        report = {
            "first_interval": FIRST_INTERVAL,
            "last_interval": FRAMES,
            "memory_model": MEMORY_MODEL,
            "firmware": {"march": args.march, "mattr": args.mattr},
            "reference_receipt": str(reference_receipt),
            "rungs": rows,
        }
        (temporary / "sweep.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        for artifact in ("table.csv", "table.md", "sweep.json"):
            (temporary / artifact).replace(args.output / artifact)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for option in (
        "manifest",
        "output",
        "rom",
        "elf",
        "objdump",
        "reference",
        "wad",
        "base-receipt",
        "base-sim",
    ):
        parser.add_argument(f"--{option}", type=Path, required=not option.startswith("base-"))
    for option in ("final", "march", "mattr"):
        parser.add_argument(f"--{option}", required=True)
    parser.add_argument("--expect-table-sha256")
    parser.add_argument("--variant-stats", type=Path)
    parser.add_argument("--variant-top")
    parser.add_argument("--base-profile")
    parser.add_argument("--base-frames", type=int)
    parser.add_argument("--base-watchdog", type=int)
    parser.add_argument("--base-flags", default="")
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()

    try:
        rungs = read_manifest(args.manifest, args.final)
        for rung in rungs:
            if (rung["march"], rung["mattr"]) != (args.march, args.mattr):
                raise ValueError(f"Firmware identity differs for {rung['rung']}")

        if args.smoke:
            final = next(rung for rung in rungs if rung["rung"] == args.final)
            start = rungs[0]
            options = bench_args(
                args, start["sim"], start["profile"], 2, WATCHDOG_SCALE, start["flags"]
            )
            shared_hashes = shared_input_digests(benchmark.benchmark_request(options))
            _, intervals, hashes = run_rung(args, start, 2, shared_hashes)
            _, final_intervals, final_hashes = run_rung(args, final, 2, shared_hashes)
            compare(final["rung"], final_intervals, final_hashes, intervals, hashes)
            print("Oldest and final rungs match the native hashes and retired counts")
            return

        if not all(
            (
                args.base_receipt,
                args.base_sim,
                args.base_profile,
                args.base_frames,
                args.base_watchdog,
            )
        ):
            parser.error("The full sweep requires the independent benchmark receipt and its inputs")
        base_options = bench_args(
            args,
            args.base_sim,
            args.base_profile,
            args.base_frames,
            args.base_watchdog,
            args.base_flags,
        )
        final = next(rung for rung in rungs if rung["rung"] == args.final)
        if Path(final["sim"]).samefile(base_options.sim):
            raise ValueError("The independent benchmark and final rung share a runner")
        base_request = benchmark.benchmark_request(base_options)
        reference_path, reference_intervals, reference_hashes = checked_receipt(
            args.base_receipt,
            base_request,
            args.base_frames,
            complete=True,
        )
        shared_hashes = shared_input_digests(base_request)

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(
                pool.map(lambda rung: run_rung(args, rung, FRAMES, shared_hashes), rungs)
            )
        for rung, (receipt, intervals, hashes) in zip(rungs, results):
            compare(rung["rung"], intervals, hashes, reference_intervals, reference_hashes)
            if rung["rung"] == args.final:
                measured = receipt.with_name("intervals.csv").read_bytes()
                reference = reference_path.with_name("intervals.csv").read_bytes()
                if not reference.startswith(measured):
                    raise ValueError(
                        "Final rung interval counters differ from the independent receipt"
                    )

        publish(args, measure_rows(rungs, results, args.final), reference_path)
        print(f"Verified {len(rungs)} rungs and wrote {args.output / 'table.md'}")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
