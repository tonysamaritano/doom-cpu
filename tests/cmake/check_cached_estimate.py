"""Check the actual arrays and the generic logic around the cached SoC memories."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re


TOP = "cached_soc"
BTB = "risc_doom_btb_bank"

# texel_setup.starts sets the ordinary limit. Check the stream RX queue separately.
MAX_LOGIC_ARRAY_BITS = 200 * 9
STREAM = ("console-flash-stream", "console-flash-stream-tft")
RX_QUEUE = ("console.receive", "uart_byte_queue", "buffered.bytes", 256, 8)

# Instance path prefix, macro, instances, arrays per instance, depth, width.
# Check instruction/data and scratch/graphics separately, even if a swap
# would preserve the total number of bits.
COMMON = (
    ("boot_rom", "cached_boot_rom", 1, 1, 4096, 32),
    ("scratchpad", "sram", 1, 4, 16384, 8),
    ("video.ram", "sram", 1, 4, 65536, 8),
    ("cache.instructions.", "line_cache_tags", 1, 1, 1024, 13),
    ("cache.instructions.", "line_cache_lane", 16, 1, 4096, 8),
    ("cache.operands.", "line_cache_tags", 1, 1, 512, 14),
    ("cache.operands.", "line_cache_lane", 16, 1, 2048, 8),
    ("video.with_tp1.tp1.pixels.", "texel_colormap_bank", 2, 1, 64, 32),
    ("video.with_tp1.tp1.setup.", "texel_colormap_bank", 12, 1, 64, 32),
)
PACKETS = (
    ("with_net.mac.rx_ram", "dual_clock_ram", 1, 1, 2048, 32),
    ("with_net.mac.tx_ram", "dual_clock_ram", 1, 1, 1024, 32),
    ("with_net.mac.with_dma.dma_ram", "dual_clock_ram", 1, 1, 1024, 32),
)


def instances(modules, name=TOP, prefix=""):
    """Visit each elaborated instance, including repeated uses of one module."""
    for instance, cell in modules[name]["cells"].items():
        kind = cell["type"]
        if kind in modules:
            path = prefix + instance
            yield path, kind
            yield from instances(modules, kind, path + ".")


def verify_ram_ports(module, depth, width):
    # After proc, each read or write port is a separate Yosys memory cell.
    ports = Counter()
    for cell in module["cells"].values():
        if cell["type"].startswith("$mem"):
            params = cell["parameters"]
            kind = cell["type"].removesuffix("_v2")
            port_depth = 1 << int(params["ABITS"], 2)
            ports[kind, port_depth, int(params["WIDTH"], 2)] += 1
    if ports != {("$memrd", depth, width): 1, ("$memwr", depth, width): 1}:
        name = module["attributes"]["hdlname"]
        raise ValueError(f"{name} expected 1R1W at {depth} x {width}, got {ports}")


def verify(config, modules, stats, btb_entries):
    params = modules[TOP]["parameter_default_values"]
    stream = config in STREAM
    lcd = config != "boot"
    expected_params = {
        "RESET_PC": 0,
        "ENABLE_LCD": lcd,
        "ENABLE_STREAM": stream,
        "ENABLE_TFT": config == "console-flash-stream-tft",
    }
    if any(int(params[key], 2) != value for key, value in expected_params.items()):
        raise ValueError(f"Expected the {config} hardware configuration")
    if btb_entries not in (0, 64, 256):
        raise ValueError(f"Unsupported branch_target_buffer={btb_entries}")
    macros = {row[1] for row in COMMON} | {BTB, "dual_clock_ram", "frame_palette"}
    paths = {}
    for path, kind in instances(modules):
        paths.setdefault(kind, []).append(path)
    queues = []
    for name, module in modules.items():
        attrs = module["attributes"]
        if "blackbox" in attrs or "whitebox" in attrs:
            raise ValueError(f"Unresolved module before memory exclusion: {name}")
        if re.search(r"/(xc7[-_]|xilinx/|uberddr3/|cells_(sim|xtra)[.]v)", attrs["src"], re.I):
            raise ValueError(f"Platform-specific source in {name}: {attrs['src']}")
        # Inspect the top as well as its children before synth lowers arrays
        # to registers and leaves num_memories at zero.
        if attrs["hdlname"] in macros:
            continue
        for array, memory in module.get("memories", {}).items():
            bits = memory["size"] * memory["width"]
            if bits > MAX_LOGIC_ARRAY_BITS:
                if stream and paths.get(name) == [RX_QUEUE[0]]:
                    queues.append(
                        (RX_QUEUE[0], attrs["hdlname"], array, memory["size"], memory["width"])
                    )
                    continue
                raise ValueError(
                    f"Undeclared array {attrs['hdlname']}.{array} has {bits} bits, "
                    f"limit {MAX_LOGIC_ARRAY_BITS}. Declare a memory macro."
                )

    if stream:
        if queues != [RX_QUEUE]:
            raise ValueError(f"Expected one stream RX queue {RX_QUEUE}, got {queues}")
        print("console.receive 256 x 8 bits counted as logic")
    expected = COMMON
    if lcd:
        frame = "video.with_stream.frame." if stream else "video.with_lcd.display."
        expected += (
            (frame, "dual_clock_ram", 1, 1, 16384, 32),
            (frame, "frame_palette", 1, 2, 256, 16),
        )
    if stream:
        expected += PACKETS
    if btb_entries:
        # Word PC tag, one direction bit and a word target.
        index_bits = btb_entries.bit_length() - 1
        width = 30 - index_bits + 1 + 30
        expected += (("processor.core.with_btb.predictor.bank", BTB, 1, 1, btb_entries, width),)
    observed = Counter()
    types = Counter()
    bits = 0
    for path, kind in instances(modules):
        module = modules[kind]
        macro = module["attributes"]["hdlname"]
        if macro not in macros:
            continue
        arrays = [(m["size"], m["width"]) for m in module.get("memories", {}).values()]
        for prefix, label, _, banks, depth, width in expected:
            matches = path.startswith(prefix) if prefix.endswith(".") else path == prefix
            if label == macro and matches:
                if arrays != [(depth, width)] * banks:
                    raise ValueError(f"{path} expected {banks} x {depth} x {width}, got {arrays}")
                if macro in (BTB, "dual_clock_ram"):
                    verify_ram_ports(module, depth, width)
                observed[prefix, macro] += 1
                types[kind] += 1
                bits += sum(size * width for size, width in arrays)
                break
        else:
            raise ValueError(f"Unexpected {macro} at {path} in {config}")
    for prefix, macro, count, banks, depth, width in expected:
        actual = observed[prefix, macro]
        if actual != count:
            raise ValueError(f"{prefix} {macro} expected {count} instances, got {actual}")
        print(f"{prefix.rstrip('.')} {macro}  {count} x {banks} x {depth} x {width} bits")

    if set(stats["modules"]) != {"\\" + TOP}:
        raise ValueError(f"Unflattened modules: {list(stats['modules'])}")
    top = stats["design"]
    if top["num_memories"] or top["num_processes"]:
        raise ValueError("Storage or processes remain outside the declared macros")
    cells = top["num_cells_by_type"].copy()
    for kind, count in types.items():
        actual = cells.pop(kind, 0)
        if actual != count:
            raise ValueError(f"{kind} expected {count} black boxes, got {actual}")
    cells.pop("$scopeinfo", None)
    unexpected = [kind for kind in cells if not re.fullmatch(r"\$_[A-Z0-9_]+_", kind)]
    if unexpected or not cells:
        raise ValueError(
            f"Expected generic Yosys logic and declared memories only, got {unexpected}"
        )
    print(
        f"{config}  {sum(types.values())} macros, {bits:,} bits, {sum(cells.values()):,} logic cells"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", choices=("boot", "lcd-boot", *STREAM))
    parser.add_argument("hierarchy", type=Path)
    parser.add_argument("stats", type=Path)
    parser.add_argument("btb_entries", type=int)
    args = parser.parse_args()
    try:
        hierarchy = json.loads(args.hierarchy.read_text())
        stats = json.loads(args.stats.read_text())
        verify(args.config, hierarchy["modules"], stats, args.btb_entries)
    except (KeyError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
