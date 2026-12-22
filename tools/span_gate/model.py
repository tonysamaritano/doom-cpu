#!/usr/bin/env python3
"""Generate and compare TP0 span commands from observed visplane inputs."""

import argparse
import csv
import json
from collections import Counter, defaultdict
from itertools import zip_longest
from pathlib import Path


WIDTH = 320
HEIGHT = 200
WORD_MASK = (1 << 32) - 1
FIELDS = ("dest", "count", "position", "step", "source", "colormap")


def word(number):
    return number & WORD_MASK


def signed(number):
    number = word(number)
    return (number ^ (1 << 31)) - (1 << 31)


def fixed_mul(first, second):
    return signed((signed(first) * signed(second)) >> 16)


def packed_uv(x, y):
    return ((x << 10) & 0xFFFF0000) | ((y >> 6) & 0xFFFF)


def spans(plane):
    """Track consecutive covered columns per row and emit on closure."""
    minimum, maximum = plane["minx"], plane["maxx"]
    assert 0 <= minimum <= maximum < WIDTH
    tops, bottoms = plane["top"], plane["bottom"]
    assert len(tops) == len(bottoms) == maximum - minimum + 3
    assert tops[0] == tops[-1] == 255
    starts = {}

    for x, (top, bottom) in enumerate(zip(tops[1:], bottoms[1:]), minimum):
        assert top > bottom or 0 <= top <= bottom < HEIGHT
        covered = set(range(top, bottom + 1))
        closing = starts.keys() - covered
        # At a shared right edge, Doom emits upper rows first, then lower rows.
        upper = sorted(y for y in closing if y < top)
        lower = sorted((y for y in closing if y >= top), reverse=True)
        for y in upper + lower:
            yield y, starts.pop(y), x - 1
        starts.update(dict.fromkeys(covered - starts.keys(), x))

    assert not starts


class SpanModel:
    def __init__(self, tables):
        self.finecosine = tables["finecosine"]
        self.finesine = tables["finesine"]
        self.cached = [(0, 0, 0)] * HEIGHT

    def new_view(self):
        # R_ClearPlanes zeroes the keys only. The other BSS arrays persist.
        self.cached_height = [0] * HEIGHT

    def check_plane_inputs(self, plane):
        cache_fields = ("cacheddistance", "cachedxstep", "cachedystep")
        captured = list(zip(*(plane[field] for field in cache_fields)))
        if self.cached_height != plane["cachedheight"] or self.cached != captured:
            raise ValueError(f"Frame {plane['frame']}, plane {plane['id']} row cache diverged")

    def make_command(self, plane, y, x1, x2):
        height = abs(signed(plane["height"] - plane["viewz"]))
        if height != self.cached_height[y]:
            distance = fixed_mul(height, plane["yslope"][y])
            xstep = fixed_mul(distance, plane["basexscale"])
            ystep = fixed_mul(distance, plane["baseyscale"])
            self.cached_height[y] = height
            self.cached[y] = distance, xstep, ystep
        distance, xstep, ystep = self.cached[y]

        length = fixed_mul(distance, plane["distscale"][x1])
        angle = word(plane["viewangle"] + plane["xtoviewangle"][x1]) >> 19
        xfrac = signed(plane["viewx"] + fixed_mul(self.finecosine[angle], length))
        yfrac = signed(-plane["viewy"] - fixed_mul(self.finesine[angle], length))
        index = min(word(distance >> 20), 127)
        colormap = plane["fixedcolormap"] or plane["planezlight"][index]

        dest = plane["framebuffer"] + y * WIDTH + x1
        if dest != plane["ylookup"][y] + plane["columnofs"][x1]:
            raise ValueError(f"Frame {plane['frame']}, plane {plane['id']} raster origin diverged")

        return (
            dest,
            x2 - x1,
            packed_uv(xfrac, yfrac),
            packed_uv(xstep, ystep),
            plane["source"],
            colormap,
        )


def read_planes(path):
    by_frame = defaultdict(list)
    with path.open() as stream:
        for line in stream:
            plane = json.loads(line)
            by_frame[plane["frame"]].append(plane)
    return by_frame


def read_events(path, first_frame, frame_count):
    by_frame = defaultdict(list)
    with path.open(newline="") as stream:
        for event in csv.DictReader(stream):
            frame = int(event["frame"])
            if first_frame <= frame < first_frame + frame_count:
                by_frame[frame].append(event)
    return by_frame


def parse_command(event):
    return tuple(int(event[key], 0) for key in "abcdef")


def compare(directory, first_frame, frame_count, display_event):
    planes = read_planes(directory / "planes.jsonl")
    events = read_events(directory / "events.csv", first_frame, frame_count)
    model = SpanModel(json.loads((directory / "tables.json").read_text()))
    counts = Counter()
    output_fields = ("frame", "plane", "y", "x1", "x2", "cycle") + FIELDS
    with (directory / "predicted-spans.csv").open("w", newline="") as output:
        writer = csv.writer(output, lineterminator="\n")
        writer.writerow(output_fields)
        for frame in range(first_frame, first_frame + frame_count):
            frame_events = events[frame]
            displays = sum(event["event"] == display_event for event in frame_events)
            if displays != 1:
                raise ValueError(f"Frame {frame} has {displays} {display_event} markers")
            captured = [event for event in frame_events if event["event"] == "span_go"]
            predicted = []
            model.new_view()
            for plane in planes[frame]:
                model.check_plane_inputs(plane)
                for y, x1, x2 in spans(plane):
                    fields = model.make_command(plane, y, x1, x2)
                    predicted.append((plane, y, x1, x2, fields))
            for index, (prediction, event) in enumerate(zip_longest(predicted, captured)):
                if prediction is None or event is None:
                    raise ValueError(
                        f"Frame {frame} has {len(predicted)} predicted and "
                        f"{len(captured)} observed span commands"
                    )
                plane, y, x1, x2, fields = prediction
                observed = parse_command(event)
                if fields != observed:
                    differences = ", ".join(
                        f"{field} expected {expected:#x} got {actual:#x}"
                        for field, expected, actual in zip(FIELDS, fields, observed)
                        if expected != actual
                    )
                    raise ValueError(
                        f"Frame {frame}, plane {plane['id']}, span {index}: {differences}"
                    )
                cycle = int(event["cycle"])
                if not plane["begin_cycle"] <= cycle <= plane["end_cycle"]:
                    raise ValueError(
                        f"Frame {frame}, plane {plane['id']}, span {index} "
                        f"falls outside its visplane cycle interval"
                    )
                writer.writerow((frame, plane["id"], y, x1, x2, cycle) + fields)
                counts["pixels"] += x2 - x1 + 1
            counts["frames"] += 1
            counts["frames_without_spans"] += not predicted
            counts["planes"] += len(planes[frame])
            counts["spans"] += len(predicted)
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--first-frame", type=int, default=1)
    parser.add_argument("--frames", type=int, default=40)
    parser.add_argument("--display-event", default="frame")
    args = parser.parse_args()
    result = compare(args.capture, args.first_frame, args.frames, args.display_event)
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
