"""Exercise the cached memory checks with isolated changes to the real estimates."""

from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

from check_cached_estimate import BTB, TOP, instances, verify


def module(name):
    return next(m for m in modules.values() if m["attributes"]["hdlname"] == name)


class CachedEstimateTest(unittest.TestCase):
    def reject(self, message, entries=None):
        with redirect_stdout(StringIO()), self.assertRaisesRegex(ValueError, message):
            verify("lcd-boot", modules, stats, btb_entries if entries is None else entries)

    def test_btb(self):
        if not btb_entries:
            self.reject(f"{BTB} expected 1 instances, got 0", 64)
            return
        self.reject(f"Unexpected {BTB}", 0)
        self.reject(r"predictor\.bank expected 1 x", 256 if btb_entries == 64 else 64)
        bank = module(BTB)
        cells = bank["cells"]
        read = next(cell for cell in cells.values() if cell["type"].startswith("$memrd"))
        with patch.dict(cells, extra_read=read):
            self.reject(f"{BTB} expected 1R1W")
        kind = next(name for name, mod in modules.items() if mod is bank)
        with patch.dict(stats["design"]["num_cells_by_type"], {kind: 0}):
            self.reject("expected 1 black boxes, got 0")

    def test_undeclared_ram(self):
        # A live 256 x 32 RAM in the top adds 8,192 flops but no post-synth memories.
        top = modules[TOP]
        arrays = dict(top.get("memories", {}), undeclared={"size": 256, "width": 32})
        cells = stats["design"]["num_cells_by_type"]
        flops = {"$_DFFE_PP_": cells.get("$_DFFE_PP_", 0) + 8192}
        with patch.dict(top, memories=arrays), patch.dict(cells, flops):
            self.reject(r"Undeclared array cached_soc\.undeclared has 8192 bits")

    def test_nested_array_limit(self):
        starts = module("texel_setup")["memories"]["starts"]
        with patch.dict(starts, size=1801, width=1):
            self.reject(r"Undeclared array texel_setup\.starts has 1801 bits")

    def test_cache_swap(self):
        banks = module("line_cache")["cells"]
        with patch.dict(banks, instructions=banks["operands"], operands=banks["instructions"]):
            self.reject(r"cache\.(instructions|operands)\..* expected")

    def test_other_mutations(self):
        palette = modules["frame_palette"]
        cells = stats["design"]["num_cells_by_type"]
        for target, change, message in (
            (palette["memories"]["staging"], {"width": 8, "size": 512}, "expected 2 x 256 x 16"),
            (cells, {"texel_colormap_bank": 13}, "expected 14 black boxes"),
            (cells, {"RAMB36E1": 1}, "generic Yosys logic.*RAMB36E1"),
            (cells, {"unknown_ram": 3}, "generic Yosys logic.*unknown_ram"),
            (modules["cached_boot_rom"]["attributes"], {"blackbox": 1}, "Unresolved module"),
            (modules[TOP]["parameter_default_values"], {"RESET_PC": "1"}, "lcd-boot hardware"),
            (palette["attributes"], {"src": "path/xilinx/cells_sim.v:12"}, "Platform-specific"),
        ):
            with self.subTest(change=change), patch.dict(target, change):
                self.reject(message)


class StreamEstimateTest(unittest.TestCase):
    def reject(self, message):
        with redirect_stdout(StringIO()), self.assertRaisesRegex(ValueError, message):
            verify("console-flash-stream", stream, stream_stats, btb_entries)

    def test_queue(self):
        arrays = stream[paths["console.receive"]]["memories"]
        queue = next(iter(arrays.values()))
        with patch.dict(queue, size=512):
            self.reject("Expected one stream RX queue")
        with patch.dict(arrays, extra=queue):
            self.reject("Expected one stream RX queue")
        with patch.dict(arrays, {"renamed": queue}, clear=True):
            self.reject("Expected one stream RX queue")

    def test_packets(self):
        mac = stream[paths["with_net.mac"]]["cells"]
        with patch.dict(mac, rx_ram=mac["tx_ram"]):
            self.reject(r"mac\.rx_ram expected 1 x 2048 x 32")
        dma = paths["with_net.mac.with_dma.dma_ram"]
        with patch.dict(stream_stats["design"]["num_cells_by_type"], {dma: 1}):
            self.reject("expected 2 black boxes")


if __name__ == "__main__":
    hierarchy, synthesis = map(Path, sys.argv[1:3])
    btb_entries = int(sys.argv[3])
    modules = json.loads(hierarchy.read_text())["modules"]
    stats = json.loads(synthesis.read_text())
    stream = json.loads(Path(sys.argv[4]).read_text())["modules"]
    stream_stats = json.loads(Path(sys.argv[5]).read_text())
    paths = dict(instances(stream))
    unittest.main(argv=sys.argv[:1])
