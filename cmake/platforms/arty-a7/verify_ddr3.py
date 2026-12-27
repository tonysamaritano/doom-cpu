"""Inspect the Arty bank and PLL features actually emitted by openXC7."""

import math
from pathlib import Path
import re
import sys


def check_flash_clock(features):
    tiles = [f.split(".")[0] for f in features if f.endswith(".STARTUP.USRCCLKO_CONNECTED")]
    if len(tiles) != 1 or not all(
        any(f.startswith(f"{tiles[0]}.CFG_CENTER_STARTUP_{pin}.") for f in features)
        for pin in ("USRCCLKO", "USRCCLKTS")
    ):
        raise ValueError("Expected one routed STARTUPE2 flash clock and output enable")


def check_io(fasm, clocks=None, flash=False):
    features = set(fasm.splitlines())
    if {f for f in features if ".VREF." in f} != {"HCLK_IOI3_X146Y78.VREF.V_675_MV"}:
        raise ValueError("Expected a 675 mV internal reference on bank 34")
    pads = {f for f in features if re.match(r"RIOB33_(?:SING_)?X57Y[5-9][0-9]\.", f)}
    if sum(f.endswith(".SSTL135.DRIVE.I_FIXED") for f in pads) != 48:
        raise ValueError("Expected 48 SSTL135 drivers")
    if sum(f.endswith(".IN_TERM.UNTUNED_SPLIT_50") for f in pads) != 20:
        raise ValueError("Expected 50 ohm termination on 16 data and 4 strobe pins")
    if {f for f in pads if f.endswith(".OUT_DIFF")} != {
        f"RIOB33_X57Y{y}.OUT_DIFF" for y in (57, 81, 93)
    }:
        raise ValueError("Expected differential CK and both DQS pairs")
    check_plls(features, clocks)
    if flash:
        check_flash_clock(features)
    print("Verified Arty DDR3L bank 34, CK/DQS pairs, terminations and PLL outputs")


def clock_matches(pll, name, divider, taps=0):
    # The fractional phase alone cannot distinguish 90 from 210 degrees
    # on a /3 output. Check whole VCO cycles and the half-cycle edge too.
    expected = {
        f"{name}_CLKOUT1_OUTPUT_ENABLE[0]",
        f"{name}_CLKOUT1_HIGH_TIME[5:0] = 6'b{divider // 2:06b}",
        f"{name}_CLKOUT1_LOW_TIME[5:0] = 6'b{(divider + 1) // 2:06b}",
        f"{name}_CLKOUT1_PHASE_MUX[2:0] = 3'b{taps:03b}",
        f"{name}_CLKOUT2_DELAY_TIME[5:0] = 6'b000000",
    }
    if divider % 2:
        expected.add(f"{name}_CLKOUT2_EDGE[0]")
    return {feature for feature in pll if feature.startswith(name + "_")} == expected


def divider_for(mhz):
    if 0 < mhz <= 500:
        divider = round(1000 / mhz)
        if 2 <= divider <= 126 and math.isclose(1000 / divider, mhz, rel_tol=2**-23):
            return divider
    raise ValueError(f"Expected an integer divisor of 1 GHz, got {mhz} MHz")


def check_plls(features, clocks=None):
    # A feature from a different tile must never complete a partial PLL.
    tiles = {}
    for feature in features:
        tile, separator, setting = feature.partition(".PLLE2_ADV.")
        if separator:
            tiles.setdefault(tile, set()).add(setting)

    def take_pll(multiplier):
        matches = [
            tile
            for tile, pll in tiles.items()
            if "DIVCLK_DIVCLK_NO_COUNT[0]" in pll and clock_matches(pll, "CLKFBOUT", multiplier)
        ]
        if len(matches) != 1:
            raise ValueError(f"Expected one {multiplier}x PLL multiplier on a 100 MHz reference")
        return tiles.pop(matches[0])

    # The 1 GHz PLL uses eighth-cycle phase taps. Six taps give 750 ps,
    # one quarter of a memory clock. The UI and IDELAY clocks are /12 and /5.
    ddr = take_pll(10)
    dividers = [12, 3, 5, 3]
    if clocks is not None:
        expected = {"clk", "cpu_clk", "gfx_clk"}
        if "mii_rx" in clocks or "mii_tx" in clocks:
            if (
                clocks.get("mii_rx") != 25
                or clocks.get("mii_tx") != 25
                or clocks.get("gfx_clk") != 25
            ):
                raise ValueError("MII requires both PHY clocks and a 25 MHz reference")
            expected.update(("mii_rx", "mii_tx"))
        if clocks.keys() != expected or divider_for(clocks["clk"]) != 12:
            raise ValueError(f"Unexpected Arty DDR3 clock configuration {clocks}")
        if clocks["cpu_clk"] == 65:
            # Output 4 feeds a buffered 100 MHz reference to the second PLL.
            dividers.append(10)
            if not clock_matches(take_pll(13), "CLKOUT0", 20):
                raise ValueError("CPU PLL output 0 has incorrect divider or phase")
        else:
            dividers.append(divider_for(clocks["cpu_clk"]))
        dividers.append(divider_for(clocks["gfx_clk"]))
    if tiles:
        raise ValueError(f"Unexpected PLLs in {sorted(tiles)}")
    for output, divider in enumerate(dividers):
        if not clock_matches(ddr, f"CLKOUT{output}", divider, 6 if output == 3 else 0):
            raise ValueError(f"DDR3 PLL output {output} has incorrect divider or phase")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "flows/xc7"))
    from verify import parse_clocks

    check_io(
        Path("design.fasm").read_text(),
        parse_clocks(sys.argv[1:]) if len(sys.argv) > 1 else None,
        flash="flash_cs_n" in Path("combined.xdc").read_text(),
    )
