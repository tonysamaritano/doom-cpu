#!/usr/bin/env python3
"""Capture this decision study's pinned benchmark without changing ROM or RTL.

The output directory receives complete edge samples (demand.bin), retained
benchmark markers and frame hashes, and regular-plane inputs. Cycle N uses byte
N - 1, with bits 0/2 for CPU/TP0 SRAM grants, bit 4 for a granted SRAM write,
bit 5 for TP0 busy, bit 6 for a running TP0 span, and bit 7 for a TP0 SRAM request. DMA is disabled in this
benchmark profile. Events and plane IDs are one-based, including warmup.
"""

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess

HERE = Path(__file__).resolve().parent
WORKTREE = HERE.parents[1]
TARGET = "rd32imd-tp-index-bench-sim"
IMAGE = "doom-index-uncompressed-rd32imd-tp"
PINNED_ELF = "b37036385dd26d9f4f2d4bd2b7a41381b8f7f3cda036f92de4e389049d8e1184"
PINNED_ROM = "68ef11b1f7715f4ab278ab3809d204c1b9edd396678ba55c0f5a968618ebfe5c"
# Offsets correspond to the pinned ELF disassembly. Sampling is at retirement.
SITES = {
    "wall_begin": ("R_RenderSegLoop", 0),
    "wall_end": ("R_RenderSegLoop", 0x5F8),
    "wall_x": ("R_RenderSegLoop", 0x1DC),
    "wall_math_begin": ("R_RenderSegLoop", 0x2E8),
    "wall_math_split": ("R_RenderSegLoop", 0x34C),
    "wall_math_end": ("R_RenderSegLoop", 0x3BC),
    "wall_mid_get": ("R_RenderSegLoop", 0x138),
    "wall_top_get": ("R_RenderSegLoop", 0x464),
    "wall_bottom_get": ("R_RenderSegLoop", 0x558),
    "wall_mid_draw": ("R_RenderSegLoop", 0x154),
    "wall_top_draw": ("R_RenderSegLoop", 0x480),
    "wall_bottom_draw": ("R_RenderSegLoop", 0x574),
    "sprite_begin": ("R_DrawVisSprite", 0),
    "sprite_end": ("R_DrawVisSprite", 0x1A4),
    "masked_seg_begin": ("R_RenderMaskedSegRange", 0),
    "masked_seg_end": ("R_RenderMaskedSegRange", 0x280),
    "wall_lookup_base": ("R_GetColumn", 0xB0),
    "wall_lookup_cache": ("R_GetColumn", 0x7C),
    "wall_composite_build": ("R_GetColumn", 0xA0),
    "draw_planes_end": ("R_DrawPlanes", 0x408),
    "sky_begin": ("R_DrawPlanes", 0x23C),
    "masked_begin": ("R_DrawMasked", 0),
    "flat_cache_begin": ("R_DrawPlanes", 0x304),
    "flat_cache_end": ("R_DrawPlanes", 0x308),
    "zone_alloc": ("Z_Malloc", 0),
    "zone_free": ("Z_Free", 0),
    "texel_fence": ("tp_fence", 0),
    "fuzz_column": ("R_DrawFuzzColumn", 0),
    "fuzz_column_low": ("R_DrawFuzzColumnLow", 0),
    "translated_column": ("R_DrawTranslatedColumn", 0),
    "translated_column_low": ("R_DrawTranslatedColumnLow", 0),
    "cpu_column_low": ("R_DrawColumnLow", 0),
    "cpu_span_low": ("R_DrawSpanLow", 0),
    "video_erase": ("R_VideoErase", 0),
    "view_border": ("R_DrawViewBorder", 0),
    "normal_begin": ("R_DrawPlanes", 0x2DC),  # Regular branch, before caching flat
    "normal_release": ("R_DrawPlanes", 0x210),  # Call to release flat
    "normal_end": ("R_DrawPlanes", 0x214),  # Return from release
    "make_begin": ("R_MakeSpans", 0),
    "make_end": ("R_MakeSpans", 0x144),
    "map_begin": ("R_MapPlane", 0),
    "map_draw": ("R_MapPlane", 0x2A4),  # Indirect call to the span function
    "map_end": ("R_MapPlane", 0x2CC),
    "render_begin": ("R_RenderPlayerView", 0),
    "render_end": ("R_RenderPlayerView", 0x54),
}
LOOKUPS = """
    basexscale baseyscale cachedheight cacheddistance cachedxstep cachedystep
    columnofs distscale ds_source finecosine finesine fixedcolormap planeheight
    planezlight viewx viewy viewz viewangle xtoviewangle ylookup yslope
    bottomfrac bottomstep bottomtexture ceilingclip centery finetangent walllights
    floorclip markceiling markfloor maskedtexture midtexture pixhigh pixhighstep
    pixlow pixlowstep rw_bottomtexturemid rw_centerangle rw_distance rw_midtexturemid
    rw_offset rw_scale rw_scalestep rw_stopx rw_toptexturemid rw_x segtextured
    lumpinfo texturecolumnlump texturecolumnofs texturecompositesize texturewidthmask topfrac
    topstep toptexture viewheight
""".split()


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def capture(source, output, baseline):
    built = source / "build"
    sim = built / "targets" / TARGET
    elf = built / "targets" / IMAGE / f"{IMAGE}.elf"
    rom = elf.with_suffix(".bin")
    if digest(elf) != PINNED_ELF or digest(rom) != PINNED_ROM:
        raise ValueError("The firmware differs from the pinned benchmark")
    objdump = built / "toolchain" / "llvm" / "bin" / "llvm-objdump"
    symbols = {}
    for line in subprocess.check_output([objdump, "-t", elf], text=True).splitlines():
        fields = line.split()
        if len(fields) >= 5:
            try:
                symbols[fields[-1]] = int(fields[0], 16)
            except ValueError:
                continue
    bindings = {name: symbols[name] for name in LOOKUPS}
    bindings.update({name: symbols[symbol] + offset for name, (symbol, offset) in SITES.items()})
    (output / "capture_symbols.hpp").write_text(
        "#pragma once\n#include <cstdint>\nnamespace capture_symbols {\n"
        + "".join(
            f"inline constexpr uint32_t {name} = {address:#x};\n"
            for name, address in sorted(bindings.items())
        )
        + "}\n"
    )

    stock = (source / "sim" / "doom-index-bench" / "main.cpp").read_text()
    patches = {
        '#include "verilated_sram.h"\n': '#include "verilated_sram.h"\n#include "capture.hpp"\n#include "replay.h"\n',
        "    const VerilatedSram sram(soc);": "    const VerilatedSram sram(soc);\n"
        "    SpanCapture trace(directory.parent_path(), sram, rom);\n"
        "    SpanReplay replay;",
        "        const uint32_t pc = soc.retire_pc;": "        const uint32_t pc = soc.retire_pc;\n"
        "        trace.sample(soc, cycle + 1, retiring, pc, ready_pc);\n"
        "        if (!soc.reset)\n"
        "            replay.sample(*soc.rootp, frame + 1, cycle + 1);",
        "        soc.clk = 1;\n        soc.eval();": "        soc.clk = 1;\n        soc.eval();\n"
        "        replay.write(*soc.rootp);",
        "    soc.final();": "    replay.finish();\n    if (!trace.finish())\n        return 1;\n    soc.final();",
    }
    for old, new in patches.items():
        if stock.count(old) != 1:
            raise ValueError(f"Expected unique benchmark harness line {old!r}")
        stock = stock.replace(old, new)
    probe_source = output / "capture.cpp"
    probe_source.write_text(stock)
    commands = subprocess.check_output(
        ["ninja", "-C", sim, "-t", "commands", "app/doom_index_bench"], text=True
    )
    compile_cmd = shlex.split(
        next(
            line for line in commands.splitlines() if "doom_index_bench.dir/main.cpp.o -c " in line
        )
    )
    compile_cmd = compile_cmd[: compile_cmd.index("-MD")]
    compile_cmd += [
        "-I",
        str(HERE),
        "-I",
        str(output),
        "-c",
        str(probe_source),
        "-o",
        str(output / "capture.o"),
    ]
    subprocess.run(compile_cmd, cwd=sim, check=True)
    link_cmd = shlex.split(commands.splitlines()[-1])[2:-2]
    link_cmd[link_cmd.index("app/CMakeFiles/doom_index_bench.dir/main.cpp.o")] = str(
        output / "capture.o"
    )
    probe = output / "capture"
    link_cmd[link_cmd.index("-o") + 1] = str(probe)
    subprocess.run(link_cmd, cwd=sim, check=True)

    frames = output / "frames"
    frames.mkdir(exist_ok=True)
    args = [probe, rom, frames, "40", "2050000000"] + [
        str(symbols[name])
        for name in (
            "benchmark_frame_ready",
            "benchmark_complete",
            "benchmark_failed",
            "doom_framebuffer",
        )
    ]
    with (output / "markers.csv").open("w") as markers:
        subprocess.run(args, stdout=markers, check=True)
    verify(output, baseline, sim, rom, elf, probe)


def verify(output, baseline, sim, rom, elf, probe):
    previous = (baseline / "frames.sha256").read_text()
    actual = "".join(
        f"{digest(output / 'frames' / f'frame-{i}.idx')}  frame-{i}.idx\n" for i in range(1, 41)
    )
    (output / "frames.sha256").write_text(actual)
    if actual != previous:
        raise ValueError("Frame hashes differ from the recorded benchmark trace")
    with (output / "markers.csv").open() as handle:
        markers = [list(map(int, row)) for row in csv.reader(handle)]
    with (baseline / "intervals.csv").open() as handle:
        reader = csv.reader(handle)
        header = next(reader)
        prior = [list(map(int, row)) for row in reader]
    intervals = [
        [frame, *(b - a for a, b in zip(prev, current))]
        for frame, (prev, current) in enumerate(zip(markers, markers[1:]), 2)
    ]
    if len(markers) != 40 or intervals != prior:
        raise ValueError("Marker intervals differ from the recorded benchmark trace")
    with (output / "intervals.csv").open("w") as handle:
        writer = csv.writer(handle)
        writer.writerow(header)
        writer.writerows(intervals)
    if (output / "demand.bin").stat().st_size != markers[-1][0]:
        raise ValueError("SRAM demand capture is not aligned to the hardware clocks")
    # The simulator's cumulative counters independently verify cycle origin,
    # grant ownership and pre-edge busy sampling in the packed trace.
    masks = (1, 4, 32)
    tables = [bytes(int(bool(value & mask)) for value in range(256)) for mask in masks]
    previous_cycle = 0
    totals = [0, 0, 0]
    with (output / "demand.bin").open("rb") as demand:
        for marker in markers:
            cycle, _, busy, _, _, cpu, dma, tp0 = marker
            while previous_cycle < cycle:
                edge_count = min(1024 * 1024, cycle - previous_cycle)
                block = demand.read(edge_count)
                totals = [
                    total + block.translate(table).count(1) for total, table in zip(totals, tables)
                ]
                previous_cycle += edge_count
            if totals != [cpu, tp0, busy] or dma:
                raise ValueError(f"SRAM trace counters differ at cycle {cycle}")
    provenance = {
        name: digest(path)
        for name, path in {
            "rom": rom,
            "elf": elf,
            "model": sim / "librisc_doom_soc_model.a",
            "probe": probe,
            "stock_sim": sim / "app" / "doom_index_bench",
            "baseline_receipt": baseline / "receipt.json",
        }.items()
    }
    if replay := os.environ.get("DOOM_SPAN_REPLAY"):
        provenance["replay_commands"] = digest(Path(replay))
    if replay := os.environ.get("DOOM_WALL_REPLAY"):
        provenance["wall_replay_commands"] = digest(Path(replay))
    (output / "capture-verification.json").write_text(
        json.dumps({"frames_matched": 40, "intervals_matched": 39, "sha256": provenance}, indent=2)
        + "\n"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "source", type=Path, help="Read-only checkout with existing benchmark builds"
    )
    parser.add_argument("--output", type=Path, default=WORKTREE / "build" / "span_gate")
    parser.add_argument(
        "--baseline",
        type=Path,
        help="Verified directory containing intervals.csv, frames.sha256 and receipt.json",
    )
    args = parser.parse_args()
    source = args.source.resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    baseline = args.baseline or source / "build" / "targets" / TARGET / "tests" / "receipt-parity"
    capture(source, output, baseline.resolve())
