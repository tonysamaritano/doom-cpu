# Working on doom-cpu

## Build architecture

The root [CMakeLists.txt](CMakeLists.txt) registers the supported combinations of **design, configuration, and flow**. Pong currently uses the `default` configuration. RTL and simulator code are process-independent. A platform enters the build when synthesis maps the RTL to standard cells.

| Public target | Inputs and result |
|---|---|
| `risc-doom-core-sim` | Verilator builds the integrated base CPU for directed and randomized program regressions. |
| `pong-sim` | Verilator builds one model shared by the C++ regressions and the macOS Metal frontend. `pong` is a compatibility alias. |
| `pong-nangate45-synth` | Yosys maps the same configured RTL to Nangate45. OpenROAD links the exported netlist against the Liberty and LEFs. |
| `pong-nangate45` | Consumes the checked synthesis target, places and routes it, reopens the DEF, and packages it with the exact LEFs used. |

Use the default Ninja/Clang preset. Put outputs under `build/targets/<target>/`, shared downloads under `build/downloads/`, and installed tools under `build/toolchain/`. All build work belongs under the ignored `build/` tree. Local plans go in the ignored `.plans/` directory.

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

Keep synthesizable Verilog in `rtl/`, software and simulator frontends in `src/`, and RTL regressions in `tests/rtl/`. Run `tools/scripts/format check` for C-family and RTL changes; use `fix` to apply the repository style.

Build `pong-sim` before running `ctest --preset default`. The suite covers video, controls, rallies, and scoring. The merged coverage report is `build/targets/pong-sim/tests/coverage/report.txt`. The Metal smoke test needs a macOS GPU.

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

Build `boot-ok-sim` to assemble `firmware/examples/boot_ok/boot.S`, link its object with the shared UART routine using `firmware/common/rom.ld`, extract the ROM load image, and build the simulator. Build `check-rd32i-link` for the LLD relocation tests. Run `ctest --preset default -R '^boot_ok\.'` to verify the image against the original ROM and check UART output from the simulated CPU. Other hardware simulations build independently of LLVM.

C firmware uses `firmware/common/crt0.S` to enter `main`. The `rd32i-libc` target builds the selected upstream bare-metal entry points and headers. Keep device-specific libc hooks in `firmware/platforms/<profile>/`. The RD32I base write hook sends formatted bytes to UART0. Link `rd32i-builtins` after libc for compiler-emitted arithmetic helpers. Build `boot-ok-sim` and run the `boot_ok.hello-world-c` and `boot_ok.printf-formats` regressions to check the full path.

## SoC composition

The [SoC manifest](cmake/designs/RiscDoomSoc.cmake) combines a core profile with memory and peripheral instances. `rd32i-base` selects the RD32I core, 16 KiB of data SRAM at `0x10000000`, and `uart0` at `0x40000000` (eight bytes). Board pins belong to the board wrapper. Process assets belong to the physical platform.

- A core profile lists its RTL blocks and compile-time defines. Add future execution units there so the peripheral profile can stay the same.
- Register an MMIO instance with its RTL block, base address, and size. Windows must be aligned powers of two and disjoint in each selected profile. Wire each new instance once in [the SoC top](rtl/soc/risc_doom_soc.v), using its `ENABLE_<ID>`, `<ID>_BASE`, and `<ID>_MASK` parameters. Disabled instances must elaborate without their IP sources.
- To extend a profile, pass the existing peripheral list followed by the added instances to `doom_cpu_add_soc_config`. Simulation and synthesis resolve the same source list and parameters. Attach a firmware harness to a simulation with `APP`; the hardware design is independent of the chosen ROM.

Select the stack memory with `STACK_REGION` in the SoC profile. Firmware includes generated `soc.inc` for instance bases, sizes, and the one-past-end stack pointer. Select the shared fetch/data ROM with `ROM_REGION`. Firmware builds generate `memory.ld` from the selected ROM and stack SRAM. Data loads have priority on the external ROM port, which takes byte offsets relative to the ROM base. ROM stores are acknowledged and discarded. SRAM contents are unspecified at startup and persist across CPU reset.

Build `llc` and `check-rd32i-codegen` for IR code generation. The RD32I backend supports direct fixed and variadic calls with i32 or pointer arguments in registers and on the stack, fixed stack frames up to 2032 bytes, and register spills. Use the [integer calling convention](docs/isa/risc-doom.md#integer-calling-convention) for assembly that calls generated code. Build `varargs-rom` for the two stdarg images. The `boot_ok.varargs_O0` and `boot_ok.varargs_O2` regressions use independent C and assembly callers to check the register-to-stack boundary. The `boot_ok.llvm_add` CTest covers assembly calling a compiled leaf. The `boot_ok.llvm_calls_O0` and `boot_ok.llvm_calls_O2` CTests link separately compiled LLVM callers and callees and verify their behavior through the simulated UART.

Compile freestanding C objects with the fork's `clang --target=rd32i-unknown-none-elf -ffreestanding`. RD32I selects aligned 32-bit loads and stores, pointer increments, and signed or unsigned integer branches. Build `check-rd32i-clang` for the frontend regression. Build `boot-ok-sim` and run `ctest --preset default -R '^boot_ok\.sram_sum'` for the C and IR loop regressions. Both use the same startup, SRAM data, and assembly verifier.

The fork’s `libc/config/baremetal/rd32i/` selects supported LLVM libc entry points and public headers. The parent builds the archive with the fork’s RD32I Clang under `build/toolchain/rd32i-libc/`. Keep startup and device access in firmware. Test new entry points through the public header with a separately compiled caller, disable the corresponding compiler builtin, and link the actual archive into a Verilator firmware regression.
