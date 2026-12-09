#!/usr/bin/env python3
"""Summarize reference wall coverage, asset residency and column service."""

import argparse
from collections import Counter, deque
import csv
import json
from pathlib import Path

SCOPES = ("other", "wall", "sky", "masked_segment", "sprite")
CPU_PHASES = {"wall", "wall_math", "wall_get", "wall_draw"}


def read_jsonl(path):
    with path.open() as file:
        return [json.loads(line) for line in file]


def summarize(directory):
    runs = read_jsonl(directory / "walls.jsonl")
    textures = read_jsonl(directory / "wall_textures.jsonl")
    demand = (directory / "demand.bin").read_bytes()
    scope = None
    queue = deque()
    engine = None
    assets = {}
    counts = Counter()
    scored_counts = Counter()
    service = Counter()
    cpu_starts = {}
    cpu_clocks = Counter()
    cpu_intervals = Counter()
    grants = bytes(int(bool(value & 4)) for value in range(256))
    writes = bytes(int(value & 20 == 20) for value in range(256))
    denied = bytes(int(value & 132 == 128) for value in range(256))
    with (directory / "events.csv").open() as file:
        for row in csv.DictReader(file):
            cycle, frame, a, b, c, d, e, f, g = (
                int(row[key]) for key in ("cycle", "frame", "a", "b", "c", "d", "e", "f", "g")
            )
            event = row["event"]
            phase, _, endpoint = event.rpartition("_")
            if frame > 1 and phase in CPU_PHASES:
                key = (phase, a, b, c)
                if endpoint == "begin":
                    if key in cpu_starts:
                        raise ValueError(f"Overlapping CPU {phase} intervals")
                    cpu_starts[key] = cycle
                elif endpoint == "end":
                    cpu_clocks[phase] += cycle - cpu_starts.pop(key)
                    cpu_intervals[phase] += 1
            if event == "column_scope":
                scope = (cycle, SCOPES[a])
            elif event == "column_go":
                if not scope or scope[0] != cycle:
                    raise ValueError(f"Missing column classification at cycle {cycle}")
                queue.append((True, scope[1], b + 1, frame))
                counts[scope[1]] += 1
                if frame > 1:
                    scored_counts[scope[1]] += 1
            elif event == "span_go":
                queue.append((False, "span", b + 1, frame))
                counts["span"] += 1
                if frame > 1:
                    scored_counts["span"] += 1
            elif event == "engine_begin":
                if engine or not queue or queue[0][0] != bool(a):
                    raise ValueError(f"Engine start and submission trace differ at cycle {cycle}")
                engine = cycle, queue.popleft()
            elif event == "engine_end":
                start, (column, command_scope, pixels, issued_frame) = engine
                if column != bool(a):
                    raise ValueError(f"Engine mode changed mid-command at cycle {cycle}")
                if command_scope == "wall" and issued_frame > 1:
                    block = demand[start - 1:cycle - 1]
                    grant_count = block.translate(grants).count(1)
                    write_count = block.translate(writes).count(1)
                    denied_count = block.translate(denied).count(1)
                    refill_reads = grant_count - 2 * pixels
                    if write_count != pixels or refill_reads not in (0, 64):
                        raise ValueError(f"Unexpected wall column grant count at cycle {start}")
                    residual = cycle - start + 1 - denied_count - 2 * pixels - 2 * refill_reads
                    service[residual] += 1
                engine = None
            elif event == "wall_resource":
                key = f"lump:{e}" if e else f"composite:{d}"
                resource = assets.setdefault(key, {"bytes": g, "addresses": [],
                                                    "address_changes": 0,
                                                    "first_frame": frame})
                if g != resource["bytes"]:
                    raise ValueError(f"Resource {key} changed size")
                if not resource["addresses"] or resource["addresses"][-1] != f:
                    resource["address_changes"] += bool(resource["addresses"])
                    resource["addresses"].append(f)
            elif event in {"wall_composite_build", "wall_zone_alloc", "wall_zone_free"}:
                counts[event] += 1
                if frame > 1:
                    scored_counts[event] += 1
            elif event == "wall_patch_cache":
                key = "wall_patch_hit" if e else "wall_patch_miss"
                counts[key] += 1
                if frame > 1:
                    scored_counts[key] += 1
    if cpu_starts:
        raise ValueError("Unclosed CPU intervals")
    if queue or engine:
        raise ValueError("Unconsumed commands at final frame marker")
    return {
        "wall_runs_all_frames": len(runs),
        "wall_runs_scored_frames": sum(run["frame"] > 1 for run in runs),
        "all_frames": counts,
        "scored_frames": scored_counts,
        "scored_cpu_phase_clocks": cpu_clocks,
        "scored_cpu_phase_intervals": cpu_intervals,
        "texture_widths": {entry["texture"]: entry["mask"] + 1 for entry in textures},
        "resolved_pointer_table_bytes": 4 * sum(entry["mask"] + 1 for entry in textures),
        "backing_resource_bytes": sum(resource["bytes"] for resource in assets.values()),
        "backing_resources": assets,
        "wall_column_fixed_clocks_histogram": dict(sorted(service.items())),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(args.capture), indent=2))
