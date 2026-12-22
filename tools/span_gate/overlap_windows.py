#!/usr/bin/env python3
"""Measure baseline retained work between adjacent regular planes."""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path


BOUNDARIES = {"sky_begin", "draw_planes_end", "masked_begin", "frame"}


def measure(directory):
    demand = (directory / "demand.bin").read_bytes()
    cpu_grant = bytes(int(bool(value & 1)) for value in range(256))
    groups = []
    group = []
    planes = {}
    boundaries = Counter()
    with (directory / "events.csv").open() as file:
        for row in csv.DictReader(file):
            frame, cycle, plane = (int(row[key]) for key in ("frame", "cycle", "a"))
            event = row["event"]
            if event == "normal_begin":
                planes[plane] = {
                    "id": plane,
                    "frame": frame,
                    "normal_begin": cycle,
                    "allocations": 0,
                    "frees": 0,
                }
                group.append(planes[plane])
            elif event in {
                "normal_ready",
                "normal_release",
                "normal_end",
                "flat_cache_begin",
                "flat_cache_end",
            }:
                record = planes[plane]
                record[event] = cycle
                if event == "flat_cache_begin":
                    record["lump"] = int(row["b"])
                if event == "flat_cache_end":
                    record["source"] = int(row["b"])
            elif event == "zone_alloc":
                planes[plane]["allocations"] += 1
            elif event == "zone_free":
                planes[plane]["frees"] += 1
            elif event in BOUNDARIES:
                if frame > 1:
                    boundaries[event] += 1
                if group:
                    groups.append(group)
                    group = []
    summary = Counter()
    groups_by_size = Counter()
    adjacent = []
    for group in groups:
        if group[0]["frame"] == 1:
            continue
        groups_by_size[len(group)] += 1
        summary["planes"] += len(group)
        summary["groups"] += 1
        summary["distinct_flat_payload_bytes_max"] = max(
            summary["distinct_flat_payload_bytes_max"],
            4096 * len({plane["lump"] for plane in group}),
        )
        summary["group_allocations"] += sum(plane["allocations"] for plane in group)
        summary["group_frees"] += sum(plane["frees"] for plane in group)
        for first, second in zip(group, group[1:]):
            gap_begin = first["normal_end"]
            gap_end = second["normal_ready"]
            gap_clocks = gap_end - gap_begin
            gap_cpu = demand[gap_begin - 1 : gap_end - 1].translate(cpu_grant).count(1)
            item = {
                "frame": first["frame"],
                "previous": first["id"],
                "next": second["id"],
                "clocks": gap_clocks,
                "cpu_grants": gap_cpu,
                "cache_clocks": second["flat_cache_end"] - second["flat_cache_begin"],
                "release_clocks": gap_begin - first["normal_release"],
                "same_lump": first["lump"] == second["lump"],
            }
            adjacent.append(item)
            summary["adjacent_pairs"] += 1
            summary["adjacent_same_lump"] += item["same_lump"]
            summary["preparation_clocks"] += gap_clocks
            summary["preparation_cpu_grants"] += gap_cpu
            summary["preparation_cache_clocks"] += item["cache_clocks"]
            summary["deferred_release_clocks"] += item["release_clocks"]
            summary["maximum_preparation_clocks"] = max(
                summary["maximum_preparation_clocks"], gap_clocks
            )
    return {
        "frames": "2-40",
        "summary": summary,
        "boundaries": {event: boundaries[event] for event in sorted(BOUNDARIES)},
        "groups_by_size": dict(sorted(groups_by_size.items())),
        "adjacent": adjacent,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    args = parser.parse_args()
    print(json.dumps(measure(args.capture), indent=2))
