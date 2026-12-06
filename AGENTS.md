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
- **Dependencies.** Declare the actual files each stage consumes and produces. A constraint change should reroute without resynthesizing. Repackaging the viewer bundle should reuse the route. Building a simulator should never require Docker or platform data.

## RISC-DOOM execution and extensions

- Fetch, load/store, and memory adapters follow the [memory interface contract](docs/architecture/memory.md). Keep request acceptance, response delivery, and instruction consumption distinct when integrating pipeline stages.
- Every CPU configuration shares one base ALU. Decode an instruction into a unit selection and an operation local to that unit. Different units may reuse the same internal operation number. Keep these numbers independent of the [ISA encoding](docs/isa/risc-doom.md).
- The optional integer execution port takes two operands and returns one result. The core owns the destination register, writeback, PC, and trap state. Future integer units can share this port through a selector. An extension requiring memory access needs a separate interface design.
- Allow one outstanding request. On a clock edge with `ext_valid && ext_ready`, the unit captures its operands and the core retains the destination. Issue stalls until the unit signals its single completion. Shared reset cancels the request on both sides and suppresses stale writeback. A base-only configuration ties `ext_supported` low. See [execution RTL](rtl/cores/risc_doom/risc_doom_execute.v).
- Run the same base regressions on every CPU configuration. For each extension instruction, test the same raw encoding with the feature enabled and disabled in the decoder. The disabled case must take the illegal-instruction trap without register or memory writeback. Build `risc-doom-lsu-sim`, `risc-doom-fetch-sim`, `risc-doom-regfile-sim`, `risc-doom-alu-sim`, `risc-doom-execute-sim`, `risc-doom-decode-sim`, `risc-doom-decode-extension-port-sim`, and `risc-doom-core-sim`, then run `ctest --preset default -R '^risc_doom\.'` to test the CPU blocks and integrated core. The decoder’s default configuration elaborates only the base path. Its extension-port configuration enables claims for reserved families 48–63; the testbench drives the claim interface. Select these features in design configurations so simulation and synthesis can use the same configuration on any platform.

Build `risc-doom-core-proof` to rerun the Yosys induction checks for in-order control and precise traps. The pipeline proof supplies arbitrary decode packets and operand values. The end-to-end simulation tests exercise the real fetch and register file.

## Run and verify

Use `check-project` for the integration gate after initializing both submodules. It builds simulator test providers from their design manifests before CTest discovery. For new firmware or Doom regression inputs, attach the build prerequisites to `firmware-test-inputs` (interpreter), `rtl-firmware-test-inputs` (RTL), or `doom-test-inputs` so focused and project-wide checks use the same products.

Keep synthesizable Verilog in `rtl/`, portable C libraries in `src/`, firmware entry points and board support in `firmware/`, host frontends in `sim/`, and RTL regressions in `tests/rtl/`. Run `tools/scripts/format check` for C-family and RTL changes; use `fix` to apply the repository style.

The functional interpreter lives in `sim/interpreter/` and the Verilator SoC harness in `sim/rd32i/`. Their shared ROM loader, UART line observer, SPI LCD and display code live in `sim/common/`. Keep instruction execution independent of peripheral registers. The CPU can recognize a stable polling loop, but the bus owns whether a read has side effects and how far devices can advance. Verify new shortcuts against single stepping and keep the pin-level RTL runner as the independent reference.

Build `pong-sim` before running `ctest --preset default -R pong`. The suite covers video, controls, rallies, and scoring. The merged coverage report is `build/targets/pong-sim/tests/coverage/report.txt`. The Metal smoke test needs a macOS GPU.

For physical changes, build `pong-nangate45`. Check `openroad-verify.log` and `drc.rpt` in its target directory. The build requires complete routing, zero detailed-router violations, valid placement, and connected supply grids. The viewer ZIP contains one DEF and two LEFs.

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

The [SoC manifest](cmake/designs/RiscDoomSoc.cmake) combines a core profile with memory and peripheral instances. `rd32i-base` selects the RD32I core, 16 KiB of data SRAM at `0x10000000`, and `uart0` at `0x40000000` (eight bytes). Board pins belong to the board wrapper. Process assets belong to the physical platform.

- The `rd32im` core configuration selects the M decoder and iterative multiply/divide unit together. Build `risc-doom-core-rd32im-sim` to run the base and M program regressions, `risc-doom-muldiv-sim` for arithmetic and handshake tests, and `risc-doom-core-rd32im-proof` for decoder and controller proofs. The `rd32im-base-sim` SoC uses the base memory and peripheral map.
- A core profile names the Clang architecture and lists its RTL blocks, compile-time defines and LLVM MC features (`MATTR`). Firmware uses the selected core for C, assembly, LLVM IR and target libraries. SoC profiles with the same peripherals may share a firmware `BSP`. Add future execution units there so the peripheral profile can stay the same.
- Register an MMIO instance with its RTL block, base address, and size. Windows must be aligned powers of two and disjoint in each selected profile. Wire each new instance once in [the SoC top](rtl/soc/risc_doom_soc.v), using its `ENABLE_<ID>`, `<ID>_BASE`, and `<ID>_MASK` parameters. Disabled instances must elaborate without their IP sources.
- To extend a profile, pass the existing peripheral list followed by the added instances to `doom_cpu_add_soc_config`. Simulation and synthesis resolve the same source list and parameters. Attach a firmware harness to a simulation with `APP`; the hardware design is independent of the chosen ROM.

Select the stack memory with `STACK_REGION` in the SoC profile. Firmware includes generated `soc.inc` for instance bases, sizes, and the one-past-end stack pointer. Select the shared fetch/data ROM with `ROM_REGION`. Firmware builds generate `memory.ld` from the selected ROM and stack SRAM. Data loads have priority on the external ROM port, which takes byte offsets relative to the ROM base. ROM stores are acknowledged and discarded. SRAM contents are unspecified at startup and persist across CPU reset.

Build `check-rd32i-codegen`, `check-rd32i-clang`, `check-rd32i-link` and `check-rd32i-mc` for fork-specific LLVM tests. Use the [integer calling convention](docs/isa/risc-doom.md#integer-calling-convention) for assembly that calls generated code. For execution regressions, exercise the published ABI and the linked archives on the simulated hardware.

The compile-only Doom target builds the pinned `rp2040-doom` sources in `third_party/doom_tiny` with RD32IM Clang. Its manifest and freestanding header setup live in `firmware/examples/doom/`. Build `check-doom-rd32im` to check the WHX reader, compact renderer and engine objects against the build manifest and verify the RD32IM disassembly. The bootable `doom-e1m1` image links this archive with the bare-metal runtime and the pinned shareware WHX. Its `rd32im-doom` profile selects larger windows for ROM0 and SRAM0. The Doom linker script owns the asset, zone, stack and framebuffer placement. Build `check-doom-e1m1` for the end-to-end Verilator frame digest or `view-doom-e1m1` for the macOS viewer.
