"""Extract timing from a verified route and publish a receipt for the analysis."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import tempfile

from runner import IMAGE_DIGEST, run_openroad


GROUPS = {"reg_reg", "input_reg", "reg_output", "macro_read", "macro_write", "overall"}
COUNTS = {
    "clock_count",
    "setup_violating_endpoints",
    "hold_violating_endpoints",
    "max_slew_violations",
    "max_capacitance_violations",
}
FLAGS = {"constraints_ok", "constrained_endpoints_ok"}
SLACKS = {
    f"{check}_{metric}"
    for check in ("setup", "hold")
    for metric in ("worst_slack", "total_negative_slack")
}


def one_match(pattern, text, description):
    matches = re.findall(pattern, text, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError(f"Expected one {description}; found {len(matches)}")
    return matches[0]


def number(value):
    value = float(value)
    if not math.isfinite(value):
        raise ValueError("Timing values must be finite")
    return value


def parse_timing(log):
    fields = {}
    for line in log.splitlines():
        if not line.startswith("CLOSURE "):
            continue
        _, name, *values = line.split()
        if name in fields or len(values) != 1:
            raise ValueError(f"Invalid timing metric: {line}")
        fields[name] = values[0]
    if fields.keys() != COUNTS | FLAGS | SLACKS:
        raise ValueError("Missing or unexpected timing metrics in OpenROAD log")
    if any(not fields[name].isdecimal() for name in COUNTS):
        raise ValueError("Timing violation counts must be nonnegative integers")
    if any(fields[name] not in ("0", "1") for name in FLAGS):
        raise ValueError("Constraint checks must report a Boolean result")
    counts = {name: int(fields[name]) for name in COUNTS}
    flags = {name: fields[name] == "1" for name in FLAGS}
    slacks = {name: number(fields[name]) for name in SLACKS}

    period = None
    paths = {}
    for group, group_period, slack, achieved in re.findall(
        r"^CHAR (\w+) period (\S+) slack (\S+) achieved (\S+)$", log, re.MULTILINE
    ):
        group_period, slack, achieved = map(number, (group_period, slack, achieved))
        if group in paths or group_period <= 0 or period not in (None, group_period):
            raise ValueError(f"Invalid or repeated path measurement for {group}")
        if not math.isclose(group_period - slack, achieved, abs_tol=1e-6):
            raise ValueError(f"Inconsistent projected setup period for {group}")
        period = group_period
        paths[group] = {"setup_slack_ns": slack, "setup_period_projection_ns": achieved}
    if paths.keys() != GROUPS or not re.search(r"^ time 1ns$", log, re.MULTILINE):
        raise ValueError("Expected six characterization path groups and timing in ns")

    checks = {}
    for check in ("setup", "hold"):
        worst = slacks[f"{check}_worst_slack"]
        tns = slacks[f"{check}_total_negative_slack"]
        violations = counts[f"{check}_violating_endpoints"]
        if tns > 0 or (worst < 0) != (violations > 0) or (tns < 0) != (violations > 0):
            raise ValueError(f"Inconsistent {check} timing metrics")
        checks[check] = {
            "worst_slack_ns": worst,
            "total_negative_slack_ns": tns,
            "violating_endpoints": violations,
        }
    if not math.isclose(
        checks["setup"]["worst_slack_ns"], paths["overall"]["setup_slack_ns"], abs_tol=1e-6
    ):
        raise ValueError("Setup worst slack disagrees with the overall path")
    hold_report = one_match(r"^worst slack min ([-+]?[0-9]+\.[0-9]+)$", log, "reported hold slack")
    hold_precision = len(hold_report.partition(".")[2])
    if not math.isclose(
        checks["hold"]["worst_slack_ns"],
        number(hold_report),
        abs_tol=0.5 * 10**-hold_precision + 1e-9,
    ):
        raise ValueError("Hold worst slack disagrees with the path report")

    electrical = {
        name: counts[name] for name in ("max_slew_violations", "max_capacitance_violations")
    }
    closed = (
        counts["clock_count"] == 1
        and all(flags.values())
        and not any(electrical.values())
        and not any(check["violating_endpoints"] for check in checks.values())
    )
    return {
        "clock": {"name": "core_clock", "count": counts["clock_count"], "period_ns": period},
        "constraints": flags,
        "paths": paths,
        "electrical": electrical,
        "closed": closed,
        **checks,
    }


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as data:
        for chunk in iter(lambda: data.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def publish(args):
    output = args.output_dir
    work = output / "work"
    provenance = output / "physical-provenance.txt"
    geometry = provenance.read_bytes()
    geometry_text = geometry.decode()
    layout = output / f"{args.top}.odb"
    design_def = output / f"{args.top}.def"
    drc = output / "drc.rpt"
    if drc.stat().st_size:
        raise ValueError("Timing requires a route with zero detailed-router violations")
    staged = {
        "layout.odb": layout,
        "library.lib": args.liberty,
        "macro.lib": args.macro_liberty,
        "constraints.sdc": args.constraints,
        "rcx_patterns.rules": args.rcx_rules,
        "timing.tcl": args.script,
        "closure.tcl": args.checks,
    }
    with tempfile.TemporaryDirectory(prefix=".timing-", dir=output) as directory:
        stage = Path(directory)
        for name, source in staged.items():
            shutil.copyfile(source, stage / name)
        inputs = {name: digest(stage / name) for name in staged}
        for source, checksum in (
            (layout, inputs["layout.odb"]),
            (args.liberty, inputs["library.lib"]),
            (args.macro_liberty, inputs["macro.lib"]),
            (args.constraints, inputs["constraints.sdc"]),
            (design_def, digest(design_def)),
            (drc, digest(drc)),
        ):
            recorded = one_match(
                rf"^([0-9a-f]{{64}})  {re.escape(source.name)}$", geometry_text, source.name
            )
            if recorded != checksum:
                raise ValueError(f"{source.name} differs from the verified physical route receipt")

        log = stage / "timing.log"
        run_openroad(stage, stage / "closure.tcl", log, threads=2, executable=args.openroad)
        report = log.read_text()
        analysis = parse_timing(report)
        spef = stage / "design.spef"
        with spef.open() as data:
            header = "".join(data.readline() for _ in range(6))
        one_match(rf'^\*DESIGN "({re.escape(args.top)})"$', header, "SPEF design")
        outputs = {"timing.log": digest(log), "work/design.spef": digest(spef)}
        receipt = {
            "schema_version": 1,
            "target": args.target,
            "top": args.top,
            "corner": {
                "liberty": "Nangate45 typical with fakeram45_512x64",
                "extraction": one_match(
                    r"Defined process_corner (\S+)", report, "extraction corner"
                ),
            },
            "engine": {
                "version": one_match(
                    r"^OpenROAD (\S+(?: [^\r\n]+)?)\s*$", report, "OpenROAD version"
                ).strip(),
                "threads": 2,
                **(
                    {"native_sha256": digest(Path(args.openroad))}
                    if args.openroad
                    else {"image": IMAGE_DIGEST}
                ),
            },
            "geometry": {
                "provenance_sha256": hashlib.sha256(geometry).hexdigest(),
                "verified": True,
                "router_violations": 0,
            },
            "sha256": {"inputs": inputs, "outputs": outputs},
            **analysis,
        }
        receipt_file = stage / "timing-receipt.json"
        receipt_file.write_text(
            json.dumps(receipt, indent=2, sort_keys=True, allow_nan=False) + "\n"
        )

        # The receipt marks publication of matching report and SPEF bytes.
        # The build stamp makes an interrupted publication retryable.
        for name in ("timing.tcl", "rcx_patterns.rules", "design.spef"):
            (stage / name).replace(work / name)
        log.replace(output / log.name)
        receipt_file.replace(output / receipt_file.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True)
    parser.add_argument("--top", required=True)
    for name in (
        "output-dir",
        "liberty",
        "macro-liberty",
        "constraints",
        "rcx-rules",
        "script",
        "checks",
    ):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--openroad")
    args = parser.parse_args()
    try:
        publish(args)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Timing receipt for {args.target}: {error}\n")


if __name__ == "__main__":
    main()
