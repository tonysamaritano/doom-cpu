"""Configure the storage operating point without downloading any FPGA tools."""

from pathlib import Path
import subprocess
import sys


def reject(command, reason):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if not result.returncode or reason not in result.stdout:
        raise AssertionError(f"Expected {reason!r}, got {result.stdout}")


def check(path, *settings):
    text = path.read_text()
    for setting in settings:
        if setting not in text:
            raise AssertionError(f"Missing {setting!r} in {path}")


def main(build, cmake, cc, cxx):
    source = Path(__file__).resolve().parents[2]
    reject(
        [
            cmake,
            "-DCACHED_CPU_HZ=66666667",
            "-P",
            source / "cmake/designs/CachedTiming.cmake",
        ],
        "Unsupported CACHED_CPU_HZ",
    )
    subprocess.run(
        [
            cmake,
            "-G",
            "Ninja",
            "-S",
            source,
            "-B",
            build,
            f"-DCMAKE_C_COMPILER={cc}",
            f"-DCMAKE_CXX_COMPILER={cxx}",
            "-DCACHED_CPU_HZ=66600000",
            "-DDOOM_CPU_MEDIA=OFF",
            "-DDOOM_CPU_NUTTX_TESTS=OFF",
            "-DDOOM_CPU_TBT_LAUNCHER=ON",
        ],
        check=True,
    )
    targets = build / "targets"
    check(
        targets / "nuttx-arty-a7-100t-boot-storage/generated/rd32_soc.h",
        "IRQ_TIMER_HZ (66600000)",
        "IRQ_UART_CLKS_PER_BIT (133)",
    )
    check(
        targets / "arty-storage-tft-synth/synth.ys",
        "-chparam CPU_HZ 66600000",
        "scratchpad -set synth_xilinx.abc9.W 850",
    )
    check(targets / "arty-storage-tft-synth/config-defines.v", "`define ARTY_CPU_MMCM 1")
    commands = (build / "build.ninja").read_text().splitlines()
    if not any("arty-a7-100t-storage-tft" in line and "--seed 6 " in line for line in commands):
        raise AssertionError("Storage route must use the qualified seed")
    check(
        build / "build.ninja",
        "cpu_clk=66.6 gfx_clk=25 mii_rx=25 mii_tx=25",
        "-DCACHED_CPU_HZ:STRING=66600000",
    )
    # A host-only checkout provides setup instructions in place of the
    # launcher build rules. Both configurations check the clock above.
    if (source / "third_party/doomgeneric/doomgeneric/doomgeneric.c").is_file():
        check(build / "build.ninja", r"TBT_MHZ=\"66.6\"")
    else:
        check(build / "build.ninja", "git submodule update --init third_party/doomgeneric")
    reject(
        [cmake, "--build", build, "--target", "arty-a7-100t-power-tft"],
        "Only storage-tft supports 66.6 MHz",
    )


if __name__ == "__main__":
    main(Path(sys.argv[1]), *sys.argv[2:])
