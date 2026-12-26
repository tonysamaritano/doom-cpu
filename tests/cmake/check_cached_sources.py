"""Audit the portable LCD system's transitive RTL sources before synthesis."""

from pathlib import Path
import re
import sys

RTL = Path(__file__).resolve().parents[2] / "rtl"
# Historical public names are also identifiers in constraints and timing reports.
LEGACY_NAMES = set(
    "arty_boot_rom arty_cache arty_cache_bank arty_cache_ddr arty_cache_lane arty_cache_tags "
    "arty_game_soc arty_graphics arty_lcd arty_palette arty_perf arty_snapshot".split()
)
BOARD = re.compile(
    r"\b(?:arty_\w+|xc7\w+|BUFG\w*|PLL\w*|MMCME\w*|GFX_DIVIDE|CLKIN1_PERIOD|clk100)\b"
)


def check(source):
    path = source.resolve()
    if not path.is_relative_to(RTL) or path.is_relative_to(RTL / "boards"):
        sys.exit(f"Platform source in cached SoC: {path}")
    code = re.sub(r"//[^\n]*|/\*.*?\*/", "", path.read_text(), flags=re.DOTALL)
    symbols = set(BOARD.findall(code)) - LEGACY_NAMES
    if symbols:
        sys.exit(f"Board-specific references in {path.name}: {sorted(symbols)}")


if __name__ == "__main__":
    for source in sys.argv[1:]:
        check(Path(source))
