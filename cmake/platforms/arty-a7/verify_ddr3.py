"""Inspect the Arty bank and PLL features actually emitted by openXC7."""

from pathlib import Path
import re


def check_io(fasm):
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
    # The 1 GHz PLL uses eighth-cycle phase taps. Six taps give 750 ps,
    # one quarter of a memory clock. The UI and IDELAY clocks are /12 and /5.
    pll = {f.split(".PLLE2_ADV.")[1] for f in features if ".PLLE2_ADV." in f}

    def clock_matches(name, divider, taps=0):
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

    if "DIVCLK_DIVCLK_NO_COUNT[0]" not in pll or not clock_matches("CLKFBOUT", 10):
        raise ValueError("Expected a 10x PLL multiplier on the 100 MHz reference")
    for output, divider in enumerate((12, 3, 5, 3)):
        if not clock_matches(f"CLKOUT{output}", divider, 6 if output == 3 else 0):
            raise ValueError(f"DDR3 PLL output {output} has incorrect divider or phase")
    print("Verified Arty DDR3L bank 34, CK/DQS pairs, terminations and PLL outputs")


if __name__ == "__main__":
    check_io(Path("design.fasm").read_text())
