#!/usr/bin/env python3
"""Reconstruct opaque wall-tier TP0 column commands from wall-run inputs."""

import argparse
from bisect import bisect_left
from collections import Counter, defaultdict
import csv
from dataclasses import dataclass
from itertools import zip_longest
import json
from pathlib import Path

from model import FIELDS, fixed_mul, signed, word


SOLID, UPPER, LOWER = 1, 2, 3
TIERS = {SOLID: "solid", UPPER: "upper", LOWER: "lower"}
HEIGHT_BITS = 12
HEIGHT_UNIT = 1 << HEIGHT_BITS


@dataclass(frozen=True)
class Draw:
    x: int
    tier: int
    low: int
    high: int
    texture: int
    texture_column: int
    light_index: int
    step: int
    texture_mid: int

    def command(self, run, source):
        return (
            word(run["ylookup"][self.low] + run["columnofs"][self.x]),
            self.high - self.low,
            word(self.texture_mid + (self.low - run["centery"]) * self.step),
            self.step,
            source,
            run["walllights"][self.light_index],
        )


def wall_draws(run, tangent_table, coverage):
    x_start = run["rw_x"]
    scale = signed(run["rw_scale"])
    top, bottom = signed(run["topfrac"]), signed(run["bottomfrac"])
    high, low = signed(run["pixhigh"]), signed(run["pixlow"])

    for x in range(x_start, run["rw_stopx"]):
        upper_clip = run["ceilingclip"][x - x_start]
        lower_clip = run["floorclip"][x - x_start]
        top_y = max(signed(top + HEIGHT_UNIT - 1) >> HEIGHT_BITS, upper_clip + 1)
        bottom_y = min(bottom >> HEIGHT_BITS, lower_clip - 1)

        if run["segtextured"]:
            angle = word(run["rw_centerangle"] + run["xtoviewangle"][x]) >> 19
            texture_column = (
                signed(run["rw_offset"] - fixed_mul(tangent_table[angle], run["rw_distance"])) >> 16
            )
            light_index = min(word(scale >> 12), 47)
            reciprocal = 0xFFFFFFFF // word(scale)
        else:
            texture_column = light_index = reciprocal = 0

        if run["midtexture"]:
            yield Draw(
                x,
                SOLID,
                top_y,
                bottom_y,
                run["midtexture"],
                texture_column,
                light_index,
                reciprocal,
                run["rw_midtexturemid"],
            )
        else:
            if run["toptexture"]:
                upper_end = min(high >> HEIGHT_BITS, lower_clip - 1)
                high = signed(high + run["pixhighstep"])
                if upper_end >= top_y:
                    yield Draw(
                        x,
                        UPPER,
                        top_y,
                        upper_end,
                        run["toptexture"],
                        texture_column,
                        light_index,
                        reciprocal,
                        run["rw_toptexturemid"],
                    )
                    upper_clip = upper_end
                else:
                    coverage["upper_clipped_before_lookup"] += 1
                    upper_clip = top_y - 1
            elif run["markceiling"]:
                upper_clip = top_y - 1

            if run["bottomtexture"]:
                lower_start = max(signed(low + HEIGHT_UNIT - 1) >> HEIGHT_BITS, upper_clip + 1)
                low = signed(low + run["pixlowstep"])
                if lower_start <= bottom_y:
                    yield Draw(
                        x,
                        LOWER,
                        lower_start,
                        bottom_y,
                        run["bottomtexture"],
                        texture_column,
                        light_index,
                        reciprocal,
                        run["rw_bottomtexturemid"],
                    )
                else:
                    coverage["lower_clipped_before_lookup"] += 1

        scale = signed(scale + run["rw_scalestep"])
        top = signed(top + run["topstep"])
        bottom = signed(bottom + run["bottomstep"])


def read_csv(path):
    with path.open(newline="") as stream:
        for row in csv.DictReader(stream):
            yield row


def run_key(record):
    return int(record["frame"]), int(record["id"])


def jsonl(path):
    with path.open() as stream:
        for line in stream:
            yield json.loads(line)


def require(condition, context):
    if not condition:
        raise ValueError(context)


class SourceDirectory:
    """Resolve one modeled asset lookup against the observed residency events."""

    def __init__(self, directory):
        self.textures = {item["texture"]: item for item in jsonl(directory / "wall_textures.jsonl")}
        self.resources = {}
        self.lookups = {}
        self.resident = {}

    @staticmethod
    def asset(texture, lump):
        return ("patch", lump) if lump > 0 else ("composite", texture)

    def add(self, row):
        key = tuple(int(row[field]) for field in ("frame", "a", "b", "c"))
        table = self.resources if row["event"] == "wall_resource" else self.lookups
        require(key not in table, f"Duplicate {row['event']} for {key}")
        texture, lump, base = (int(row[field]) for field in "def")
        if table is self.resources:
            asset = self.asset(texture, lump)
            binding = (base, int(row["g"]))
            require(
                self.resident.setdefault(asset, binding) == binding,
                f"Residency changes within trace for {asset}",
            )
        table[key] = (texture, lump, base)

    def prepare(self):
        # Fill the full width of each table from texture metadata and resident
        # asset bases, before using any per-column trace diagnostics.
        self.directory = {}
        for number, texture in self.textures.items():
            keys = [self.asset(number, lump) for lump in texture["lumps"]]
            require(
                len(keys) == len(texture["offsets"]),
                f"Texture {number} has mismatched lump and offset tables",
            )
            require(
                all(key in self.resident for key in keys),
                f"Texture {number} has a nonresident backing asset",
            )
            self.directory[number] = [
                word(self.resident[key][0] + offset)
                for key, offset in zip(keys, texture["offsets"])
            ]
            require(
                len(self.directory[number]) == texture["mask"] + 1,
                f"Texture {number} has an invalid full-width directory",
            )

    def resolve(self, run, draw):
        key = (*run_key(run), draw.x, draw.tier)
        texture = self.textures[draw.texture]
        index = draw.texture_column & texture["mask"]
        lump = texture["lumps"][index]
        asset = self.asset(draw.texture, lump)

        allocation = self.resources.pop(key, None)
        require(allocation is not None, f"No resource residency event for {key}")
        resident_texture, resident_lump, base = allocation
        require(
            self.asset(resident_texture, resident_lump) == asset
            and self.resident[asset][0] == base,
            f"Texture lookup selected a different resident asset for {key}",
        )

        diagnostic = self.lookups.pop(key, None)
        require(diagnostic is not None, f"No texture lookup diagnostic for {key}")
        actual_texture, actual_column, _ = diagnostic
        require(
            (draw.texture, word(draw.texture_column)) == (actual_texture, actual_column),
            f"Predicted texture or unmasked column differs for {key}",
        )
        return self.directory[draw.texture][index]

    def finish(self):
        require(
            not self.resources and not self.lookups,
            "Some wall texture lookups were not generated by the model",
        )


def observed_commands(directory, sources):
    out = defaultdict(list)
    walls = {}
    scopes = {}
    frames = set()
    for row in read_csv(directory / "events.csv"):
        frame = int(row["frame"])
        event = row["event"]
        cycle = int(row["cycle"])
        if event == "column_go":
            out[frame].append((cycle, tuple(int(row[key], 0) for key in "abcdef")))
        elif event == "column_scope":
            require(cycle not in scopes, f"Duplicate column scope at cycle {cycle}")
            scopes[cycle] = int(row["a"])
        elif event == "wall_go":
            walls[cycle] = tuple(int(row[field]) for field in ("frame", "a", "b", "c"))
        elif event in ("wall_resource", "wall_get_begin"):
            sources.add(row)
        elif event == "frame":
            require(frame not in frames, f"Duplicate frame marker {frame}")
            frames.add(frame)
    require(frames == set(range(1, 41)), "Expected forty DEMO1 frame markers")
    require(
        set(scopes) == {cycle for events in out.values() for cycle, _ in events},
        "Expected a scope marker for every captured column",
    )
    return out, walls, Counter(scopes.values())


def compare(directory):
    tables = json.loads((directory / "tables.json").read_text())
    sources = SourceDirectory(directory)
    ranges, wall_markers, scopes = observed_commands(directory, sources)
    sources.prepare()
    cycles = {frame: [cycle for cycle, _ in events] for frame, events in ranges.items()}
    counts = Counter()
    frame_counts = Counter()
    output_fields = ("frame", "run", "x", "tier", "y", "cycle") + FIELDS

    with (directory / "predicted-walls.csv").open("w", newline="") as output:
        writer = csv.writer(output, lineterminator="\n")
        writer.writerow(output_fields)
        previous = 0
        for run in jsonl(directory / "walls.jsonl"):
            frame, identity = run_key(run)
            context = f"Frame {frame}, wall run {identity}"
            begin, end = run["begin_cycle"], run["end_cycle"]
            require(previous < begin <= end, f"{context}: invalid run cycle interval")
            previous = end
            edges = cycles.get(frame, [])
            first = bisect_left(edges, begin)
            last = bisect_left(edges, end)
            observed = iter(ranges[frame][first:last])
            counts["runs"] += 1
            counts["masked_runs"] += bool(run["maskedtexture"])
            before = counts["wall_columns"]
            for draw in wall_draws(run, tables["finetangent"], counts):
                source = sources.resolve(run, draw)
                if draw.high < draw.low:
                    counts["empty_draws"] += 1
                    continue
                cycle, recorded = next(observed, (None, None))
                expected = draw.command(run, source)
                if expected != recorded:
                    differences = (
                        "missing observed command"
                        if recorded is None
                        else ", ".join(
                            f"{key} expected {a:#x} saw {b:#x}"
                            for key, a, b in zip(FIELDS, expected, recorded)
                            if a != b
                        )
                    )
                    raise ValueError(
                        f"{context}, x={draw.x}, {TIERS[draw.tier]}, cycle {cycle}: {differences}"
                    )
                marker = wall_markers.pop(cycle, None)
                require(
                    marker == (frame, identity, draw.x, draw.tier),
                    f"{context}: unexpected wall marker for cycle {cycle}",
                )
                writer.writerow((frame, identity, draw.x, draw.tier, draw.low, cycle) + expected)
                counts[TIERS[draw.tier]] += 1
                counts["wall_columns"] += 1
                counts["wall_pixels"] += draw.high - draw.low + 1
                frame_counts[frame] += 1
            require(next(observed, None) is None, f"{context}: wall emitted extra TP0 commands")
            counts["runs_without_commands"] += counts["wall_columns"] == before
    sources.finish()
    require(not wall_markers, "Some wall GO markers were not modeled")
    counts["frames"] = 40
    counts["frames_without_walls"] = 40 - len(frame_counts)
    require(scopes[1] == counts["wall_columns"], "Recorded wall scope count differs")
    counts["fallback_columns"] = sum(map(len, ranges.values())) - counts["wall_columns"]
    counts["fallback_sky"] = scopes[2]
    counts["fallback_masked"] = scopes[3]
    counts["fallback_sprite_or_weapon"] = scopes[4]
    counts["fallback_unclassified"] = scopes[0]
    counts["directory_entries"] = sum(map(len, sources.directory.values()))
    counts["directory_textures"] = len(sources.directory)
    counts["resident_backing_bytes"] = sum(size for _, size in sources.resident.values())
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.capture), sort_keys=True))


if __name__ == "__main__":
    main()
