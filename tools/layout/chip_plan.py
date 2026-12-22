"""Chip plan: size a die from synthesized area, macro footprints and the pad list.

Stage 1 of the chip flow (spec -> plan -> floorplan -> place -> route). Reads the
Yosys `stat -liberty` report and the LEFs, applies the chip spec (utilisation,
macro halo, pad geometry, supply-pad rules) and decides whether the die is
core-limited or pad-limited. Writes chip-plan.md and receipt.json; exits 1 if the
pad ring would take more of the die than the spec allows.
"""

import argparse
import hashlib
import json
import math
import re
from pathlib import Path


def lef_sizes(paths):
    sizes, classes = {}, {}
    for path in paths:
        text = Path(path).read_text()
        for name, body in re.findall(r"^\s*MACRO\s+(\S+)(.*?)^\s*END\s+\1\s*$", text, re.M | re.S):
            size = re.search(r"\bSIZE\s+([\d.]+)\s+BY\s+([\d.]+)", body)
            kind = re.search(r"^\s*CLASS\s+(\w+)", body, re.M)
            if size:
                sizes[name] = (float(size[1]), float(size[2]))
                classes[name] = kind[1].upper() if kind else "CORE"
    return sizes, classes


def stat_cells(path, top):
    """Cell counts of the top module's flattened report."""
    text = Path(path).read_text()
    section = text[text.rfind("=== " + top) :] if ("=== " + top) in text else text
    return {
        name: int(count)
        for count, _, name in re.findall(r"^\s+(\d+)\s+([\d.E+]+)\s+(\S+)\s*$", section, re.M)
    }


def plan(spec, cells, sizes, classes):
    logic = pads = 0.0
    macros, signal_pads = {}, 0
    for name, count in cells.items():
        if name not in sizes:
            continue
        w, h = sizes[name]
        if classes[name] == "PAD":
            signal_pads += count
        elif classes[name] == "BLOCK":
            macros[name] = (count, w, h)
        else:
            logic += count * w * h
    halo = spec["macro_halo_um"]
    macro_area = sum(n * (w + 2 * halo) * (h + 2 * halo) for n, w, h in macros.values())
    core_area = logic / spec["utilization"] + macro_area
    core_side = math.sqrt(core_area)
    s = spec["supplies"]
    core_pairs = max(4, math.ceil(signal_pads / s["core_pair_per_signals"]))
    io_pairs = max(2, math.ceil(signal_pads / s["io_pair_per_signals"]))
    total_pads = signal_pads + 2 * core_pairs + 2 * io_pairs
    p = spec["pad"]
    ring = p["edge_um"] + p["depth_um"]
    core_limited = core_side + 2 * (ring + spec["core_margin_um"])
    pad_limited = math.ceil(total_pads / 4) * p["pitch_um"] + 2 * (p["corner_um"] + p["edge_um"])
    die = math.ceil(max(core_limited, pad_limited) / 10) * 10
    return {
        "logic_um2": round(logic),
        "macros": {k: v[0] for k, v in macros.items()},
        "macro_area_um2": round(macro_area),
        "core_side_um": round(core_side, 1),
        "signal_pads": signal_pads,
        "core_supply_pairs": core_pairs,
        "io_supply_pairs": io_pairs,
        "total_pads": total_pads,
        "die_core_limited_um": round(core_limited, 1),
        "die_pad_limited_um": round(pad_limited, 1),
        "die_um": die,
        "limit": "core" if core_limited >= pad_limited else "pad",
        "ring_fraction": round(ring / die, 4),
        "art_max_um2": round(spec["art_budget"] * die * die),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--spec", required=True)
    parser.add_argument("--stat", required=True)
    parser.add_argument("--top", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("lefs", nargs="+")
    args = parser.parse_args()
    spec = json.loads(Path(args.spec).read_text())
    sizes, classes = lef_sizes(args.lefs)
    result = plan(spec, stat_cells(args.stat, args.top), sizes, classes)
    result["pass"] = result["ring_fraction"] <= spec["max_ring_fraction"]
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    inputs = {
        str(Path(f).name): hashlib.sha256(Path(f).read_bytes()).hexdigest()
        for f in [args.spec, args.stat, *args.lefs]
    }
    (out / "receipt.json").write_text(
        json.dumps({"spec": spec, "plan": result, "inputs": inputs}, indent=2) + "\n"
    )
    r = result
    rows = [
        (
            "Standard-cell logic",
            f"{r['logic_um2'] / 1e6:.3f} mm² at {spec['utilization']:.0%} utilisation",
        ),
        ("Memory macros", ", ".join(f"{n} × {m}" for m, n in r["macros"].items()) or "none"),
        ("Macro area with halos", f"{r['macro_area_um2'] / 1e6:.3f} mm²"),
        ("Core side", f"{r['core_side_um']} µm"),
        (
            "Pads",
            f"{r['total_pads']} ({r['signal_pads']} signal, {r['core_supply_pairs']} core and "
            f"{r['io_supply_pairs']} IO supply pairs)",
        ),
        ("Die if core-limited", f"{r['die_core_limited_um']} µm"),
        ("Die if pad-limited", f"{r['die_pad_limited_um']} µm"),
        ("**Die**", f"**{r['die_um']} × {r['die_um']} µm, {r['limit']}-limited**"),
        (
            "Pad ring depth / die",
            f"{r['ring_fraction']:.1%} (limit {spec['max_ring_fraction']:.0%})",
        ),
        ("Art budget", f"≤ {r['art_max_um2']} µm² ({spec['art_budget']:.0%} of die)"),
    ]
    table = "\n".join(f"| {a} | {b} |" for a, b in rows)
    (out / "chip-plan.md").write_text(
        f"# {spec['chip']} plan\n\n| Item | Value |\n|---|---|\n{table}\n\n"
        f"Verdict: {'PASS' if r['pass'] else 'FAIL'}\n"
    )
    print((out / "chip-plan.md").read_text())
    raise SystemExit(0 if r["pass"] else 1)


if __name__ == "__main__":
    main()
