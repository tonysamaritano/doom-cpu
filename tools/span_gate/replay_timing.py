#!/usr/bin/env python3
"""Replay only the regular-plane setup interval of the shipping TP0 trace."""

from __future__ import annotations
import argparse
from collections import defaultdict, deque
import csv
from dataclasses import dataclass, field
import json
from pathlib import Path
from statistics import mean

CPU, DMA_REQUEST, TP, DMA_GRANT, WRITE, BUSY, ACTIVE_SPAN = 1, 2, 4, 8, 16, 32, 64
SINE_TABLE_WORDS = 5 * 8192 // 4
SINE_COPY_CLOCKS_PER_WORD = 12
ROW_CACHE_CLEAR_CLOCKS = 200
# The shipping RTL trace gives three fixed edges per uncontended cache-hit
# span, including dequeue. The remaining service is SRAM grants and refill
# responses. See calibrate_service.py for the observed partition.
PIXEL_FIXED_CLOCKS = 3


@dataclass
class Span:
    y: int
    x1: int
    x2: int
    begin: int
    draw: int = 0
    end: int = 0
    command: tuple = ()


@dataclass
class Plane:
    frame: int
    identity: int
    begin: int
    ready: int = 0
    release: int = 0
    end: int = 0
    height: int | None = None
    columns: dict = field(default_factory=dict)
    bounds: dict = field(default_factory=dict)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def load_trace(path):
    frames = {}
    planes = defaultdict(list)
    plane = span = column = None
    columns_go = 0
    with path.open() as file:
        for row in csv.DictReader(file):
            cycle, frame = int(row["cycle"]), int(row["frame"])
            event = row["event"]
            args = tuple(int(row[k] or 0, 0) for k in "abcdefg")
            if event == "frame":
                frames[frame] = cycle
            elif event == "normal_begin":
                require(plane is None, "nested plane")
                plane = Plane(frame, args[0], cycle)
            elif event == "normal_ready":
                require(plane and plane.identity == args[0], "orphan ready")
                plane.ready = cycle
                if row["b"]:
                    plane.height = args[1]
            elif event == "make_begin":
                require(plane, "make outside regular plane")
                column = args[0]
                require(column not in plane.columns, "duplicate column")
                plane.columns[column] = []
                plane.bounds[column] = args[1:5]
            elif event == "map_begin":
                require(plane and column is not None and span is None, "orphan map")
                span = Span(*args[:3], cycle)
            elif event == "map_draw":
                require(span and not span.draw, "orphan map draw")
                span.draw = cycle
            elif event == "span_go":
                require(span and span.draw and not span.command, "orphan span GO")
                span.command = args[:6]
            elif event == "column_go":
                require(not plane or not plane.ready or plane.release, "column in replacement")
                columns_go += 1
            elif event == "map_end":
                require(span and span.command and span.draw, "incomplete map")
                span.end = cycle
                require(span.x2 + 1 == column, "span does not close in this column")
                require(span.command[1] == span.x2 - span.x1, "span GO count mismatch")
                plane.columns[column].append(span)
                span = None
            elif event == "normal_release":
                require(plane and plane.identity == args[0] and span is None, "orphan release")
                plane.release = cycle
                column = None
            elif event == "normal_end":
                require(plane and plane.identity == args[0], "orphan end")
                plane.end = cycle
                require(
                    plane.begin <= plane.ready < plane.release <= plane.end, "bad plane interval"
                )
                require(
                    list(plane.columns) == list(range(min(plane.columns), max(plane.columns) + 1)),
                    "non-contiguous MakeSpans trace",
                )
                planes[plane.frame].append(plane)
                plane = None
    require(not plane and not span, "truncated trace")
    require(all(frame in frames for frame in range(1, 41)), "expected 40 frame markers")
    return frames, planes, columns_go


def count_flags(demand, flag):
    return sum(demand.translate(bytes(int(bool(edge & flag)) for edge in range(256))))


def check_baseline(receipt, demand, frames):
    with receipt.open() as file:
        rows = {
            int(row["frame"]): {k: int(v) for k, v in row.items()} for row in csv.DictReader(file)
        }
    for frame in range(2, 41):
        # demand[0] is edge 1, so this covers (previous marker, current marker].
        data = demand[frames[frame - 1] : frames[frame]]
        row = rows[frame]
        require(len(data) == row["cpu_clocks"], f"frame {frame} clocks differ from receipt")
        for flag, name in (
            (CPU, "cpu_sram_grants"),
            (TP, "tp0_sram_grants"),
            (DMA_GRANT, "dma_sram_grants"),
            (BUSY, "engine_busy_clocks"),
        ):
            require(
                count_flags(data, flag) == row[name], f"frame {frame} {name} differs from receipt"
            )
        require(not count_flags(data, DMA_REQUEST), f"frame {frame} has unmodeled DMA demand")
        require(
            all((edge & (CPU | TP | DMA_GRANT)) in (0, CPU, TP, DMA_GRANT) for edge in data),
            f"frame {frame} violates exclusive SRAM grants",
        )
    return rows


@dataclass(frozen=True)
class Rates:
    name: str
    descriptor_words: int
    descriptor_word_cycles: int
    descriptor_prepare: int
    poll_cycles: int
    scan_compute: int
    setup_hit_compute: int
    setup_miss_compute: int
    setup_sram_divisor: int
    pixel_extra: int = 0


RATES = (
    Rates("fast", 12, 2, 28, 8, 1, 5, 9, 1),
    Rates("reference", 12, 3, 40, 12, 3, 9, 15, 1),
    Rates("slow", 12, 5, 72, 16, 6, 20, 35, 2, 2),
    Rates("very_slow", 12, 6, 100, 20, 12, 40, 70, 2, 4),
)


def column_transitions(bounds):
    top, bottom, next_top, next_bottom = bounds
    closing = []
    opening = []
    while top < next_top and top <= bottom:
        closing.append(top)
        top += 1
    while bottom > next_bottom and bottom >= top:
        closing.append(bottom)
        bottom -= 1
    while next_top < top and next_top <= next_bottom:
        opening.append(next_top)
        next_top += 1
    while next_bottom > bottom and next_bottom >= next_top:
        opening.append(next_bottom)
        next_bottom -= 1
    return closing, opening


def setup_tasks(plane, local_rows, rate, counters):
    # Each task is (uses shared SRAM, cycles, completed span or None).
    # Current and previous top/bottom are folded once per x. Carry the pair
    # into the next column. The initial sentinel top requires no SRAM access.
    starts = {}
    for x, column in plane.columns.items():
        closing, opening = column_transitions(plane.bounds[x])
        require(closing == [span.y for span in column], "bounds close a different row order")
        for span in column:
            require(starts.pop(span.y) == span.x1, "bounds give a different span start")
        counters["bounds_grants"] += 2
        yield True, 1, None
        yield False, rate.setup_sram_divisor - 1, None
        yield True, 1, None
        yield False, rate.setup_sram_divisor - 1 + rate.scan_compute, None
        for span in column:
            hit = plane.height is not None and local_rows.get(span.y, 0) == plane.height
            local_rows[span.y] = plane.height
            counters["row_hits" if hit else "row_misses"] += 1
            # yslope on miss, distscale, xtoviewangle, sine, cosine, light.
            # Charge the light lookup even if the fixed-colormap pointer wins.
            reads = 5 if hit else 6
            counters["table_grants"] += reads
            for _ in range(reads):
                yield True, 1, None
                yield False, rate.setup_sram_divisor - 1, None
            compute = rate.setup_hit_compute if hit else rate.setup_miss_compute
            yield False, compute, span.command
        for y in opening:
            require(y not in starts, "bounds reopened live row")
            starts[y] = x
        if opening:
            counters["row_open_clocks"] += len(opening)
            yield False, len(opening), None
    require(not starts, "unclosed rows at plane end")


def pixel_cost(command, cache, rate):
    dest, count, _, _, source, cmap = command
    require(
        dest + count < source or dest >= source + 4096,
        "aliased flat; model needs ordered byte path",
    )
    miss = cmap not in cache
    if not miss:
        cache.remove(cmap)
    cache.append(cmap)
    if len(cache) > 2:
        cache.pop(0)
    # Each flat texel is read. The combiner writes all covered aligned words.
    reads = count + 1
    stores = (dest % 4 + count) // 4 + 1
    return reads + stores, miss


def simulate_plane(plane, rate, local_rows, entry_drain, cpu_request=None):
    counters = defaultdict(int)
    descriptor = rate.descriptor_prepare + rate.descriptor_words * rate.descriptor_word_cycles
    counters["entry_drain"] = entry_drain
    counters["descriptor_clocks"] = descriptor
    counters["poll_overhead"] = rate.poll_cycles * 2
    # Conservative cold cache for each plane. Within one plane the TP0 model
    # uses the shipping two-way LRU, including 64 request+response pairs on a miss.
    cache = []
    fifo = deque()
    tasks = iter(setup_tasks(plane, local_rows, rate, counters))
    task = next(tasks, None)
    blocked_command = None
    pixel_edges = iter(())
    pixel = None
    issued = []
    while task or fifo or pixel is not None or blocked_command:
        if pixel is None and fifo:
            command = fifo.popleft()
            issued.append(command)
            grants, miss = pixel_cost(command, cache, rate)
            counters["pixel_grants"] += grants
            counters["refill_grants"] += 64 * miss
            # This service model represents fill/drain edges and serialized
            # refill reads. Texture/store beats are bandwidth-equivalent.
            refill = [True, False] * 64 if miss else []
            pixel_edges = iter(
                [False] * (PIXEL_FIXED_CLOCKS + rate.pixel_extra) + refill + [True] * grants
            )
            pixel = next(pixel_edges)
        counters["modeled_plane_clocks"] += 1
        counters["pixel_busy"] += int(pixel is not None or bool(fifo))
        # The fenced path polls via MMIO. The batched path may run retained
        # CPU work here and gets first priority on the single SRAM port.
        cpu_uses_sram = cpu_request is not None and cpu_request()
        pixel_uses_sram = pixel is True and not cpu_uses_sram
        counters["pixel_cpu_stall"] += int(pixel is True and cpu_uses_sram)
        if pixel is not None and (not pixel or pixel_uses_sram):
            pixel = next(pixel_edges, None)

        # The existing pixel LSU wins an internal tie. CPU and DMA would
        # win all external ties. Setup ALU work can overlap any pixel edge.
        if task or blocked_command:
            counters["setup_busy"] += 1
        if blocked_command:
            if len(fifo) < 8:
                fifo.append(blocked_command)
                blocked_command = None
                task = next(tasks, None)
            else:
                counters["fifo_stall"] += 1
        elif task:
            uses_sram, clocks, command = task
            if uses_sram and (cpu_uses_sram or pixel_uses_sram):
                counters["setup_port_stall"] += 1
            else:
                counters["setup_sram_clocks" if uses_sram else "setup_compute_clocks"] += int(
                    clocks > 0
                )
                if clocks > 1:
                    task = uses_sram, clocks - 1, command
                elif command and len(fifo) == 8:
                    blocked_command = command
                else:
                    if command:
                        fifo.append(command)
                    task = next(tasks, None)
                    while task and task[1] == 0:
                        require(task[2] is None, "zero-cycle command setup")
                        task = next(tasks, None)
    expected = [span.command for column in plane.columns.values() for span in column]
    require(issued == expected, "pixel engine command order differs from trace")
    counters["issued_commands"] = len(issued)
    counters["issued_pixels"] = sum(command[1] + 1 for command in issued)
    counters["replacement"] = (
        counters["modeled_plane_clocks"] + entry_drain + descriptor + counters["poll_overhead"]
    )
    return counters


def replay(rate, baseline, demand, frames, planes):
    output = []
    for frame in range(2, 41):
        totals = defaultdict(int)
        local_rows = {}
        captured = demand[frames[frame - 1] : frames[frame]]
        all_active_spans = count_flags(captured, ACTIVE_SPAN)
        require(all_active_spans, f"frame {frame} lacks active-span demand bit")
        for plane in planes[frame]:
            old = demand[plane.ready - 1 : plane.release - 1]
            drain = 0
            for edge in old:
                if not (edge & BUSY) or edge & ACTIVE_SPAN:
                    break
                drain += 1
            counters = simulate_plane(plane, rate, local_rows, drain)
            totals["planes"] += 1
            totals["columns_scanned"] += len(plane.columns)
            totals["spans"] += sum(map(len, plane.columns.values()))
            totals["pixels"] += sum(s.x2 - s.x1 + 1 for col in plane.columns.values() for s in col)
            totals["removed"] += len(old)
            totals["removed_busy"] += count_flags(old, BUSY)
            totals["removed_active_spans"] += count_flags(old, ACTIVE_SPAN)
            totals["removed_cpu_sram_grants"] += count_flags(old, CPU)
            totals["removed_tp0_sram_grants"] += count_flags(old, TP)
            totals["retained_wad_and_bookkeeping_clocks"] += (
                plane.ready - plane.begin + plane.end - plane.release
            )
            for key, value in counters.items():
                totals[key] += value
        totals["retained_interval_span_tail"] = all_active_spans - totals["removed_active_spans"]
        totals["replacement"] += ROW_CACHE_CLEAR_CLOCKS
        original = baseline[frame]["cpu_clocks"]
        original_busy = baseline[frame]["engine_busy_clocks"]
        clocks = original - totals["removed"] + totals["replacement"]
        retained = (
            original_busy
            - totals["removed_busy"]
            + totals["entry_drain"]
            - totals["retained_interval_span_tail"]
        )
        pixel = retained + totals["pixel_busy"]
        # Setup mode is asserted throughout the internal plane execution,
        # including any tail pixel drain after setup has issued the final span.
        combined = retained + totals["modeled_plane_clocks"] + ROW_CACHE_CLEAR_CLOCKS
        output.append(
            {
                "scenario": rate.name,
                "frame": frame,
                "baseline_clocks": original,
                "baseline_busy": original_busy,
                "modeled_clocks": clocks,
                "modeled_pixel_busy": pixel,
                "modeled_tp_total_busy": combined,
                **totals,
            }
        )
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("events", type=Path)
    parser.add_argument("demand", type=Path)
    parser.add_argument("intervals", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    frames, planes, columns = load_trace(args.events)
    demand = args.demand.read_bytes()
    baseline = check_baseline(args.intervals, demand, frames)
    args.output.mkdir(parents=True, exist_ok=True)
    summary = {
        "verified_frames": 39,
        "captured_column_go": columns,
        "startup_sine_copy_bytes": SINE_TABLE_WORDS * 4,
        "startup_sine_copy_clocks": SINE_TABLE_WORDS * SINE_COPY_CLOCKS_PER_WORD,
        "local_row_cache_clear_clocks_per_frame": ROW_CACHE_CLEAR_CLOCKS,
        "pixel_fixed_clocks_per_span": PIXEL_FIXED_CLOCKS,
        "scenarios": {},
    }
    all_rows = []
    for rate in RATES:
        data = replay(rate, baseline, demand, frames, planes)
        all_rows.extend(data)
        fixed = {
            key: mean(row[key] for row in data)
            for key in (
                "baseline_clocks",
                "baseline_busy",
                "modeled_clocks",
                "modeled_pixel_busy",
                "modeled_tp_total_busy",
            )
        }
        fixed["reduction_percent"] = 100 * (1 - fixed["modeled_clocks"] / fixed["baseline_clocks"])
        fixed["baseline_busy_percent"] = 100 * fixed["baseline_busy"] / fixed["baseline_clocks"]
        fixed["pixel_busy_percent"] = 100 * fixed["modeled_pixel_busy"] / fixed["modeled_clocks"]
        fixed["tp_total_busy_percent"] = (
            100 * fixed["modeled_tp_total_busy"] / fixed["modeled_clocks"]
        )
        summary["scenarios"][rate.name] = {
            **fixed,
            "rates": vars(rate),
            "mean_counters": {
                key: mean(row.get(key, 0) for row in data)
                for key in sorted(
                    set().union(*(row.keys() for row in data))
                    - fixed.keys()
                    - {"scenario", "frame"}
                )
            },
        }
    with (args.output / "timing.csv").open("w") as file:
        columns = list(all_rows[0]) + sorted(
            set().union(*(row.keys() for row in all_rows)) - all_rows[0].keys()
        )
        writer = csv.DictWriter(file, columns)
        writer.writeheader()
        writer.writerows(all_rows)
    print(json.dumps(summary, indent=2))
    (args.output / "timing.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    main()
