# doom-cpu

A CPU-from-scratch project. Pong is the first hardware design and exercises the path from Verilog to a playable simulation and a routed Nangate45 layout.

```sh
cmake --preset default                           # Ninja + Clang
cmake --build --preset default --target pong-sim
ctest --preset default
open build/targets/pong-sim/viewer/pong_viewer.app  # macOS
```

For silicon layout, build `pong-nangate45-synth` for the mapped netlist or `pong-nangate45` for the routed DEF and matching LEFs. Unzip `build/targets/pong-nangate45/pong-nangate45-viewer.zip` and load its three files in the [layout viewer](tools/html/index.html).

See [AGENTS.md](AGENTS.md) for the target architecture and Docker image setup.

## LLVM toolchain

For assembler and compiler development, fetch the pinned LLVM fork with `git submodule update --init toolchain/llvm-project`. Development on the fork uses `main-risc-doom`. Its upstream baseline is `llvmorg-23.1.7`. Hardware builds can skip this checkout.

Build the RD32I assembler with `cmake --build --preset default --target llvm-mc`. Build `lld` for the linker. Run the toolchain regressions with `check-rd32i-mc` and `check-rd32i-link`.

## Boot the CPU

The [base SoC](cmake/designs/RiscDoomSoc.cmake) pairs the RD32I core with 16 KiB of writable data SRAM at `0x10000000` and a UART at `0x40000000`. Build `rd32i-base-sim` for the Verilator model alone or `boot-ok-sim` to run the boot firmware on that configuration.

From the repository root, run the RISC-DOOM core with its reset ROM and 8N1 UART:

```sh
cmake --preset default
cmake --build --preset default --target boot-ok-sim
./build/targets/boot-ok-sim/app/boot_ok_sim
ctest --preset default -R '^boot_ok'
```

The build assembles [boot.S](firmware/examples/boot_ok/boot.S) and [uart_tx_byte.S](firmware/common/uart_tx_byte.S) separately. LLD resolves the UART calls and places `_start` at zero in `boot.elf`. The build extracts its text into `build/targets/boot-ok-sim/boot.bin`. The simulator boots that image at address zero and decodes the UART TX pin to stdout. Expected output is `OK` followed by LF. Pass another raw ROM as the simulator’s first argument to run it instead.

Firmware includes the profile-generated `soc.inc` for addresses, sizes, and the initial `STACK_TOP` (one byte past SRAM). The `boot_ok.stack` regression runs a separate ROM with nested calls, stack frames, and byte-lane accesses.

The base profile gives instruction fetch and data loads a shared 16 KiB ROM window at zero. The linker places code and constants in ROM, initialized globals in SRAM with their initial bytes in ROM, and zero-initialized globals in SRAM. [crt0.S](firmware/common/crt0.S) sets up the stack, copies `.data`, clears `.bss`, and calls `main`. Run the startup example with `./build/targets/boot-ok-sim/app/boot_ok_sim build/targets/boot-ok-sim/globals.bin`.

The [LLVM calls example](firmware/examples/llvm_calls/add_twice.ll) calls a separately compiled integer-add function twice. After building `boot-ok-sim`, run `ctest --preset default -R '^boot_ok\.llvm_calls'` to boot both the `-O0` and `-O2` images. Each prints `OK` after checking the result, stack alignment, and preserved registers. Build `check-rd32i-codegen` for the LLVM backend regressions.

The [first C firmware](firmware/examples/sram_sum/sum.c) walks an SRAM array up to a zero sentinel and stores the sum back to SRAM. Run `ctest --preset default -R '^boot_ok\.sram_sum'` to boot the freestanding Clang and hand-written LLVM IR versions at `-O0` and `-O2`. To see the UART output directly, run `./build/targets/boot-ok-sim/app/boot_ok_sim build/targets/boot-ok-sim/sram_sum_c_O2.bin`.

[Hello World](firmware/examples/hello-world-c/main.c) uses LLVM libc’s `printf`. The RD32I base platform writes its formatted bytes to UART0. After building `boot-ok-sim`, run:

```sh
./build/targets/boot-ok-sim/app/boot_ok_sim build/targets/boot-ok-sim/hello-world-c.bin
```

Build `hello-world-c` for the ROM alone. The libc header generator requires Python 3 with PyYAML. Select an interpreter with `-DDOOM_CPU_LIBC_PYTHON=/path/to/python3` if needed.
