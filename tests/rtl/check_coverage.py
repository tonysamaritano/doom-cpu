"""Merge and check Verilator's text coverage records from RTL tests."""

import argparse
import re
import sys
from collections import Counter
from pathlib import Path


HEADER = "# SystemC::Coverage-3"
RECORD = re.compile(r"C '(.*)' ([0-9]+)")


def read_coverage(path):
    lines = path.read_text(encoding="utf-8").split("\n")
    if lines[0] != HEADER:
        raise ValueError(f"{path}: unexpected coverage header")

    counts = {}
    for line in filter(None, lines[1:]):
        match = RECORD.fullmatch(line)
        if match is None:
            raise ValueError(f"{path}: malformed coverage record {line!r}")
        key, hits = match.groups()
        if key in counts:
            raise ValueError(f"{path}: duplicate coverage point {key!r}")
        counts[key] = int(hits)
    if not counts:
        raise ValueError(f"{path}: no coverage points")
    return counts


def main(
    output_dir,
    rtl_sources,
    input_files,
    required_kinds,
    stable_bits=(),
    report_only_toggle=False,
    unreachable_points=(),
):
    if not input_files:
        raise ValueError("Provide at least one test coverage file")

    counts = Counter(read_coverage(input_files[0]))
    for path in input_files[1:]:
        result = read_coverage(path)
        if result.keys() != counts.keys():
            raise ValueError(f"{path}: coverage points differ across test runs")
        counts.update(result)

    expected_files = {path.resolve() for path in rtl_sources}
    files_seen = set()
    totals = Counter()
    covered = Counter()
    misses = []
    totals_by_source = Counter()
    covered_by_source = Counter()
    stable_points = {
        (Path(source).resolve(), f"{bit}:{direction}")
        for source, bit in stable_bits
        for direction in ("0->1", "1->0")
    }
    seen_stable = set()
    unreachable = set()
    unreachable_locations = {}
    # Independent configuration knobs can declare the same exclusion.
    for filename, statement, kind, name in dict.fromkeys(map(tuple, unreachable_points)):
        source = Path(filename).resolve()
        text = source.read_text(encoding="utf-8")
        pattern = r"\s+".join(re.escape(token) for token in statement.split())
        matches = list(re.finditer(pattern, text))
        if len(matches) != 1:
            raise ValueError(f"{source}: expected one statement matching {statement!r}")
        match = matches[0]
        first = text.count("\n", 0, match.start()) + 1
        last = first + match.group().count("\n")
        exclusion = (source, first, last, kind, name)
        unreachable.add(exclusion)
        for line in range(first, last + 1):
            location = (source, line, kind, name)
            if location in unreachable_locations:
                raise ValueError(
                    f"{source}:{line}: overlapping unreachable exclusions for {kind} {name}"
                )
            unreachable_locations[location] = exclusion
    seen_unreachable = {}
    for key, hits in counts.items():
        fields = dict(field.split("\x02", 1) for field in key.split("\x01")[1:])
        source = Path(fields["f"]).resolve()
        if source not in expected_files:
            continue
        files_seen.add(source)
        kind = fields["t"]
        totals[kind] += 1
        totals_by_source[source, kind] += 1
        point = (source, fields.get("o", ""))
        if kind == "toggle" and point in stable_points:
            if hits:
                raise ValueError(f"Expected stable bit toggled: {source.name} {point[1]}")
            seen_stable.add(point)
            continue
        line = int(fields["l"])
        exception = unreachable_locations.get((source, line, kind, point[1]))
        if exception is not None:
            if hits or exception in seen_unreachable:
                raise ValueError(
                    f"Expected one unreachable counter: {source.name}:{line} {kind} {point[1]}"
                )
            seen_unreachable[exception] = (source, line, kind, point[1])
            continue
        if hits:
            covered[kind] += 1
            covered_by_source[source, kind] += 1
        else:
            misses.append((source.name, line, int(fields.get("n", 0)), kind, point[1]))

    merged = [HEADER]
    merged.extend(f"C '{key}' {hits}" for key, hits in sorted(counts.items()))
    (output_dir / "merged.dat").write_text("\n".join(merged) + "\n", encoding="utf-8")

    summary = [f"{kind}: {covered[kind]}/{total}" for kind, total in sorted(totals.items())]
    if len(expected_files) > 1:
        summary.extend(
            f"  {source.name} {kind}: {covered_by_source[source, kind]}/{total}"
            for (source, kind), total in sorted(totals_by_source.items())
        )
    if seen_stable:
        summary.append(f"Expected stable toggle points: {len(seen_stable)}")
        summary.extend(f"  {source.name} {point}" for source, point in sorted(seen_stable))
    if seen_unreachable:
        summary.append(f"Expected unreachable points: {len(seen_unreachable)}")
        summary.extend(
            f"  {source.name}:{line} {kind} {name}"
            for source, line, kind, name in sorted(seen_unreachable.values())
        )
    details = [
        f"{source}:{line}:{column} {kind} {point}"
        for source, line, column, kind, point in sorted(misses)
    ]
    (output_dir / "report.txt").write_text("\n".join(summary + details) + "\n", encoding="utf-8")
    print("\n".join(summary))

    if not expected_files or files_seen != expected_files:
        missing = ", ".join(str(path) for path in sorted(expected_files - files_seen))
        raise ValueError(f"Missing RTL coverage: {missing}")
    for kind in required_kinds:
        if not totals[kind]:
            raise ValueError(f"No {kind} coverage points")
    failures = [point for point in misses if not report_only_toggle or point[3] != "toggle"]
    if failures:
        raise ValueError(
            f"{len(failures)} uncovered coverage points. See {output_dir / 'report.txt'}"
        )
    if seen_stable != stable_points:
        raise ValueError(
            f"Expected stable coverage points missing: {sorted(stable_points - seen_stable)}"
        )
    if seen_unreachable.keys() != unreachable:
        raise ValueError(
            f"Expected unreachable coverage points missing: {sorted(unreachable - seen_unreachable.keys())}"
        )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output_dir", type=Path)
    parser.add_argument("input_files", type=Path, nargs="+")
    parser.add_argument("--rtl-sources", type=Path, nargs="+", required=True)
    parser.add_argument("--require-kinds", nargs="+", default=["line", "branch", "expr", "toggle"])
    parser.add_argument(
        "--stable-bit",
        nargs=2,
        action="append",
        default=[],
        metavar=("SOURCE", "BIT"),
        help="Require both toggle counters for this bit to be zero",
    )
    parser.add_argument(
        "--report-only-toggle",
        action="store_true",
        help="Report toggle coverage without requiring every data bit to switch",
    )
    parser.add_argument(
        "--unreachable-point",
        nargs=4,
        action="append",
        default=[],
        metavar=("SOURCE", "STATEMENT", "KIND", "NAME"),
        help="Require one matching counter to be present and unhit",
    )
    args = parser.parse_args()
    try:
        main(
            args.output_dir,
            args.rtl_sources,
            args.input_files,
            args.require_kinds,
            args.stable_bit,
            args.report_only_toggle,
            args.unreachable_point,
        )
    except (KeyError, OSError, ValueError) as error:
        sys.exit(str(error))
