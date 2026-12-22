#!/usr/bin/env python3
"""Replay bounded batches of safe, consecutive regular visplanes."""

from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import defaultdict, deque
import csv
import json
from pathlib import Path
from statistics import mean

from replay_timing import (
    ACTIVE_SPAN,
    BUSY,
    CPU,
    RATES,
    ROW_CACHE_CLEAR_CLOCKS,
    check_baseline,
    load_trace,
    replay,
    require,
    simulate_plane,
)

PIN_CLOCKS, UNPIN_CLOCKS = 12, 12
# The captured demand contains grants on the real CPU's fixed schedule.
# Descriptor preparation is new code; assume a word load every four edges.
DESCRIPTOR_LOAD_SPACING = 4
BARRIER_EVENTS = {
    "column_go",
    "sky_begin",
    "draw_planes_end",
    "render_end",
    "masked_begin",
    "zone_alloc",
    "zone_free",
}
REQUIRED_EVENTS = {"draw_planes_end", "masked_begin", "flat_cache_begin", "flat_cache_end"}


def read_boundaries(directory):
    barriers = defaultdict(list)
    seen = set()
    with (directory / "events.csv").open() as handle:
        for row in csv.DictReader(handle):
            event = row["event"]
            seen.add(event)
            if event in BARRIER_EVENTS:
                barriers[int(row["frame"])].append(int(row["cycle"]))
    sources = {}
    with (directory / "planes.jsonl").open() as handle:
        for line in handle:
            plane = json.loads(line)
            sources[plane["id"]] = int(plane["source"])
    return barriers, sources, seen


def groups_for_frame(planes, barriers):
    group = []
    for plane in planes:
        if group:
            previous = group[-1]
            first = bisect_right(barriers, previous.end)
            if first < len(barriers) and barriers[first] <= plane.ready:
                yield group
                group = []
        group.append(plane)
    if group:
        yield group


def descriptor_edges(rate, pin):
    prepare = bytes(
        CPU if i % DESCRIPTOR_LOAD_SPACING == 0 else 0 for i in range(rate.descriptor_prepare)
    )
    mmio = bytes(rate.descriptor_words * rate.descriptor_word_cycles)
    # Record the already PU_STATIC flat in the deferred-release list.
    pin_work = bytes([CPU]) + bytes(PIN_CLOCKS - 1) if pin else b""
    return prepare + pin_work + mmio


class Producer:
    """Run inter-plane CPU work byte-for-byte, with credits for plane descriptors."""

    def __init__(self, group, depth, rate, demand):
        descriptor = descriptor_edges(rate, True)
        self.jobs = deque()
        for index in range(1, len(group)):
            previous, upcoming = group[index - 1], group[index]
            # Defer W_ReleaseLumpNum (release..end) for every plane.
            retained = demand[previous.end - 1 : upcoming.ready - 1]
            self.jobs.append((index, retained + descriptor))
        self.depth = depth
        self.current = None
        self.ready = deque()
        self.counters = defaultdict(int)
        self.active = False
        self.offset = 0

    def advance(self):
        if not self.active:
            require(self.current or self.jobs or self.ready, "descriptor producer starved")
        self.counters["wall"] += 1
        if self.current is None and self.jobs:
            if len(self.ready) + int(self.active) < self.depth:
                self.current = self.jobs.popleft()
                self.offset = 0
            else:
                self.counters["queue_full_block"] += 1
                return False
        if self.current is None:
            self.counters["final_drain_block"] += 1
            return False
        index, work = self.current
        edge = work[self.offset]
        self.offset += 1
        self.counters["cpu_work"] += 1
        self.counters["cpu_concurrent"] += int(self.active)
        self.counters["concurrent_cpu_grants"] += int(bool(edge & CPU) and self.active)
        if self.offset == len(work):
            self.ready.append(index)
            self.counters["max_queued"] = max(len(self.ready), self.counters["max_queued"])
            self.current = None
        return bool(edge & CPU)


def simulate_group(group, depth, rate, local_rows, demand, sources):
    result = defaultdict(int)
    lead = 0
    first = group[0]
    for edge in demand[first.ready - 1 : first.release - 1]:
        if not (edge & BUSY) or edge & ACTIVE_SPAN:
            break
        lead += 1
    result["entry_drain"] = lead
    result["groups"] = 1
    result["planes"] = len(group)
    result["max_pinned_bytes"] = 4096 * len({sources[plane.identity] for plane in group})
    deferred = sum(plane.end - plane.release for plane in group)
    if len(group) == 1:
        service = simulate_plane(first, rate, local_rows, lead)
        result["group_clocks"] = service["replacement"] + deferred
        result["final_drain_block"] = service["modeled_plane_clocks"]
        result["pixel_busy"] = service["pixel_busy"]
        result["plane_service"] = service["modeled_plane_clocks"]
        result["issued_commands"] = service["issued_commands"]
        result["issued_pixels"] = service["issued_pixels"]
        return result

    producer = Producer(group, depth, rate, demand)
    for index, plane in enumerate(group):
        if index:
            while not producer.ready:
                producer.advance()
            require(producer.ready.popleft() == index, "plane descriptor reordered")
        producer.active = True
        service = simulate_plane(plane, rate, local_rows, 0, cpu_request=producer.advance)
        producer.active = False
        for key in ("pixel_cpu_stall", "pixel_busy", "issued_commands", "issued_pixels"):
            result[key] += service[key]
        result["plane_service"] += service["modeled_plane_clocks"]
    require(
        not producer.current and not producer.jobs and not producer.ready,
        "producer left a plane pending",
    )
    result.update(producer.counters)
    result["pin_unpin_clocks"] = (PIN_CLOCKS + UNPIN_CLOCKS) * len(group)
    result["group_clocks"] = (
        lead
        + len(descriptor_edges(rate, True))
        + 2 * rate.poll_cycles
        + producer.counters["wall"]
        + deferred
        + UNPIN_CLOCKS * len(group)
    )
    return result


def run(depth, rate, baseline, demand, frames, planes, barriers, sources, fenced):
    results = []
    for frame in range(2, 41):
        frame_result = defaultdict(int)
        local_rows = {}
        groups = groups_for_frame(planes[frame], barriers[frame])
        if depth == 1:
            groups = ([plane] for group in groups for plane in group)
        for group in groups:
            result = simulate_group(group, depth, rate, local_rows, demand, sources)
            result["baseline_window"] = group[-1].end - group[0].ready
            for key, value in result.items():
                if key in ("max_queued", "max_pinned_bytes"):
                    frame_result[key] = max(value, frame_result[key])
                else:
                    frame_result[key] += value
        reference = fenced[frame - 2]
        retained_busy = (
            reference["modeled_pixel_busy"] - reference["pixel_busy"] - reference["entry_drain"]
        )
        frame_result["modeled_clocks"] = (
            baseline[frame]["cpu_clocks"]
            + ROW_CACHE_CLEAR_CLOCKS
            - frame_result["baseline_window"]
            + frame_result["group_clocks"]
        )
        frame_result["modeled_pixel_busy"] = (
            retained_busy + frame_result["pixel_busy"] + frame_result["entry_drain"]
        )
        frame_result["modeled_tp_total_busy"] = (
            retained_busy
            + frame_result["plane_service"]
            + frame_result["entry_drain"]
            + ROW_CACHE_CLEAR_CLOCKS
        )
        frame_result["fenced_clocks"] = reference["modeled_clocks"]
        frame_result["saved_clocks"] = reference["modeled_clocks"] - frame_result["modeled_clocks"]
        frame_result["extra_engine_clocks"] = (
            frame_result["plane_service"] - reference["modeled_plane_clocks"]
        )
        frame_result["saved_poll_clocks"] = (
            (frame_result["planes"] - frame_result["groups"]) * 2 * rate.poll_cycles
        )
        require(
            frame_result["saved_clocks"]
            == frame_result["cpu_concurrent"]
            + frame_result["saved_poll_clocks"]
            - frame_result["pin_unpin_clocks"]
            - frame_result["extra_engine_clocks"],
            f"frame {frame}: inconsistent batch accounting",
        )
        for key in ("issued_commands", "issued_pixels"):
            require(
                frame_result[key] == reference[key], f"frame {frame}: {key} differs from fenced"
            )
        if depth == 1:
            for key in ("modeled_clocks", "modeled_pixel_busy", "modeled_tp_total_busy"):
                require(
                    frame_result[key] == reference[key], f"frame {frame}: blocking {key} differs"
                )
        results.append({"frame": frame, **frame_result})
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("intervals", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument(
        "--depth",
        action="append",
        metavar="COUNT|all",
        help="maximum in-flight planes including active, repeatable (default: 1, 2, 4, all)",
    )
    args = parser.parse_args()
    scenario_names = list(dict.fromkeys(args.depth or ("1", "2", "4", "all")))
    for depth in scenario_names:
        if depth != "all" and (not depth.isdecimal() or int(depth) < 1):
            parser.error("--depth requires a positive integer or all")
    rate = next(rate for rate in RATES if rate.name == "reference")
    frames, planes, _ = load_trace(args.capture / "events.csv")
    barriers, sources, seen = read_boundaries(args.capture)
    require(REQUIRED_EVENTS <= seen, f"missing batch markers: {sorted(REQUIRED_EVENTS - seen)}")
    print("Observed batch barrier events:", ", ".join(sorted(seen & BARRIER_EVENTS)), flush=True)
    demand = (args.capture / "demand.bin").read_bytes()
    baseline = check_baseline(args.intervals, demand, frames)
    fenced = replay(rate, baseline, demand, frames, planes)
    args.output.mkdir(parents=True, exist_ok=True)
    scenarios = {}
    rows = []
    for scenario in scenario_names:
        depth = max(map(len, planes.values())) if scenario == "all" else int(scenario)
        values = run(depth, rate, baseline, demand, frames, planes, barriers, sources, fenced)
        rows.extend({"descriptor_depth": scenario, **row} for row in values)
        keys = sorted(set().union(*(row.keys() for row in values)) - {"frame"})
        means = {key: mean(row.get(key, 0) for row in values) for key in keys}
        means["pixel_busy_percent"] = 100 * means["modeled_pixel_busy"] / means["modeled_clocks"]
        means["tp_total_busy_percent"] = (
            100 * means["modeled_tp_total_busy"] / means["modeled_clocks"]
        )
        means["saved_percent_of_fenced"] = 100 * means["saved_clocks"] / means["fenced_clocks"]
        scenarios[scenario] = {
            "means": means,
            "max_pinned_bytes": max(row["max_pinned_bytes"] for row in values),
            "max_queued": max(row.get("max_queued", 0) for row in values),
            "frames_faster_than_fenced": sum(row["saved_clocks"] > 0 for row in values),
        }
    summary = {"barriers": sorted(seen & BARRIER_EVENTS), "scenarios": scenarios}
    (args.output / "overlap.json").write_text(json.dumps(summary, indent=2) + "\n")
    with (args.output / "overlap.csv").open("w") as file:
        keys = list(rows[0]) + sorted(set().union(*(row.keys() for row in rows)) - rows[0].keys())
        writer = csv.DictWriter(file, keys)
        writer.writeheader()
        writer.writerows(rows)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
