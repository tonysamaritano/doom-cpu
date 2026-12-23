#!/usr/bin/env python3
"""Compare captured DEMO1 pixel commands with the TP1 Verilator model."""

import argparse
import csv
import json
from collections import defaultdict
from pathlib import Path
import re
import subprocess

from model import FIELDS
from wall_model import SourceDirectory, wall_draws


ROOT = Path(__file__).resolve().parents[2]
SCRATCH = 0x107C0000


def rows(path):
    with path.open() as stream:
        yield from map(json.loads, stream)


def group(capture, filename, column):
    groups = defaultdict(list)
    with (capture / filename).open() as stream:
        for item in csv.DictReader(stream):
            groups[tuple(int(item[k]) for k in ("frame", column))].append(item)
    return groups


def pack_bounds(bounds):
    return [sum(bounds[x + i] << (i * 8) for i in range(4)) for x in range(0, 320, 4)]


def generate(capture, output, vectors, registers):
    tables = json.loads((capture / "tables.json").read_text())

    def row(kind, *words):
        print(kind, *(int(word) & 0xFFFFFFFF for word in words), file=output)

    def submit(name, data):
        row("M", registers[name], data)

    def store(addr, values):
        for index, value in enumerate(values):
            row("W", addr + index * 4, value)

    def expected(column, item):
        dest, count, pos, step, source, colormap = (int(item[key]) for key in FIELDS)
        if (
            max(
                dest + count * (320 if column else 1),
                source + (127 if column else 4095),
                colormap + 255,
            )
            >= SCRATCH
        ):
            raise ValueError("A captured draw overlaps the replay scratch area")
        print(int(column), dest, count, pos, step, source, colormap, file=vectors)

    sine = SCRATCH
    tangent = 0x107CA000
    desc = 0x107CE000
    top = 0x107CE100
    bottom = 0x107CE240
    slope = 0x107CE380
    dist = 0x107CE6A0
    angle = 0x107CEBA0
    lights = 0x107CF0A0
    directories = 0x107D0000
    # Keep the captured draw addresses and place setup data above them.
    store(sine, tables["finesine"] + tables["finecosine"][-2048:])
    store(tangent, tables["finetangent"])

    predicted = group(capture, "predicted-spans.csv", "plane")
    view = None
    for plane in rows(capture / "planes.jsonl"):
        key = plane["frame"], plane["id"]
        if view != key[0]:
            view = key[0]
            submit("CONTROL", 1)
        low, high = plane["minx"], plane["maxx"]
        declared_top = [255] * 320
        declared_bottom = [0] * 320
        declared_top[low : high + 1] = plane["top"][1:-1]
        declared_bottom[low : high + 1] = plane["bottom"][1:-1]
        store(top, pack_bounds(declared_top))
        store(bottom, pack_bounds(declared_bottom))
        store(slope, plane["yslope"])
        store(dist, plane["distscale"])
        store(angle, plane["xtoviewangle"][:320])
        store(lights, plane["planezlight"])
        light = plane["fixedcolormap"] | 1 if plane["fixedcolormap"] else lights
        store(
            desc,
            [
                plane["framebuffer"],
                plane["source"],
                top,
                bottom,
                low | high << 9,
                abs(plane["height"] - plane["viewz"]),
                plane["viewx"],
                plane["viewy"],
                plane["viewangle"],
                plane["basexscale"],
                plane["baseyscale"],
                slope,
                dist,
                angle,
                sine,
                light,
            ],
        )
        submit("PLANE_GO", desc)
        row("F")
        for item in predicted.pop(key, []):
            expected(False, item)

    if predicted:
        raise ValueError("Span predictions name missing planes")
    row("F")

    resident = SourceDirectory(capture)
    with (capture / "events.csv").open() as stream:
        for item in csv.DictReader(stream):
            if item["event"] in ("wall_resource", "wall_get_begin"):
                resident.add(item)
    resident.prepare()
    directory_address = {}
    for texture, table in resident.directory.items():
        directory_address[texture] = directories
        store(directories, table)
        directories += 4 * len(table)

    predicted = group(capture, "predicted-walls.csv", "run")
    for run in rows(capture / "walls.jsonl"):
        key = run["frame"], run["id"]
        commands = predicted.pop(key, [])
        if not commands:
            continue
        draws = [
            d for d in wall_draws(run, tables["finetangent"], defaultdict(int)) if d.high >= d.low
        ]
        if len(draws) != len(commands):
            raise ValueError(f"Wall geometry and predictions disagree for {key}")
        store(angle, run["xtoviewangle"][:320])
        store(lights, run["walllights"])
        submit("WALL_CONTEXT_BEGIN", 0)
        for field in (
            run["ylookup"][0] + run["columnofs"][0],
            run["centery"],
            angle,
            tangent,
            run["rw_offset"],
            run["rw_distance"],
            run["rw_centerangle"],
            lights,
            run["rw_midtexturemid"],
            run["rw_toptexturemid"],
            run["rw_bottomtexturemid"],
        ):
            submit("WALL_CONTEXT_DATA", field)
        for draw, item in zip(draws, commands):
            if (draw.x, draw.tier, draw.low, draw.high) != (
                int(item["x"]),
                int(item["tier"]),
                int(item["y"]),
                int(item["y"]) + int(item["count"]),
            ):
                raise ValueError(f"Wall geometry and predictions disagree for {key}")
            scale = run["rw_scale"] + (draw.x - run["rw_x"]) * run["rw_scalestep"]
            log2 = len(resident.directory[draw.texture]).bit_length() - 1
            geometry = (
                draw.x | draw.low << 9 | draw.high << 17 | draw.tier << 25 | 1 << 27 | log2 << 28
            )
            submit("WALL_GEOMETRY", geometry)
            submit("WALL_SCALE", scale)
            submit("WALL_GO", directory_address[draw.texture])
            expected(True, item)
        row("F")

    if predicted:
        raise ValueError("Wall predictions name missing runs")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path, help="Directory with capture and prediction files")
    args = parser.parse_args()
    build = ROOT / "build"
    targets = build / "targets"
    verilator = build / "toolchain/verilator/install/bin/verilator"
    legacy_regs = targets / "texel-pipeline"
    tp1_regs = targets / "texel-pipeline-v1"
    header = tp1_regs / "texel_pipeline_v1_regs.h"
    if not (verilator.is_file() and header.is_file()):
        parser.error("Build texel-pipeline-v1-sim with the default preset first")
    registers = {
        name: int(value, 16)
        for name, value in re.findall(
            r"^#define TEXEL_PIPELINE_V1_REG_(\w+) (0x[\da-f]+)u$", header.read_text(), re.MULTILINE
        )
    }

    output = targets / "texel-pipeline-v1-command-replay"
    output.mkdir(exist_ok=True)
    program = output / "program.txt"
    commands = output / "commands.txt"
    with program.open("w") as trace, commands.open("w") as reference:
        generate(args.capture, trace, reference, registers)
    rtl = ROOT / "rtl/peripherals/texel"
    object_dir = output / "obj"
    argv = [
        verilator,
        "--cc",
        "--exe",
        "--build",
        "-j",
        "2",
        "--public-flat-rw",
        "--top-module",
        "texel_pipeline_v1",
        "-GSRAM_MASK=32'hff800000",
        "--Mdir",
        object_dir,
        f"-I{legacy_regs}",
        f"-I{tp1_regs}",
        *(
            rtl / source
            for source in (
                "texel_pipeline_v1.v",
                "texel_pipeline_v1_access.v",
                "texel_setup.v",
                "texel_pipeline.v",
                "texel_colormap_cache.v",
                "texel_colormap_bank.v",
            )
        ),
        Path(__file__).with_suffix(".cpp").resolve(),
    ]
    with (output / "build.log").open("w") as log:
        completed = subprocess.run(argv, stdout=log, stderr=subprocess.STDOUT, cwd=ROOT)
    completed.check_returncode()
    subprocess.run([object_dir / "Vtexel_pipeline_v1", program, commands], check=True)


if __name__ == "__main__":
    main()
