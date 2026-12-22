#!/usr/bin/env python3
"""Compare a forced final-plane drain with ordered sprite submissions."""

import argparse
from collections import Counter, deque
import csv
import json
from pathlib import Path
from statistics import mean
import struct

from replay_overlap import PIN_CLOCKS, UNPIN_CLOCKS
from replay_timing import BUSY, CPU, RATES, load_trace, require, simulate_plane
from replay_wall import calibrate_columns, read_events

FIFO_DEPTH = 8
STAGING_CLOCKS = 1


class SpritePass:
    """Replay retained CPU work and the observed ordered column services."""

    def __init__(self, events, services, demand, start, stop):
        self.edges = demand[start - 1 : stop - 1]
        self.go = {
            event.cycle - start: event
            for event in events
            if event.event == "column_go" and start <= event.cycle < stop
        }
        self.services = services
        self.offset = 0
        self.queue = deque()
        self.pixel = iter(())
        self.request = None
        self.issued = []
        self.counters = Counter()
        self.staging_wait = 0

    def step(self, plane_active):
        has_cpu_work = self.offset < len(self.edges)
        current = self.go.get(self.offset)
        accept = None
        cpu = False
        if self.staging_wait:
            self.staging_wait -= 1
            self.counters["staging_clocks"] += 1
        elif not has_cpu_work:
            self.counters["fence_wait"] += 1
        elif current and len(self.queue) == FIFO_DEPTH:
            self.counters["full_stall"] += 1
        else:
            cpu = bool(self.edges[self.offset] & CPU)
            self.counters["cpu_grants"] += cpu
            self.offset += 1
            accept = current

        # New commands cannot start on their enqueue edge. Preserve original
        # painter order even if CPU reaches the column FIFO during plane setup.
        if not plane_active:
            if self.request is None and self.queue:
                draw = self.queue.popleft()
                self.issued.append(draw.fields[:6])
                self.pixel = iter(self.services[draw.cycle])
                self.request = next(self.pixel)
            if self.request is not None:
                self.counters["column_pixel_busy"] += 1
                if not self.request or not cpu:
                    self.counters["column_grants"] += self.request
                    self.request = next(self.pixel, None)
        elif self.queue:
            self.counters["staged_queue_wait_clocks"] += 1

        if accept is not None:
            self.queue.append(accept)
            if plane_active:
                self.staging_wait = STAGING_CLOCKS
                self.counters["staged_columns"] += 1
        self.counters["wall_clocks"] += 1
        return cpu

    def advance_during_plane(self):
        return self.step(True)

    def finish(self):
        while (
            self.offset < len(self.edges)
            or self.queue
            or self.request is not None
            or self.staging_wait
        ):
            self.step(False)
        expected = [event.fields[:6] for event in self.go.values()]
        require(self.issued == expected, "sprite column order or fields changed")
        require(
            self.counters["cpu_grants"] == sum(bool(edge & CPU) for edge in self.edges),
            "retained CPU SRAM request count changed",
        )
        expected_grants = sum(sum(self.services[event.cycle]) for event in self.go.values())
        require(
            self.counters["column_grants"] == expected_grants,
            "sprite column SRAM request count changed",
        )
        return self.counters


def row_history(planes):
    covered = {}
    for plane in planes[:-1]:
        for column in plane.columns.values():
            for span in column:
                covered[span.y] = plane.height
    return covered


def index_handoffs(events, final):
    # First status read after the last plane. The entry markers below
    # verify that the CPU reached the fence before any other dependency.
    fence = next(
        event.cycle
        for event in events
        if event.event == "status_read" and event.cycle > final.release
    )
    require(
        not any(
            event.event in ("zone_alloc", "zone_free", "sky_begin")
            and final.release <= event.cycle < fence
            for event in events
        ),
        "unexpected lifetime/ordering barrier before sprite fence",
    )
    sprite = [
        event.cycle
        for event in events
        if event.event == "column_go" and final.end <= event.cycle < fence
    ]
    scopes = {event.cycle: event.fields[0] for event in events if event.event == "column_scope"}
    require(
        sprite and all(scopes[edge] == 4 for edge in sprite),
        "expected only sprite/weapon GO in retained region",
    )
    return fence, sprite


def verify_captured_fences(events, planes):
    dependencies = {
        "lifetime_alloc_entry",
        "lifetime_free_entry",
        "cpu_framebuffer_begin",
        "texel_fence_begin",
    }
    for frame in range(2, 41):
        plane = planes[frame][-1]
        fence, _ = index_handoffs(events[frame], plane)
        entries = [
            event.event
            for event in events[frame]
            if plane.release <= event.cycle < fence and event.event in dependencies
        ]
        require(
            entries == ["texel_fence_begin"],
            f"Frame {frame} is missing the final fence entry or has an earlier dependency",
        )
    return 39


def verify_retired_fences(events, planes, profile):
    names = {
        "R_DrawFuzzColumn",
        "R_DrawFuzzColumnLow",
        "R_DrawTranslatedColumn",
        "R_DrawTranslatedColumnLow",
        "R_DrawColumnLow",
        "R_DrawSpanLow",
        "R_VideoErase",
        "R_DrawViewBorder",
        "Z_Malloc",
        "Z_Free",
        "tp_fence",
    }
    pcs = {
        int(pc): name
        for pc, _, _, name in (
            row.split() for row in (profile / "pc-map.tsv").read_text().splitlines()
        )
        if name in names
    }
    require(set(pcs.values()) == names, "incomplete dependency PC map")
    markers = {
        frame: next(event.cycle for event in entries if event.event == "frame")
        for frame, entries in events.items()
    }
    with (profile / "retire.bin").open("rb") as trace:
        for frame in range(2, 41):
            plane = planes[frame][-1]
            edge = markers[frame - 1]
            fence, _ = index_handoffs(events[frame], plane)
            (count,) = struct.unpack("<I", trace.read(4))
            checks = set()
            for (entry,) in struct.iter_unpack("<I", trace.read(count * 4)):
                edge += entry >> 17
                if plane.release <= edge < fence:
                    symbol = pcs.get((entry & 0x1FFFF) * 4)
                    if symbol is not None:
                        checks.add(symbol)
            require(
                edge == markers[frame] and checks == {"tp_fence"},
                f"Frame {frame} retirement trace misaligned or has an earlier dependency",
            )
        require(not trace.read(1), "extra retirement records")


def measure_wall_handoff(events, demand, first_plane):
    last_end = max(event.cycle for event in events if event.event == "wall_end")
    last_go = max(event.cycle for event in events if event.event == "wall_go")
    require(last_go <= last_end < first_plane.ready, "wall window does not precede planes")
    wall_done = next(
        edge for edge in range(last_go + 1, first_plane.ready + 1) if not demand[edge - 1] & BUSY
    )
    require(
        not any(edge & BUSY for edge in demand[wall_done - 1 : first_plane.ready]),
        "earlier wall idle edge is followed by another command before first plane",
    )
    return {
        "wall_end_to_plane_ready": first_plane.ready - last_end,
        "wall_go_to_idle": wall_done - last_go,
        "wall_tail_after_end": max(0, wall_done - last_end),
        "wall_idle_before_plane_ready": first_plane.ready - wall_done,
    }


def compare(events, planes, services, demand, rate):
    final = planes[-1]
    fence, sprites = index_handoffs(events, final)
    history = row_history(planes)

    serial_cpu = SpritePass(events, services, demand, final.release, fence)
    serial_plane = simulate_plane(final, rate, history.copy(), 0)
    serial = serial_cpu.finish()
    serial_total = serial_plane["modeled_plane_clocks"] + serial["wall_clocks"]

    # Keep the flat PU_STATIC through the handoff. Move the existing release
    # after the fence and charge the pin/unpin bookkeeping separately.
    ordered_cpu = SpritePass(events, services, demand, final.end, fence)
    ordered_plane = simulate_plane(
        final, rate, history.copy(), 0, cpu_request=ordered_cpu.advance_during_plane
    )
    ordered = ordered_cpu.finish()
    ordered_total = ordered["wall_clocks"] + final.end - final.release + PIN_CLOCKS + UNPIN_CLOCKS
    require(
        serial_plane["issued_commands"] == ordered_plane["issued_commands"],
        "plane command count differed across schedules",
    )
    require(
        serial_plane["pixel_grants"] == ordered_plane["pixel_grants"]
        and serial_plane["refill_grants"] == ordered_plane["refill_grants"],
        "plane SRAM request count differed across schedules",
    )
    release_cpu_grants = sum(bool(edge & CPU) for edge in demand[final.release - 1 : final.end - 1])
    require(
        serial["cpu_grants"] == ordered["cpu_grants"] + release_cpu_grants,
        "deferring release changed retained CPU demand",
    )
    stock_sprite_busy = sum(bool(edge & BUSY) for edge in demand[sprites[0] - 1 : fence - 1])
    return {
        **measure_wall_handoff(events, demand, planes[0]),
        "serial_handoff_clocks": serial_total,
        "ordered_handoff_clocks": ordered_total,
        "handoff_saving": serial_total - ordered_total,
        "sprite_go": len(sprites),
        "staged_sprite_go": ordered["staged_columns"],
        "ordered_stage_clocks": ordered["staging_clocks"],
        "ordered_staged_queue_wait_clocks": ordered["staged_queue_wait_clocks"],
        "serial_full_stall": serial["full_stall"],
        "ordered_full_stall": ordered["full_stall"],
        "serial_fence_wait": serial["fence_wait"],
        "ordered_fence_wait": ordered["fence_wait"],
        "plane_span_go": ordered_plane["issued_commands"],
        "serial_plane_clocks": serial_plane["modeled_plane_clocks"],
        "ordered_plane_clocks": ordered_plane["modeled_plane_clocks"],
        "plane_pixel_denied_by_cpu": ordered_plane["pixel_cpu_stall"],
        "plane_setup_denied_by_sram_priority": ordered_plane["setup_port_stall"],
        "sprite_col_sram_grants": ordered["column_grants"],
        "stock_sprite_busy": stock_sprite_busy,
        "serial_sprite_pixel_busy": serial["column_pixel_busy"],
        "ordered_sprite_pixel_busy": ordered["column_pixel_busy"],
        "serial_plane_pixel_busy": serial_plane["pixel_busy"],
        "ordered_plane_pixel_busy": ordered_plane["pixel_busy"],
        "release_to_first_sprite": sprites[0] - final.release,
        "release_to_fence_request": fence - final.release,
        "deferred_release_clocks": final.end - final.release,
        "pin_unpin_clocks": PIN_CLOCKS + UNPIN_CLOCKS,
    }


def integrate(rows, timing):
    with timing.open(newline="") as file:
        resident = {
            int(row["frame"]): row for row in csv.DictReader(file) if row["scenario"] == "resident"
        }
    combined = []
    for row in rows:
        if row["rate"] != "reference":
            continue
        wall = resident[row["frame"]]
        # Replace the captured sprite busy window with the calibrated replay
        # in both cases. The existing mixed model already replaces the final
        # plane wholesale, so only its predicted busy delta is applied here.
        # Column work starts after the final plane, giving disjoint intervals.
        clocks = int(wall["mixed_clocks"])
        original_sprite = row["stock_sprite_busy"]
        forced_pixel = (
            int(wall["mixed_pixel_busy"]) - original_sprite + row["serial_sprite_pixel_busy"]
        )
        forced_total = (
            int(wall["mixed_total_busy"]) - original_sprite + row["serial_sprite_pixel_busy"]
        )
        column_delta = row["ordered_sprite_pixel_busy"] - row["serial_sprite_pixel_busy"]
        ordered_pixel = (
            forced_pixel
            + column_delta
            + row["ordered_plane_pixel_busy"]
            - row["serial_plane_pixel_busy"]
        )
        ordered_total = (
            forced_total + column_delta + row["ordered_plane_clocks"] - row["serial_plane_clocks"]
        )
        combined.append(
            {
                "frame": row["frame"],
                "baseline_clocks": int(wall["baseline_clocks"]),
                "forced_clocks": clocks,
                "forced_pixel_busy": forced_pixel,
                "forced_tp_total_busy": forced_total,
                "ordered_clocks": clocks - row["handoff_saving"],
                "ordered_pixel_busy": ordered_pixel,
                "ordered_tp_total_busy": ordered_total,
            }
        )
    return combined


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument(
        "--retire-profile", type=Path, help="Optionally cross-check the archived retirement trace"
    )
    parser.add_argument("--wall-timing", type=Path)
    args = parser.parse_args()
    events = read_events(args.capture / "events.csv")
    demand = (args.capture / "demand.bin").read_bytes()
    _, planes, _ = load_trace(args.capture / "events.csv")
    audited = verify_captured_fences(events, planes)
    if args.retire_profile:
        verify_retired_fences(events, planes, args.retire_profile)
    services, _ = calibrate_columns(events, demand)
    rows = []
    means = {}
    for rate in RATES:
        data = [
            compare(events[frame], planes[frame], services, demand, rate) for frame in range(2, 41)
        ]
        means[rate.name] = {key: mean(row[key] for row in data) for key in data[0]}
        rows.extend({"rate": rate.name, "frame": frame, **row} for frame, row in enumerate(data, 2))
    args.output.mkdir(parents=True, exist_ok=True)
    with (args.output / "mixed_handoff.csv").open("w", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    summary = {
        "rates": means,
        "dependency_frames_verified": audited,
        "archived_retirement_crosscheck": args.retire_profile is not None,
    }
    if args.wall_timing:
        combined = integrate(rows, args.wall_timing)
        with (args.output / "mixed_handoff_integrated.csv").open("w", newline="") as file:
            writer = csv.DictWriter(file, fieldnames=list(combined[0]))
            writer.writeheader()
            writer.writerows(combined)
        totals = {key: mean(row[key] for row in combined) for key in combined[0] if key != "frame"}
        for scenario in ("forced", "ordered"):
            for usage in ("pixel", "tp_total"):
                totals[f"{scenario}_{usage}_busy_percent"] = (
                    100 * totals[f"{scenario}_{usage}_busy"] / totals[f"{scenario}_clocks"]
                )
        summary["resident_integrated"] = totals
    (args.output / "mixed_handoff.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
