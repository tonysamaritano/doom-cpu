# Working on doom-cpu

The [README](README.md) lists tasks, checks and folders.

**Goal.** A Doom-capable CPU and SoC that is faithful in simulation, fast on real hardware, and easy to move to any FPGA with enough room.

## Layers

Dependencies point inward. An outer layer can be replaced without editing an inner one.

| Layer | Owns | Must not know about |
|---|---|---|
| Core, `rtl/cores/` | Pipeline, registers, traps | Address maps, devices, clocks |
| SoC, `rtl/soc/`, `rtl/memory/`, `rtl/peripherals/` | Address decode, caches, devices, clock-crossing queues | Vendor primitives, pins, PLLs |
| Board, `rtl/boards/` | Clocks, reset, pins, the external memory adapter | Game or firmware behavior |
| OS port, `firmware/nuttx/` | RD32I context switching, startup, drivers and board configuration | Vendor primitives, simulator internals, test registration |
| Flow, `cmake/flows/`, `cmake/platforms/` | Tools, cell mapping, constraints | Design internals |

- The [CPU boundary](rtl/soc/risc_doom_system.v) owns address comparison and early fault classification. Its ports stay fixed.
- The core must stay manufacturable. Do not rely on a DSP block, LUT RAM or block RAM behavior that an ASIC lacks.
- Every request follows the [memory contract](docs/architecture/memory.md). Acceptance, response and instruction completion are three separate events.
- The [portability contract](docs/architecture/portability.md) lists what a new board supplies.

## Declare it once

- Sources and dependencies go in a manifest under `cmake/designs/`. Supported design, configuration and flow combinations are registered in the root `CMakeLists.txt`.
- The address map, port definitions, linker scripts and register headers are generated. Edit the manifest, never the output.
- A **knob** changes timing only. Its values and default live in the [core registry](cmake/designs/RiscDoomCore.cmake). Use a local `generate` branch or a tied-off term in the module that owns the behavior.
- A **feature** adds instructions. Test the same encoding with the feature on and off. The off case must trap without writing a register or memory.
- Pinned versions and hashes live beside the thing they pin.

The [extension guide](docs/guides/extend.md) shows how to add a design, knob, device, SoC, memory macro or platform.

## Tests

- Reproduce regressions with a failing test and show that the fix makes it pass.
- Root tests default to `host`. Assign other suites when registering the test. Simulator sub-builds receive provider labels automatically. Add build inputs to `firmware-test-inputs`, `rtl-firmware-test-inputs` or `doom-test-inputs` as appropriate.
- Run the same base regressions and proofs on every core configuration. Keep guest-visible behavior identical across timing knobs.
- Doom output must match native Doom frame for frame. Investigate a changed pin before updating it. Explain intentional guest, retirement and clock changes in the same commit.
- Check a new interpreter shortcut against single stepping. The Verilog runner stays independent of the interpreter.
- Simulation and proof targets run without Docker or a board. The mapped program tests use the pinned platform library.
- Exclude a simulator from CI only with `RTL_CI_EXCLUDE "reason"`.

## Physical and FPGA builds

- Keep clock requirements and crossing checks intact. The Arty game needs 65 MHz for the CPU, 83⅓ MHz for DDR and 25 MHz for graphics.
- Record routes that miss timing as well as those that pass. An area estimate says nothing about timing.
- Changing a constraint should reroute without resynthesizing. Repackaging should reuse the route.
- Keep the OpenROAD routing pool at one job. The Docker runner uses a pinned image with networking off. See [setup and checks](docs/guides/physical.md).

## Board work

- **Ask the operator before programming the board.** The [loader](tools/arty/bringup.py) replaces the FPGA image and can overwrite DDR.
- Compare two runs only if their configuration digest, guest digest and mode match. See the [results ledger](docs/results/arty.md).
- Archive a receipt before replacing the build that made it. Never publish serial numbers or device identifiers.
- UART output cannot show that the panel was visible. Record that with `--ask-panel`.

## House rules

- Use the default Ninja/Clang preset. Put target outputs under `build/targets/<target>/`, shared downloads under `build/downloads/`, installed tools under `build/toolchain/` and local plans and reviews under `.plans/`.
- Run `tools/scripts/format check` before committing. Use `fix` to apply the style.
- Keep game data and compiled ROMs out of commits.
- Develop the compiler on the `main-risc-doom` branch of `toolchain/llvm-project`. This repository pins a tested commit.
- Video shots follow the [die-film skill](.claude/skills/die-film/SKILL.md). Media tools depend on the hardware build, never the other way around.

## Writing docs

- State a fact in one place and link to it.
- Results belong in `docs/results/`, with the version they measured. Guides carry no numbers that will go stale.
- Update the doc in the same commit as the behavior.
