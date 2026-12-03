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

For assembler and compiler development, fetch the pinned LLVM fork with `git submodule update --init toolchain/llvm-project`. Its upstream baseline is `llvmorg-23.1.7`. Hardware builds can skip this checkout.

## Boot the CPU

From the repository root, run the RISC-DOOM core with its reset ROM and 8N1 UART:

```sh
cmake --preset default
cmake --build --preset default --target boot-ok-sim
./build/targets/boot-ok-sim/app/boot_ok_sim
ctest --preset default -R '^boot_ok'
```

The ROM starts at address zero, polls the UART at `0x40000004`, sends `OK` to `0x40000000`, and loops. The simulator observes 2,048 clock cycles and decodes the TX pin to stdout. Serial output is exactly three bytes: `O`, `K`, and LF. Boot and receive diagnostics go to stderr, with color on terminals unless `NO_COLOR` is set.
