# Working on doom-cpu

## Build architecture

The root [CMakeLists.txt](CMakeLists.txt) registers the supported combinations of **design, configuration, and flow**. Pong currently uses the `default` configuration. RTL and simulator code are process-independent. A platform enters the build when synthesis maps the RTL to standard cells.

| Public target | Inputs and result |
|---|---|
| `risc-doom-core-sim` | Verilator builds the integrated base CPU for directed and randomized program regressions. |
| `pong-sim` | Verilator builds one model shared by the C++ regressions and the macOS Metal frontend. `pong` is a compatibility alias. |
| `pong-nangate45-synth` | Yosys maps the same configured RTL to Nangate45. OpenROAD links the exported netlist against the Liberty and LEFs. |
| `pong-nangate45` | Consumes the checked synthesis target, places and routes it, reopens the DEF, and packages it with the exact LEFs used. |

Use the default Ninja/Clang preset. Put outputs under `build/targets/<target>/`, shared downloads under `build/downloads/`, and installed tools under `build/toolchain/`. All build work belongs under the ignored `build/` tree. Local plans and reviews go in the ignored `.plans/` directory, not `docs/`.

The base CPU uses the same physical flow. Build `risc-doom-core-nangate45` for the routed DEF and matching LEFs, or `risc-doom-core-nangate45-synth` for the mapped netlist.

## Extend the build

- **Design or configuration.** Follow [Pong.cmake](cmake/designs/Pong.cmake). Declare sources, headers, include directories, and block dependencies once with `doom_cpu_add_rtl_block`. Use `doom_cpu_add_design` for the top and harness directories, and `doom_cpu_add_design_config` for defines and top-level parameters. The simulation sub-build loads the manifest independently, so include any prerequisite block declarations from that manifest.
- **Target.** Register each supported combination explicitly at the root. Use `doom_cpu_add_simulation` for a simulator and `doom_cpu_add_synthesis` for a mapped netlist. Pass that synthesis target to `doom_cpu_add_physical`. This carries its design, config, platform, netlist, and link report into routing. Include a named variant in its target name when multiple configurations are exposed.
- **Platform.** Use [Platform.cmake](cmake/platforms/Platform.cmake) to register a pinned asset manifest with SHA-256 hashes and ordered LEFs. Keep cell mappings and physical technology settings alongside the manifest, as in [nangate45](cmake/platforms/nangate45/). Keep the clock constraint and design floorplan with the design. Shared Yosys and OpenROAD algorithms belong in [cmake/flows/](cmake/flows/).
- **Memory macro.** Declare a module that a platform replaces with a hard RAM using `doom_cpu_add_memory_macro` beside its block, as in [InstructionCache.cmake](cmake/designs/InstructionCache.cmake). Bind it to a platform's RAM with `doom_cpu_bind_memory_macro`, so mapped synthesis applies the binding to every design that uses it. Logic estimates blackbox declared macros and report their bits separately.
- **Dependencies.** Declare the actual files each stage consumes and produces. A constraint change should reroute without resynthesizing. Repackaging the viewer bundle should reuse the route. Building a simulator should never require Docker or platform data.

## RISC-DOOM execution and extensions

- Fetch, load/store, and memory adapters follow the [memory interface contract](docs/architecture/memory.md). Keep request acceptance, response delivery, and instruction consumption distinct when integrating pipeline stages.
- Every CPU configuration shares one base ALU. Decode an instruction into a unit selection and an operation local to that unit. Different units may reuse the same internal operation number. Keep these numbers independent of the [ISA encoding](docs/isa/risc-doom.md).
- The integrated decoder selects the execution path using the configured features. M and `d.fixmul`/`d.fixdiv` use the arithmetic path selected by the multiplier and divider knobs. The default issues iterative requests from MEM. The pipelined multiplier forwards from MEM and the 19-stage divider carries in-order metadata beside each result. `d.spot` forwards from EX, and `d.lbux` uses the ordered LSU. The core owns destination registers, writeback, PC and trap state. See the [integrated core](rtl/cores/risc_doom/risc_doom_core.v).
- MEM retains at most one iterative arithmetic request. On a clock edge with `ext_valid && ext_ready`, the unit captures the operands and the core holds the instruction until `ext_done`. Shared reset cancels the request on both sides and suppresses stale writeback.
- Run the same base regressions on every CPU configuration. For each extension instruction, test the same raw encoding with the feature enabled and disabled in the decoder. The disabled case must take the illegal-instruction trap without register or memory writeback. Build the relevant block and integrated core simulators before running `ctest --preset default -R '^risc_doom\.'`. Examples include `risc-doom-core-sim`, `risc-doom-core-rd32im-sim`, and `risc-doom-core-rd32imd-sim`. Use `check-project` to build all registered suites. Select features in design configurations so simulation and synthesis can use the same configuration on any platform.

## Micro-architecture knobs and ladders

A knob is a timing-only core choice, such as forwarding or branch prediction. It never changes firmware, LLVM features or the interpreter. Declare it once with `doom_cpu_add_core_microarch` in [RiscDoomCore.cmake](cmake/designs/RiscDoomCore.cmake), with its values, the default that reproduces the shipping core, and any required block. Core profiles select values with `MICROARCH knob=value`. Every profile emits every knob as a valued `RISC_DOOM_UARCH_*` define. The RTL uses the macro without a fallback, so the default lives only in the registry.

- Implement a degraded mode as a local `generate` branch or tied-off term in the module that owns the behaviour, never as a parallel module.
- `doom_cpu_add_core_ablations(rd32imd)` derives one RTL-only profile per non-default knob value. Each distinct core configuration, including ladder rungs, gets the core regressions and proofs once. Tests and coverage exclusions read `TEST_UARCH_*` values, not configuration names.
- A ladder in [RiscDoomLadders.cmake](cmake/designs/RiscDoomLadders.cmake) applies knob steps cumulatively, from `START` to its base profile. Each rung has a Doom runner and Nangate45 and xc7-estimate synthesis targets. The final step must resolve exactly to the base.
- Build `sweep-microarch-history` to run one ROM on every rung. It refuses rungs whose frame hashes or retired counts differ, and writes clocks/frame, CPI and area to `build/targets/sweep-microarch-history/table.md`. Numbers depend on rung order: each step is measured on top of the earlier ones.

Build `risc-doom-core-proof` to rerun the Yosys induction checks for in-order control and precise traps. The pipeline proof drives the real decoder with arbitrary instruction words and supplies arbitrary register operands. The end-to-end simulation tests exercise the real fetch and register file.

## Die films and video graphics

Camera and renderer control for video shots is scripted: see the `die-film` skill ([.claude/skills/die-film/SKILL.md](.claude/skills/die-film/SKILL.md)). Every key a shot can set is declared once in [shot-keys.js](tools/viewer/shot-keys.js) and listed in [shot-keys.md](docs/architecture/shot-keys.md). Shots with unknown keys fail to build.

## Run and verify

Use `check-project` for the integration gate after initializing both submodules. It builds simulator test providers from their design manifests before CTest discovery. For new firmware or Doom regression inputs, attach the build prerequisites to `firmware-test-inputs` (interpreter), `rtl-firmware-test-inputs` (RTL), or `doom-test-inputs` so focused and project-wide checks use the same products.

Keep synthesizable Verilog in `rtl/`, portable C libraries in `src/`, firmware entry points and board support in `firmware/`, host frontends in `sim/`, and RTL regressions in `tests/rtl/`. Run `tools/scripts/format check` for C-family and RTL changes; use `fix` to apply the repository style.

The functional interpreter lives in `sim/interpreter/` and the Verilator SoC harness in `sim/rd32i/`. Their shared ROM loader, UART line observer, SPI LCD and display code live in `sim/common/`. Keep instruction execution independent of peripheral registers. The CPU can recognize a stable polling loop, but the bus owns whether a read has side effects and how far devices can advance. Verify new shortcuts against single stepping and keep the pin-level RTL runner as the independent reference.

Build `pong-sim` before running `ctest --preset default -R pong`. The suite covers video, controls, rallies, and scoring. The merged coverage report is `build/targets/pong-sim/tests/coverage/report.txt`. The Metal smoke test needs a macOS GPU.

For physical changes, build `pong-nangate45`. Check `openroad-verify.log` and `drc.rpt` in its target directory. The build requires complete routing, zero detailed-router violations, valid placement, and connected supply grids. The viewer ZIP contains one DEF and two LEFs.

## Arty A7-100T and xc7

Start with the [SoC map and clock domains](docs/architecture/arty-a7-soc.md). The default preset supports these checks without a board.

| Target | What it checks |
|---|---|
| `check-rtl-ci` | All eligible simulation suites including CPU profiles, ladder and coverage, SoC and chip lint, FIFO, cache, graphics, TP0, TP1, local adapter, address decode, fetch and core proofs. No submodules or Docker. |
| `check-arty-ci` | Both board lints, boot handshake, data accesses, local TP0 and TP1 trap ordering, headless and LCD address boundaries, LCD bars, both reset controls and both generic memory checks. Requires the LLVM fork and the pinned DDR sources. |
| `check-host` | UART and receipt handling using host fixtures, alongside the other host suites. |
| `arty-boot-logic-estimate`, `arty-lcd-boot-logic-estimate` | Generic Yosys logic around the [cached system memories](docs/architecture/arty-a7-soc.md#portable-memory-boundary). Run `ctest --preset default -R '^synthesis[.]cached[.]'` after building both. These use the linked boot ROM and require LLVM. |
| `benchmark-arty-demo1-tp1` | TP1 clocks and retirement for frames 2–40. Compare both totals before drawing conclusions from a frequency change. |
| `benchmark-arty-demo1-tp1-full`, `benchmark-arty-lcd-demo1-full` | [Timed Verilator runs](docs/architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) check all 5,026 native digests and report frame times. Replace `-full` with `-short` for the first 256 frames of the same replay. |
| `check-arty-lcd-demo1` | Three DEMO1 digests and all 57,600 first-frame pixels decoded at SPI pins. Both game targets need the [Doom inputs](docs/architecture/arty-a7-demo1.md#reproduce-without-hardware). |

The [cached hardware map](cmake/designs/ArtyGameMap.cmake) and [port definitions](cmake/designs/CachedWindows.cmake) generate `cached_windows.vh`. Register cached hardware with `doom_cpu_add_soc_hardware` and attach firmware with `doom_cpu_add_soc_view` in the [SoC manifest](cmake/designs/ArtyGameSoc.cmake). Use a slice for a linker allocation and an alias for a different name for the same bytes. The generic interpreter only accepts local memory systems.

The root [bitstream declarations](CMakeLists.txt) select placement seeds and clocks per image. `arty-game-synth` and `arty-lcd-synth` produce the two game netlists. Build `arty-a7-100t-game` for headless or `arty-a7-100t-lcd` for the panel. Bring-up targets include `arty-a7-100t-lights`, `arty-a7-100t`, `arty-a7-100t-pixels`, `arty-a7-100t-tp1` and `arty-a7-100t-ddr3`. The [xc7 flow](cmake/flows/Xc7.cmake) runs Yosys and openXC7, combines the [base, DDR and optional LCD constraints](cmake/platforms/arty-a7/), checks DDR I/O placement, then verifies timing, crossings and decoded configuration frames. Keep platform primitives out of portable IP.

For game images require CPU 65, DDR controller 83⅓ and graphics 25 MHz. Inspect `route.json` and `route.log` under the target directory. Change `SEED` on the specific bitstream declaration to compare placements of the same netlist. Record misses as well as passes. Keep clock requirements and crossing checks intact. An xc7 area estimate cannot establish routed timing.

Consult the [board results ledger](docs/results/arty.md) before comparing runs. Match the configuration digest, guest digest and mode. Preserve hardware archives before replacing old builds. The [loader](tools/arty/bringup.py) programs volatile FPGA SRAM and can overwrite DDR. Run it only with the operator's approval. Use `--ask-panel` for a human observation. A UART verification cannot establish panel visibility.

## Offline inputs and Docker

The Nangate45 targets verify cached assets on demand. To seed the cache from a local mirror, configure with `-DDOOM_CPU_NANGATE45_SOURCE_DIR=/path/to/nangate45`; use the upstream `lib/` and `lef/` layout.

OpenROAD runs through the shared [runner](cmake/flows/openroad/runner.py). It checks the active Docker daemon and verifies the local tag against the pinned digest, then runs with networking disabled. For a new machine, provision the image once while online:

```sh
image=ghcr.io/librelane/librelane
digest=sha256:f91b21d75f79871f9ccf37451020b5d2f7b3236881a997ff709c561e8280a30f
docker pull "$image@$digest"
docker tag "$image@$digest" "$image:3.0.14"
```

For a native OpenROAD installation, configure with `-DDOOM_CPU_OPENROAD_EXECUTABLE=/absolute/path/to/openroad`. Keep Docker checks at execution time and preserve the single-job routing pool.

## RD32I assembler and firmware

The LLVM fork in `toolchain/llvm-project` owns the RD32I MC target and its lit tests in `llvm/test/MC/RD32I/`. Configure from the root and build `llvm-mc` for the assembler or `check-rd32i-mc` for the LLVM regressions. Keep LLVM outputs under `build/toolchain/llvm/`. Use `main-risc-doom` for development on the fork. The parent repository pins the tested fork commit.

Build portable C libraries as native static targets and register them with `doom_cpu_add_firmware_library` to compile the same sources for RD32I. Firmware images select the target archive through `LIBRARIES`. Native tests live in `tests/software/`.

Target programs live in `firmware/examples/`, and test-only programs and UART expectations in `tests/firmware/`. The base runtime in `firmware/runtime/` sets up the stack, initializes SRAM and calls `main`. Its ROM linker script reserves at least 2 KiB of SRAM for the stack. This is a static link budget. Actual stack depth depends on the call chain. The platform directory owns UART console selection and libc hooks.

Build `rd32-interpreter` for the functional runner and a firmware target such as `hello-world-c` for its ELF and raw ROM. The interpreter derives its board map and M gate from the resolved SoC profiles. `check-firmware` builds and runs the fast suite. `ctest --preset default -L '^firmware$'` replays its prebuilt ROMs. `check-rtl-firmware` exercises the Verilator runners and hardware timing. Declare public images in [firmware/Images.cmake](firmware/Images.cmake) and test images in [tests/firmware/Images.cmake](tests/firmware/Images.cmake) with `doom_cpu_add_firmware_image`. Each declaration owns the profile, startup, sources, link libraries and optional UART expectation. Keep application images independent of the simulator and of regression images. Keep public libc calls in integration tests compiled with the relevant builtin disabled when checking the linked implementation.

## SoC composition

The [CPU boundary](rtl/soc/risc_doom_system.v) owns the system core binding, address comparisons and early fault classification. Its port list stays fixed. The [local adapter](rtl/soc/risc_doom_soc.v) and [cached adapter](rtl/soc/arty_game_soc.v) own acceptance, response ordering and devices. Keep board clocks, PHY and pins outside this boundary.

The [SoC manifest](cmake/designs/RiscDoomSoc.cmake) combines a core profile with memory and peripheral instances. `rd32i-base` selects the RD32I core, 16 KiB of data SRAM at `0x10000000`, and `uart0` at `0x40000000` (eight bytes). Board pins belong to the board wrapper. Process assets belong to the physical platform.

- The `rd32im` core configuration selects the M decoder and iterative multiply/divide unit together. Build `risc-doom-core-rd32im-sim` to run the base and M program regressions, `risc-doom-muldiv-sim` for arithmetic and handshake tests, and `risc-doom-core-rd32im-proof` for decoder and controller proofs. The `rd32im-base-sim` SoC uses the base memory and peripheral map.
- A core profile lists its RTL blocks, compile-time defines and LLVM MC features (`MATTR`). Registration checks that each selected M or D feature has its RTL define and block, and derives the Clang architecture from the effective feature selection. Firmware uses the selected core for C, assembly, LLVM IR and target libraries. SoC profiles with the same peripherals may share a firmware `BSP`. Add execution features to the core profile so the peripheral profile can stay the same.
- Register an MMIO instance with its RTL block, base address, and size. Windows must be aligned powers of two and disjoint in each selected profile. Wire each new instance once in [the SoC top](rtl/soc/risc_doom_soc.v), using its `ENABLE_<ID>`, `<ID>_BASE`, and `<ID>_MASK` parameters. Disabled instances must elaborate without their IP sources.
- To extend a profile, pass the existing peripheral list followed by the added instances to `doom_cpu_add_soc_config`. Simulation and synthesis resolve the same source list and parameters. Attach a firmware harness to a simulation with `APP`; the hardware design is independent of the chosen ROM.

The `rd32imd-tp-index-bench` SoC adds the `tp0` texel pipeline at `0x40000040`. The `sram_arbiter` gives the CPU, TX DMA and tp0 descending priority and returns each read response to its requester. Build `check-doom-index-rd32imd-tp` for the tp0 gameplay regression. After building `doom-test-inputs`, run `ctest --preset default -R '^doom[.]index[.]receipt-parity'` to check the indexed benchmark profiles. The receipts pin the native frame hashes for frames 1–40 and the clock and retirement intervals for frames 2–40. The tp0 receipt also pins the engine and SRAM grant counters.

The `rd32imd-tp1-index-bench` profile runs the same RD32IMD core with TP1 wall and visplane setup. Build `check-doom-index-rd32imd-tp1` for gameplay and `benchmark-doom-index-rd32imd-tp1` for pixel, setup, fence and backpressure measurements. The [texel pipeline interface](docs/architecture/texel-pipeline.md) describes ordering and SRAM lifetimes.

Select the stack memory with `STACK_REGION` in the SoC profile. Firmware includes generated `soc.inc` for instance bases, sizes, and the one-past-end stack pointer. Select the shared fetch/data ROM with `ROM_REGION`. Firmware builds generate `memory.ld` from the selected ROM and stack SRAM. Data loads have priority on the external ROM port, which takes byte offsets relative to the ROM base. ROM stores are acknowledged and discarded. SRAM contents are unspecified at startup and persist across CPU reset.

Build `check-rd32i-codegen`, `check-rd32i-clang`, `check-rd32i-link` and `check-rd32i-mc` for fork-specific LLVM tests. Use the [integer calling convention](docs/isa/risc-doom.md#integer-calling-convention) for assembly that calls generated code. For execution regressions, exercise the published ABI and the linked archives on the simulated hardware.

The indexed Doom benchmark builds the pinned DoomGeneric engine and embeds the original Doom v1.9 shareware IWAD. Sources and build rules live in `firmware/examples/doomgeneric/`. Use `check-doom-index` for RD32IM and `check-doom-index-rd32i` for RD32I. The corresponding `benchmark-doom-index` targets exercise the longer DEMO1 run.
