# doom-cpu

<img src="assets/logos/risc-heavy-v2.png" alt="RISC-DOOM" width="480">

RISC-DOOM is a 32-bit CPU and system-on-chip built to run Doom. It has a [five-stage core](docs/architecture/rd32imd-core.md) with optional multiply, divide and fixed-point instructions, and a [texel pipeline](docs/architecture/texel-pipeline.md) that draws walls and floors.

The [Arty A7-100T](docs/architecture/arty-a7-soc.md) played all 5,026 frames of shareware DEMO1 at [42.58 FPS](docs/results/arty.md#demo1-on-2026-12-25) in fast LCD mode, measured over UART. The processor also runs in simulation and maps to ASIC standard cells. Board clocks, pins and memory interfaces live outside the core.

The [NuttX console](firmware/nuttx/README.md#arty-bring-up) boots over UART on the Arty. NuttShell [launched E1M1 on the board](docs/results/arty.md#nuttx-over-uart). In simulation, scripted controls play the level and quit back to the prompt. The [headless comparison](docs/results/nuttx.md#headless-demo1-throughput) measures the cost against bare TP1.

The [storage launcher](firmware/nuttx/README.md#playing-from-the-library) runs DOOM and Heretic as separate NuttX tasks. Both use TP1 and the same display, controls and SD card. Supply your own Heretic IWAD.

## Quick start

You need Git, CMake 3.28 or newer, Ninja, Clang with C++20, GNU Make, Bison and Python 3. On macOS, install the Xcode Command Line Tools.

```sh
git clone https://github.com/tonysamaritano/doom-cpu.git
cd doom-cpu
cmake --preset default
cmake --build --preset default --target rd32-interpreter-test doom-poc-test
ctest --preset default -R '^(interpreter[.]isa[.]rd32i-base|doom_poc[.]wall_column)$'
```

Both tests should pass. They need no submodules or downloads.

Next, test the Verilog CPU. The first build compiles a pinned Verilator under `build/`.

```sh
cmake --build --preset default --target risc-doom-core-sim
ctest --preset default -R '^risc_doom\.core\.(programs|random|coverage)$'
```

## Pick a task

| I want to | Start here |
|---|---|
| Understand the design | [Architecture guide](docs/architecture/README.md) |
| Run Doom in simulation, or build firmware | [Simulation guide](docs/guides/simulate.md) |
| Change the CPU, a peripheral or a SoC | [Extension guide](docs/guides/extend.md) |
| Move the SoC to another FPGA | [Portability contract](docs/architecture/portability.md) |
| Boot NuttShell and launch E1M1 over UART | [Arty console](firmware/nuttx/README.md#arty-bring-up) |
| Run on the Arty board | [Arty setup](docs/architecture/arty-a7-e1m1.md#run-on-hardware) |
| Build or view a chip layout | [Physical design guide](docs/guides/physical.md) |
| Look up an instruction | [ISA](docs/isa/risc-doom.md) |
| See measured results | [Board results](docs/results/arty.md), [pipeline steps](docs/results/pipeline-ladder.md) and [fault trials](docs/results/regression-faults.md) |

## Pick a check

Run each with `cmake --build --preset default --target <name>`. None needs a board.

| Target | What it checks | Extra inputs |
| --- | --- | --- |
| `check-host` | Tools, interpreter, fixtures and viewer | Node.js 20 for media |
| `check-rtl-ci` | Standalone RTL suites, lint, coverage and registered proofs | Pinned tools built on first use |
| `check-mapped-cores` | Directed and randomized programs on RD32I and RD32IMD cell netlists | Nangate45 files fetched on demand |
| `check-guest-ci` | Firmware and board regressions, full interpreted DEMO1, E1M1, cached timing and BTN0 | Both submodules, PyYAML, the game inputs and `libatomic` on Linux |
| `check-project` | Integration tests including the compiler suites | Both submodules, PyYAML and the game inputs |
| `check-rd32i-{mc,link,codegen,clang}` | One LLVM suite | LLVM submodule |
| `check-doom-index[-<profile>]` | Indexed game regression for a [local SRAM profile](docs/guides/simulate.md#doom) | Both submodules and the game inputs |
| `check-arty-a7[-<image>]` | Bring-up checks for a selected image | LLVM and board tools for that image |
| `check-rd32-interpreter`, `check-firmware`, `check-rtl-firmware` | Focused interpreter or firmware runs | LLVM for firmware |
| `check-nuttx` | Verify the [NuttX port](firmware/nuttx/README.md), staged sources and configuration | Opt-in download on first use |
| `check-nuttx-telnet` | Exercise the [Ethernet shell](firmware/nuttx/README.md#direct-ethernet-shell) and hardware counters over simulated MII | No board or host network setup |
| `check-nuttx-flash-net` | Boot the [network slot](firmware/nuttx/README.md#standalone-boot-and-recovery) over simulated SPI, verify fallback and reconnect over Ethernet | No board or host network setup |
| `check-nuttx-ci` | Run [NuttX checks](firmware/nuttx/README.md#ctest) including Ethernet, offline TFT boot, streaming and the optional [Home round trip](firmware/nuttx/README.md#home-during-play) in simulation | Configure with `-DDOOM_CPU_NUTTX_TESTS=ON`. Add `-DDOOM_CPU_TBT_LAUNCHER=ON` for Home. |
| `doom-stream`, `check-nuttx-doom-stream-live-rtl` | Build the [Ethernet client](firmware/nuttx/README.md#ethernet-game) or check two-way play and mirrored video at the MII and LCD pins | SDL2 for the client, NuttX and Verilator for the test |
| `arty-a7-100t-stream-tft`, `check-nuttx-doom-stream-live-tft-rtl` | Build the [parallel shield mirror](firmware/nuttx/README.md#parallel-tft-shield) or compare its pixels with Ethernet in simulation | OpenXC7 for the board image, NuttX and Verilator for the test |
| `check-nuttx-tbt-rtl` | Drive the [TBT launcher](firmware/nuttx/README.md#tbt-console) with simulated buttons and check the TFT, E1M1 and NuttShell | Configure with `-DDOOM_CPU_TBT_LAUNCHER=ON` |
| `check-nuttx-doom-walk-rtl` | Play and restart E1M1 through [simulated controls](firmware/nuttx/README.md#game-task) | NuttX and game inputs |
| `check-nuttx-doom-demo1-rtl` | Measure [headless DEMO1 throughput](firmware/nuttx/README.md#measure-demo1-in-simulation) on NuttX | NuttX and game inputs |
| `check-arty-ci` | Board logic, memory checks, reset, boot and LCD bars | LLVM and pinned DDR sources |
| `check-arty-demo1-firmware`, `check-doom-index-rd32imd-tp1` | All DEMO1 frames on the interpreter or 40 indexed frames on RTL | Both submodules and the game inputs |

The first four targets are the hosted suites. For narrower checks, see
[firmware and rendering](docs/guides/simulate.md), [the board SoC](docs/architecture/arty-a7-soc.md),
[the LCD](docs/architecture/arty-a7-lcd.md) and [the compiler](docs/guides/extend.md#change-the-compiler).

To set up the submodules and the Python package that the compiler build needs, run the following commands.

```sh
git submodule update --init
python3 -m venv build/venv
build/venv/bin/python -m pip install PyYAML
cmake --preset default -DDOOM_CPU_LIBC_PYTHON="$PWD/build/venv/bin/python"
```

## Find the source

| Folder | Holds |
|---|---|
| `rtl/` | Synthesizable Verilog. Only `rtl/boards/` and the DDR wrapper know the FPGA vendor |
| `sim/` | The interpreter, the Verilator harnesses and the host viewers |
| `firmware/`, `src/` | Target programs, board support and portable C libraries |
| `cmake/designs/` | What each design is made of |
| `cmake/flows/`, `cmake/platforms/` | How a design becomes a simulator, netlist or bitstream |
| `tests/` | Regressions, proofs and planted-fault controls |
| `tools/` | Board loader, layout viewer, film and analysis tools |

## Limits

- The instruction set is a draft and may change.
- Chip layouts use evaluation libraries. Making a real chip would need qualified memories, pads and foundry sign-off.
- The interpreter checks behavior. Use the timed RTL simulators for cycle counts and the board for hardware measurements.

## Contributing and licensing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before a pull request and [AGENTS.md](AGENTS.md) for the rules of the codebase.

RISC-DOOM code and RTL use the [MIT license](LICENSE). [Third-party notices](THIRD_PARTY.md) cover the GPL-licensed Doom and Heretic integrations, the toolchain and the physical libraries. Local Doom builds embed the shareware IWAD. Retail game data stays separate. This project is not affiliated with id Software or Bethesda.
