#!/usr/bin/env python3
"""Replay ordered wall setup, column pixels, and a fenced regular-plane pass."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict, deque
import csv
from dataclasses import dataclass, field
import json
from pathlib import Path
from statistics import mean

from replay_timing import (
    BUSY,
    CPU,
    TP,
    WRITE,
    RATES,
    check_baseline,
    count_flags,
    load_trace,
    replay,
    require,
)

TP_REQUEST = 128
FIFO_DEPTH = 8
TANGENT_WORDS = 4096
BARRIERS = {"zone_alloc", "zone_free", "wall_zone_alloc", "wall_zone_free", "status_read"}
WALL_BOUNDARIES = {"normal_begin", "sky_begin", "draw_planes_end", "masked_begin", "render_end"}


@dataclass(frozen=True)
class Event:
    cycle: int
    frame: int
    event: str
    fields: tuple


@dataclass
class Draw:
    stages: dict = field(default_factory=dict)
    fields: tuple = ()
    go: int = 0
    service: bytes = b""
    resource: tuple = ()
    patch_cache_miss: bool = False


@dataclass(frozen=True)
class Rate:
    name: str
    run_prepare_clocks: int
    tier_prepare_clocks: int
    math_tail: int
    setup_latency: int
    lookup_clocks: int
    entry_build: int
    use_hot_lookup_api: bool = False

    @property
    def run_clocks(self):
        return self.run_prepare_clocks + 12 * 3

    @property
    def tier_clocks(self):
        return self.tier_prepare_clocks + 4 * 3


REFERENCE = Rate("reference", 30, 12, 8, 24, 2, 16)
SLOW = Rate("slow", 70, 25, 12, 50, 3, 28)
HOT_API = Rate("hot_api", 30, 12, 8, 24, 2, 16, True)


def read_events(path):
    frames = defaultdict(list)
    with path.open() as file:
        for row in csv.DictReader(file):
            record = Event(
                int(row["cycle"]),
                int(row["frame"]),
                row["event"],
                tuple(int(row[key] or 0, 0) for key in "abcdefg"),
            )
            frames[record.frame].append(record)
    return frames


def read_jsonl(path, key):
    with path.open() as file:
        return {row[key]: row for row in map(json.loads, file)}


def calibrate_columns(frames, demand):
    pending = deque()
    active = None
    services = {}
    calibration = Counter()
    for events in frames.values():
        for event in events:
            if event.event in ("span_go", "column_go"):
                pending.append(event)
            elif event.event == "engine_begin":
                require(active is None and pending, "bad pixel engine dequeue")
                go = pending.popleft()
                require(
                    bool(event.fields[0]) == (go.event == "column_go"),
                    "pixel order differs at dequeue",
                )
                active = (go, event.cycle)
            elif event.event == "engine_end":
                require(active, "orphan engine end")
                go, start = active
                active = None
                if go.event != "column_go":
                    continue
                count = go.fields[1] + 1
                block = demand[start - 1 : event.cycle - 1]
                grants = sum(bool(edge & TP) for edge in block)
                stores = sum((edge & (TP | WRITE)) == TP | WRITE for edge in block)
                require(
                    stores == count and grants - 2 * count in (0, 64),
                    f"unmodeled column traffic at {go.cycle}",
                )
                # Keep the trace's actual request placement and internal
                # clocks. Remove only the observed SRAM denial edges.
                recipe = b"\0" + bytes(
                    int(bool(edge & TP))
                    for edge in block
                    if (edge & (TP | TP_REQUEST)) != TP_REQUEST
                )
                require(
                    len(recipe) == 3 + 2 * count + 2 * (grants - 2 * count),
                    f"unmodeled column service time at {go.cycle}",
                )
                services[go.cycle] = recipe
                calibration.update(
                    columns=1,
                    pixels=count,
                    grants=grants,
                    SRAM_writes=stores,
                    placed_edges=len(recipe),
                    denied=len(block) + 1 - len(recipe),
                    refills=(grants - 2 * count) // 64,
                )
    require(not pending and active is None, "incomplete command service trace")
    return services, calibration


def index_walls(frames, services):
    draws = defaultdict(Draw)
    math = defaultdict(dict)
    go_keys = {}
    scoped_wall = set()
    for events in frames.values():
        for event in events:
            a, b, c, d, e, f, g = event.fields
            tag = event.event
            if tag.startswith("wall_math_"):
                math[(a, b)][tag.removeprefix("wall_math_")] = event.cycle
            elif tag in (
                "wall_get_begin",
                "wall_get_end",
                "wall_draw_begin",
                "wall_draw_end",
                "wall_composite_build",
                "wall_patch_cache",
                "wall_resource",
            ):
                draw = draws[(a, b, c)]
                if tag == "wall_resource":
                    draw.resource = (d, e, f, g)  # texture, lump or zero, base, backing bytes
                elif tag == "wall_patch_cache":
                    draw.patch_cache_miss = e == 0
                elif tag == "wall_get_begin":
                    draw.stages[tag] = event.cycle
                    draw.stages["texture_index"] = (d, e)
                else:
                    draw.stages[tag] = event.cycle
            elif tag == "column_scope" and a == 1:
                scoped_wall.add(event.cycle)
            elif tag == "wall_go":
                go_keys[event.cycle] = (a, b, c)
            elif tag == "column_go" and event.cycle in go_keys:
                draw = draws[go_keys[event.cycle]]
                require(not draw.go, "duplicate wall tier command")
                draw.go = event.cycle
                draw.fields = event.fields[:6]
                draw.service = services[event.cycle]
    require(scoped_wall == go_keys.keys(), "wall scope disagrees with tier GO capture")
    return draws, math, go_keys


def resident_resources(draws, textures):
    # Validate observed backing bases against every effective source;
    # the directory's offsets reconstruct each byte address.
    # A generation that changes addresses is never statically pinned.
    bases = defaultdict(set)
    sizes = defaultdict(set)
    first = {}
    for draw in draws.values():
        if not (draw.go and draw.resource):
            continue
        texture, lump, base, size = draw.resource
        tid, column = draw.stages["texture_index"]
        require(tid == texture, "wall texture resource mismatch")
        directory = textures[texture]
        offset = directory["offsets"][column & directory["mask"]]
        key = ("patch", lump) if lump else ("composite", texture)
        require(base + offset == draw.fields[4], "resident directory pointer differs from GO")
        bases[key].add(base)
        sizes[key].add(size)
        first[key] = min(first.get(key, draw.go), draw.go)
    extents = defaultdict(int)
    per_texture = {}
    for texture, directory in textures.items():
        parts = set()
        for lump, offset in zip(directory["lumps"], directory["offsets"]):
            key = ("patch", lump) if lump > 0 else ("composite", texture)
            extents[key] = max(extents[key], offset + 128)
            parts.add(key)
        per_texture[texture] = parts
    for key, sizes_seen in sizes.items():
        require(len(sizes_seen) == 1, "inconsistent texture backing size")
        extents[key] = max(sizes_seen)
    return first, bases, per_texture, extents


@dataclass(frozen=True)
class Operation:
    start: int
    end: int
    work: bytes = b""
    draw: Draw | None = None
    setup: bytes = b""
    barrier: bool = False


def cpu_work(clocks, grants_per_step=1, spacing=4):
    pattern = bytes([CPU]) * grants_per_step + bytes(spacing - grants_per_step)
    return (pattern * ((clocks + spacing - 1) // spacing))[:clocks]


def setup_edges(rate, resident):
    # Packed clipped bounds and other MMIO fields are captured in local
    # descriptor registers; unpacking is part of the latency budget. Shared
    # reads service the lighting/framebuffer and resident directories.
    reads = 5 if resident else 3
    return (bytes([1]) + bytes(rate.lookup_clocks - 1)) * reads + bytes(rate.setup_latency)


class Planner:
    def __init__(
        self, runs, draws, math, go_keys, textures, rate, method, directory_budget, pin_budget
    ):
        self.runs, self.draws, self.math, self.go_keys, self.textures = (
            runs,
            draws,
            math,
            go_keys,
            textures,
        )
        self.first, self.bases, self.parts, self.extents = resident_resources(draws, textures)
        self.rate, self.method = rate, method
        self.directory_budget, self.pin_budget = directory_budget, pin_budget
        self.ready = set()
        self.pinned = set()
        self.directory_bytes = 0
        self.tangents = False
        self.by_run = defaultdict(list)
        for key, draw in draws.items():
            self.by_run[key[0]].append((key, draw))

    def prepare(self, textures, time):
        if self.method != "resident":
            return b"", Counter()
        additions = textures - self.ready
        resources = set().union(*(self.parts[texture] for texture in additions))
        if any(self.first.get(key, time) >= time or len(self.bases[key]) != 1 for key in resources):
            return b"", Counter()
        words = sum(self.textures[texture]["mask"] + 1 for texture in additions)
        if self.directory_bytes + 4 * words > self.directory_budget:
            return b"", Counter()
        new_pins = resources - self.pinned
        if sum(self.extents[key] for key in self.pinned | new_pins) > self.pin_budget:
            return b"", Counter()
        tangent_words = 0 if self.tangents else TANGENT_WORDS
        if self.rate.use_hot_lookup_api:
            table_clocks = sum(
                (158 if lump > 0 else 59) + 6
                for texture in additions
                for lump in self.textures[texture]["lumps"]
            )
        else:
            table_clocks = words * self.rate.entry_build
        build_clocks = table_clocks + 32 * len(new_pins)
        tangent_clocks = 12 * tangent_words
        self.ready.update(additions)
        self.pinned.update(resources)
        self.directory_bytes += 4 * words
        self.tangents = True
        return (
            cpu_work(build_clocks, 1, 4) + cpu_work(tangent_clocks, 1, 12),
            Counter(
                directory_build_clocks=build_clocks,
                directory_words=words,
                pin_resources=len(new_pins),
                tangent_init_clocks=tangent_clocks,
            ),
        )

    def plan(self, frame_events):
        wall_starts = [e for e in frame_events if e.event == "wall_begin"]
        require(wall_starts, "no wall loop discovered")
        start = wall_starts[0].cycle
        last = max(e.cycle for e in frame_events if e.event == "wall_end")
        stop = next(e.cycle for e in frame_events if e.cycle > last and e.event in WALL_BOUNDARIES)
        ops = []
        costs = Counter()
        replaced = set()
        for event in wall_starts:
            run = event.fields[0]
            metadata = self.runs[run]
            members = self.by_run[run]
            active = [draw for _, draw in members if draw.go]
            textures = {draw.stages["texture_index"][0] for draw in active}
            if not textures:
                continue
            prepare, prep_costs = self.prepare(textures, event.cycle)
            costs.update(prep_costs)
            ops.append(
                Operation(event.cycle, event.cycle, prepare + cpu_work(self.rate.run_clocks))
            )
            costs["run_setup_clocks"] += self.rate.run_clocks
            groups = defaultdict(list)
            for (_, x, _), draw in members:
                groups[x].append(draw)
            for x, group in groups.items():
                emitting = [draw for draw in group if draw.go]
                if not emitting:
                    continue
                chain = self.math.get((run, x), {})
                require(
                    {"begin", "split", "end"} <= chain.keys(), f"missing wall math at {run}/{x}"
                )
                resident = (
                    self.method == "resident"
                    and not metadata["maskedtexture"]
                    and all(
                        draw.go
                        and draw.stages["texture_index"][0] in self.ready
                        and not draw.patch_cache_miss
                        and "wall_composite_build" not in draw.stages
                        for draw in group
                    )
                )
                # For a staged descriptor, retain tangent/texture-column
                # work for R_GetColumn and any maskedtexturecol write.
                cutoff = chain["begin"] if resident else chain["split"]
                tail = 0 if resident else self.rate.math_tail
                ops.append(Operation(cutoff, chain["end"], cpu_work(tail)))
                costs["math_removed"] += chain["end"] - cutoff
                costs["math_retained_tail_clocks"] += tail
                for draw in emitting:
                    stages = draw.stages
                    get_start, get_end = stages["wall_get_begin"], stages["wall_get_end"]
                    draw_start, draw_end = stages["wall_draw_begin"], stages["wall_draw_end"]
                    require(
                        get_start < get_end <= draw_start < draw.go < draw_end, "bad wall draws"
                    )
                    if resident:
                        ops.append(Operation(get_start, get_end))
                        costs["lookup_removed"] += get_end - get_start
                        costs["resident_columns"] += 1
                    else:
                        costs["staged_columns"] += 1
                    ops.append(
                        Operation(
                            draw_start,
                            draw_end,
                            cpu_work(self.rate.tier_clocks),
                            draw,
                            setup_edges(self.rate, resident),
                        )
                    )
                    costs["draw_removed"] += draw_end - draw_start
                    costs["tier_submit_clocks"] += self.rate.tier_clocks
                    replaced.add(draw.go)
        for event in frame_events:
            if not start <= event.cycle < stop:
                continue
            if event.event in BARRIERS:
                ops.append(Operation(event.cycle, event.cycle, barrier=True))
            elif event.event == "column_go" and event.cycle not in replaced:
                key = self.go_keys.get(event.cycle)
                require(key, f"non-wall GO inside wall pass at {event.cycle}")
                ops.append(Operation(event.cycle, event.cycle, draw=self.draws[key]))
            elif event.event == "span_go":
                raise ValueError("wall pass extends into regular span draws")
        # An allocation during an original texture lookup must be retained.
        for operation in ops:
            if operation.barrier:
                require(
                    not any(other.start < operation.start < other.end for other in ops),
                    f"replacement crosses dependency barrier at {operation.start}",
                )
        ops.sort(key=lambda operation: (operation.start, operation.end))
        return start, stop, ops, costs


class Engine:
    def __init__(self):
        self.setup_queue = deque()
        self.pixel_queue = deque()
        self.setup = b""
        self.pixel = b""
        self.setup_offset = self.pixel_offset = 0
        self.setup_draw = None
        self.counts = Counter()
        self.issued = []

    def busy(self):
        return bool(self.setup_queue or self.pixel_queue or self.setup_draw or self.pixel)

    def step(self, edge):
        if not self.pixel and self.pixel_queue:
            draw = self.pixel_queue.popleft()
            self.pixel = draw.service
            self.pixel_offset = 0
            self.issued.append(draw.fields)
        if self.setup_draw is None and self.setup_queue:
            self.setup_draw, self.setup = self.setup_queue.popleft()
            self.setup_offset = 0
        self.counts["wall_clocks"] += 1
        self.counts["total_busy"] += int(self.busy())
        cpu = bool(edge & CPU)
        pixel_request = bool(self.pixel and self.pixel[self.pixel_offset])
        pixel_grant = pixel_request and not cpu
        if self.pixel:
            self.counts["pixel_busy"] += 1
            if pixel_request and cpu:
                self.counts["pixel_denied_by_cpu"] += 1
            else:
                self.pixel_offset += 1
                if self.pixel_offset == len(self.pixel):
                    self.pixel = b""
        if self.setup_draw:
            requesting = bool(self.setup_offset < len(self.setup) and self.setup[self.setup_offset])
            if requesting and (cpu or pixel_grant):
                self.counts["setup_sram_wait"] += 1
            elif self.setup_offset < len(self.setup):
                self.setup_offset += 1
            if self.setup_offset == len(self.setup):
                if len(self.pixel_queue) < FIFO_DEPTH:
                    self.pixel_queue.append(self.setup_draw)
                    self.setup_draw = None
                else:
                    self.counts["pixel_fifo_wait"] += 1

    def work(self, edges):
        size = len(edges)
        for index, edge in enumerate(edges):
            if not self.busy():
                self.counts["wall_clocks"] += size - index
                break
            self.counts["cpu_overlap"] += 1
            self.step(edge)

    def fence(self):
        while self.busy():
            self.counts["fence_wait"] += 1
            self.step(0)

    def submit(self, draw, setup):
        while len(self.setup_queue) >= FIFO_DEPTH:
            self.counts["submit_wait"] += 1
            self.step(0)
        self.setup_queue.append((draw, setup))


def model_frame(events, planner, demand, serial):
    start, stop, operations, costs = planner.plan(events)
    engine = Engine()
    cursor = start
    for operation in operations:
        require(
            cursor <= operation.start <= operation.end <= stop,
            "overlapping wall replacement intervals",
        )
        engine.work(demand[cursor - 1 : operation.start - 1])
        if operation.barrier:
            engine.fence()
        engine.work(operation.work)
        if operation.draw:
            engine.submit(operation.draw, operation.setup)
            if serial and operation.setup:
                engine.fence()
        cursor = operation.end
    engine.work(demand[cursor - 1 : stop - 1])
    before_handoff = engine.counts["fence_wait"]
    engine.fence()
    costs["wall_handoff_drain_clocks"] = engine.counts["fence_wait"] - before_handoff
    expected = [
        event.fields[:6]
        for event in events
        if event.event == "column_go" and start <= event.cycle < stop
    ]
    require(engine.issued == expected, "candidate wall pixel command order differs")
    original = demand[start - 1 : stop - 1]
    require(
        not original[0] & BUSY and not demand[stop - 1] & BUSY,
        "wall window crossed active baseline TP0",
    )
    costs.update(engine.counts)
    costs.update(
        baseline_wall_clocks=stop - start,
        baseline_wall_busy=count_flags(original, BUSY),
        wall_commands=len(expected),
        wall_pixels=sum(fields[1] + 1 for fields in expected),
    )
    return costs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("intervals", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--directory-kib", type=int, default=16)
    parser.add_argument("--pinned-kib", type=int, default=64)
    parser.add_argument(
        "--scenario",
        action="append",
        choices=("tier", "resident", "resident_serial", "resident_slow", "resident_hot_api"),
    )
    args = parser.parse_args()
    if min(args.directory_kib, args.pinned_kib) < 0:
        parser.error("directory and backing budgets must be nonnegative")
    frames = read_events(args.capture / "events.csv")
    demand = (args.capture / "demand.bin").read_bytes()
    frame_markers, planes, _ = load_trace(args.capture / "events.csv")
    baseline = check_baseline(args.intervals, demand, frame_markers)
    gate1 = replay(
        next(rate for rate in RATES if rate.name == "reference"),
        baseline,
        demand,
        frame_markers,
        planes,
    )
    services, calibration = calibrate_columns(frames, demand)
    draws, math, gos = index_walls(frames, services)
    runs = read_jsonl(args.capture / "walls.jsonl", "id")
    textures = read_jsonl(args.capture / "wall_textures.jsonl", "texture")
    summary = {"column_calibration": dict(calibration), "scenarios": {}}
    rows = []
    specs = {
        "tier": ("tier", REFERENCE, False),
        "resident": ("resident", REFERENCE, False),
        "resident_serial": ("resident", REFERENCE, True),
        "resident_slow": ("resident", SLOW, False),
        "resident_hot_api": ("resident", HOT_API, False),
    }
    for scenario in args.scenario or specs:
        method, rate, serial = specs[scenario]
        print(f"Replaying {scenario}", flush=True)
        planner = Planner(
            runs,
            draws,
            math,
            gos,
            textures,
            rate,
            method,
            args.directory_kib * 1024,
            args.pinned_kib * 1024,
        )
        data = []
        for frame in range(1, 41):
            values = model_frame(frames[frame], planner, demand, serial)
            if frame == 1:
                warmup = dict(values)
                continue
            previous = baseline[frame]
            span = gate1[frame - 2]
            change = values["wall_clocks"] - values["baseline_wall_clocks"]
            column_pixel_change = values["pixel_busy"] - values["baseline_wall_busy"]
            column_total_change = values["total_busy"] - values["baseline_wall_busy"]
            values.update(
                baseline_clocks=previous["cpu_clocks"],
                baseline_busy=previous["engine_busy_clocks"],
                gate1_clocks=span["modeled_clocks"],
                wall_only_clocks=previous["cpu_clocks"] + change,
                mixed_clocks=span["modeled_clocks"] + change,
                wall_only_pixel_busy=previous["engine_busy_clocks"] + column_pixel_change,
                wall_only_total_busy=previous["engine_busy_clocks"] + column_total_change,
                mixed_pixel_busy=span["modeled_pixel_busy"] + column_pixel_change,
                mixed_total_busy=span["modeled_tp_total_busy"] + column_total_change,
            )
            data.append({"frame": frame, **values})
        rows.extend({"scenario": scenario, **row} for row in data)
        counters = sorted(set().union(*(row.keys() for row in data)) - {"frame"})
        means = {key: mean(row.get(key, 0) for row in data) for key in counters}
        for category in ("wall_only", "mixed"):
            means[f"{category}_reduction"] = 100 * (
                1 - means[f"{category}_clocks"] / means["baseline_clocks"]
            )
            for kind in ("pixel", "total"):
                means[f"{category}_{kind}_percent"] = (
                    100 * means[f"{category}_{kind}_busy"] / means[f"{category}_clocks"]
                )
        summary["scenarios"][scenario] = {
            "means": means,
            "frame1": warmup,
            "rate": vars(rate),
            "directory_bytes": planner.directory_bytes,
            "resident_textures": sorted(planner.ready),
            "pinned_resources": len(planner.pinned),
            "pinned_extent_bytes": sum(planner.extents[key] for key in planner.pinned),
            "wall_handoff_frames_with_no_wait": sum(
                row["wall_handoff_drain_clocks"] == 0 for row in data
            ),
            "wall_handoff_max_drain_clocks": max(row["wall_handoff_drain_clocks"] for row in data),
        }
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "wall_timing.json").write_text(json.dumps(summary, indent=2) + "\n")
    with (args.output / "wall_timing.csv").open("w") as file:
        writer = csv.DictWriter(file, sorted(set().union(*(row.keys() for row in rows))))
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    main()
