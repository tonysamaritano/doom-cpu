# Extend the CPU or SoC

Every part is declared once in a manifest. Simulation, synthesis and firmware read the same declaration.

| To add | Use | Follow |
|---|---|---|
| A Verilog block | `doom_cpu_add_rtl_block` | [Pong.cmake](../../cmake/designs/Pong.cmake) |
| A design or a configuration of it | `doom_cpu_add_design`, `doom_cpu_add_design_config` | [Pong.cmake](../../cmake/designs/Pong.cmake) |
| A portable C library | `doom_cpu_add_firmware_library` and a native static library | [Native tests](../../tests/software/) |
| A simulator | `doom_cpu_add_simulation` | Root [CMakeLists.txt](../../CMakeLists.txt) |
| A netlist, then a layout | `doom_cpu_add_synthesis`, `doom_cpu_add_physical` | Root [CMakeLists.txt](../../CMakeLists.txt) |
| A timing knob | `doom_cpu_add_core_microarch` | [RiscDoomCore.cmake](../../cmake/designs/RiscDoomCore.cmake) |
| A local-memory SoC | `doom_cpu_add_soc_config` | [RiscDoomSoc.cmake](../../cmake/designs/RiscDoomSoc.cmake) |
| A cached SoC | `doom_cpu_add_soc_hardware`, `doom_cpu_add_soc_view` | [ArtyGameSoc.cmake](../../cmake/designs/ArtyGameSoc.cmake) |
| A RAM that an ASIC replaces | `doom_cpu_add_memory_macro`, `doom_cpu_bind_memory_macro` | [InstructionCache.cmake](../../cmake/designs/InstructionCache.cmake) |
| An ASIC cell library | `doom_cpu_add_platform` | [nangate45](../../cmake/platforms/nangate45/) |
| An FPGA board | | [Portability contract](../architecture/portability.md) |

A SoC profile picks its stack memory with `STACK_REGION` and its program memory with `ROM_REGION`. Profiles with the same devices can share board support with `BSP`. The linker script reserves at least 2 KiB of SRAM for the stack, which sets a link budget. Measure actual call depth separately.

A simulator loads its manifest on its own, so the manifest must include every block it needs. If a test observes an internal handshake, set `SIM_PROBES` on the design to a [Verilator configuration](../../sim/arty_game/issue.vlt) that keeps the signals visible. The probe file affects simulation only.

## Add a timing knob

1. Declare its values and its default, which must reproduce the shipping core.
2. Write the slower mode as a local `generate` branch in the module that owns the behavior.
3. Read the generated `RISC_DOOM_UARCH_*` define without a fallback.

`doom_cpu_add_core_ablations` then builds one profile per value and gives each the core regressions and proofs. A knob never changes firmware, compiler flags or the interpreter.

To measure knobs in sequence, add a step to a ladder in [RiscDoomLadders.cmake](../../cmake/designs/RiscDoomLadders.cmake) and build `sweep-microarch-history`. It stops if a step changes a frame or an instruction count. Results depend on the order of the steps.

## Add an instruction

1. Give it a feature in the core profile. The build derives the compiler flags from that list.
2. Decode it to a unit and an operation local to that unit. Keep operation numbers separate from the [ISA encoding](../isa/risc-doom.md).
3. Test the same encoding with the feature on and off. Off must trap with no register or memory write.
4. Run `risc-doom-core-proof` and the matching `risc-doom-core-<profile>-sim`.

The core owns destination registers, writeback, the PC and traps. A slow arithmetic unit holds at most one request. The core keeps the instruction in MEM until `ext_done`, and reset cancels both sides.

## Add a device

For the cached SoC, declare the port in [CachedWindows.cmake](../../cmake/designs/CachedWindows.cmake) and select its [maps](../../cmake/designs/ArtyGameMap.cmake). Add its source dependency in [`_cached_map`](../../cmake/designs/ArtyGameSoc.cmake). Each map supplies one `cached_windows.vh`. Guard optional hardware with `if (DEVICE_SLOT >= 0)` and tie off the absent case. A missing port gets slot −1 and occupies no address space. Keep pin selection in the board top.

Instantiate the device in [cached_soc.v](../../rtl/soc/cached_soc.v), check parameter forwarding in [ArtyGame.cmake](../../cmake/designs/ArtyGame.cmake), register its simulation and proof in the [root build](../../CMakeLists.txt) and update the [interpreter bus](../../sim/interpreter/bus.cpp) and [profiles](../../sim/interpreter/CMakeLists.txt) if guests run there. Extend the [decode proof](../../tests/rtl/arty_decode/Proof.cmake) and run the `soc-lint` suite.

For the local SoC, follow these steps.

1. In [RiscDoomSoc.cmake](../../cmake/designs/RiscDoomSoc.cmake), bind the block with `doom_cpu_register_soc_rtl_instances`. Give `doom_cpu_add_mmio_instance` an aligned, disjoint power-of-two window. Select it in `doom_cpu_add_soc_config`.
2. In the [local SoC](../../rtl/soc/risc_doom_soc.v), add `ENABLE_`, `_BASE` and `_MASK` parameters. Update `SLOTS`, decode and permission vectors, `mapped`, ready, fault, read data and response selection. Tie off the disabled path so it builds without the device sources.
3. Document read side effects and write completion in the [memory contract](../architecture/memory.md). Update the independent decode and response checks in [adapter_properties.svh](../../tests/rtl/soc/adapter_properties.svh).
4. Model the device in the [interpreter bus](../../sim/interpreter/bus.cpp) and extend its [profile allowlist and window table](../../sim/interpreter/CMakeLists.txt). The interpreter skips profiles with unsupported devices.
5. Put bus tests in `tests/rtl/<device>/`. For a program test without LLVM, use a test design with `risc_doom_soc` as root and top, the profile’s dependencies, defines and parameters, and `SIM_TESTS` pointing to `tests/rtl/soc/<device>/`. Encode the program as words, drive `rom_data` from `words[rom_address / 4]` and check the retired PCs and halt pin.

## Keep builds incremental

Declare the exact files each stage reads and writes. A constraint change reroutes without synthesis. A viewer change reuses the route. A simulator never needs Docker or platform files.

## Change the compiler

The LLVM fork is in `toolchain/llvm-project`, on branch `main-risc-doom`. Run `check-rd32i-mc`, `check-rd32i-codegen`, `check-rd32i-clang` and `check-rd32i-link` for its own tests, then `check-firmware`. Update the parent pin only after the tested fork revision is available to other builders.

RD32I lacks branch relaxation. If a conditional branch exceeds the [encoded range](../isa/risc-doom.md#base-encoding-map), the assembler reports `PC-relative displacement out of range`. Enabling hexadecimal floating-point parsing in the NuttX game configuration triggers this in `lib_strtold.c` at `-O3`. The small shell defaults to `CONFIG_LIBC_DISABLE_HEXSTR_TO_FLOAT=y`.

Run `check-nuttx-game-config` after changing the compiler or libc options. Pay particular attention to `scanf` options because `vscanf_internal` has the branch closest to the limit in the game build.
