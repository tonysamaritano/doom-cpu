# Contributing to RISC-DOOM

Start with the [quick start](README.md#quick-start). For a bug report, include the commit, host OS, failing target, exact commands and the first error. For a CPU mismatch, include the core profile, instruction word or random seed, expected result and observed result.

## Check a change

Run the host checks with Node.js 20 or newer and the [build prerequisites](README.md#quick-start). These tests use local fixtures and work without submodules, Docker or a WAD.

```sh
cmake --preset default
cmake --build --preset default --target check-host
```

For C, C++, Objective-C++ or RTL changes, use `tools/scripts/format check` with clang-format 20.1.8. Set `CLANG_FORMAT` to the executable if needed. To reproduce the full CI formatting check, including Python, CMake, shell, Tcl and web sources, run the following from the repository root. Substitute `fix` for `check` to apply changes.

```sh
python3 -m venv build/toolchain/format
build/toolchain/format/bin/pip install -r tools/scripts/format-requirements.txt
npm install --prefix build/toolchain/format --ignore-scripts prettier@3.10.3
export PATH="$PWD/build/toolchain/format/bin:$PWD/build/toolchain/format/node_modules/.bin:$PATH"
tools/scripts/format check --all
```

GitHub Actions runs the host and formatting checks on pull requests to `main` and pushes to `main`. Changes to hardware, simulation, firmware or build inputs also run the RTL suite. Both workflows can be started manually from Actions.

The RTL suite builds pinned Verilator and Yosys without either submodule or Docker. It runs all eligible simulator tests, including the CPU ladder and coverage checks, plus SoC lint and every registered Yosys proof. TP1 proofs cover the standalone, indexed Doom and Arty graphics memories.

For each SAT pass with a call lasting at least one second, `check-rtl-ci` reports the longest call. Count `sat` commands from one in execution order, including nested scripts, to find its limit. Inspect `proof.log` in the proof target directory. A timeout leaves the property undecided. A failed proof needs investigation of the model or induction step. Both fail the build.

To reuse matching pinned Verilator and Yosys installs from another checkout, add `-DDOOM_CPU_CACHED_RTL_TOOLS=/absolute/path/to/build/toolchain` to the configure command.

Register a simulator with `doom_cpu_add_simulation` and give its design a `SIM_TESTS` directory. CI builds each provider before test discovery and fails if it contributes no runnable tests. Firmware ROM providers and the Metal viewer have separate prerequisites. For any other exception, pass `RTL_CI_EXCLUDE "reason"` and name the prerequisite and the check that runs those tests. Configuration prints the exclusions.

```sh
cmake --build --preset default --target check-rtl-ci
```

The guest checks require both submodules, Python with PyYAML and the [pinned Doom inputs](docs/architecture/arty-a7-demo1.md#reproduce-without-hardware). The first build downloads the DDR controller and builds the guest compiler. No board is needed.

```sh
git submodule update --init --depth 1
cmake --preset default
cmake --build --preset default --target check-guest-ci
```

CI checks all 5,026 native digests on the CPU and TP1 **interpreter** guests. The **RTL** suite checks local SRAM frame hashes and costs, then runs 256 cached frames headless and on LCD. Use the full [cached SoC benchmarks](docs/architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) for Arty performance.

Add a focused regression for the behavior you changed. Unlabeled root tests join `check-host`. Assign a suite label and build dependencies beside any test needing extra inputs. The [suite audit](tests/Project.cmake) rejects labels that no CI job selects. Reserve `local-only` for documented exceptions such as Metal and the Icarus pin simulation.

Guest, board and NuttX tests need a positive CTest wall-time limit. Short root guest checks default to one minute. For longer hosted tests, budget at least six times a normal Linux run, rounded up to a whole minute. At half speed, a runner still has three times the expected duration. Check progress before changing a limit. Keep simulated cycle budgets and assertions intact.

| Area | Additional checks |
| --- | --- |
| CPU or peripheral RTL | Build the affected simulators, then run their CTest suites. For core changes, cover the base and enabled extension profiles. |
| Firmware or compiler | Run [the firmware checks](README.md#pick-a-check) and relevant LLVM suites. |
| Physical design | Run [the routing checks](docs/guides/physical.md#pick-a-layout) and inspect the DRC and verification reports. |
| Benchmark results | Include the profile, frame interval, input revisions and the receipt verification result. |

See [AGENTS.md](AGENTS.md) for build conventions and the [full verification guide](README.md#pick-a-check) for integration testing.

## Send a pull request

Target `main`. Explain the change and how to reproduce it. List checks run and any that need hardware or tools you did not have. Keep generated files under `build/` and leave game data and compiled ROMs out of the patch. Preserve [third-party notices](THIRD_PARTY.md) and document the source and license of new dependencies.
