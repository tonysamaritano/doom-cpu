# Contributing to RISC-DOOM

Start with the [quick start](README.md#quick-start). For a bug report, include the commit, host OS, failing target, exact commands and the first error. For a CPU mismatch, include the core profile, instruction word or random seed, expected result and observed result.

## Check a change

Run the host checks with Node.js 20 or newer and the [build prerequisites](README.md#quick-start). These tests use local fixtures and work without submodules, Docker or a WAD.

```sh
cmake --preset default
cmake --build --preset default --target check-host
```

For C, C++, Objective-C++ or RTL changes, use `tools/scripts/format check` with clang-format 20.1.8. Set `CLANG_FORMAT` to the executable if needed. Add a focused regression for the behavior you changed.

| Area | Additional checks |
| --- | --- |
| CPU or peripheral RTL | Build the affected simulators, then run their CTest suites. For core changes, cover the base and enabled extension profiles. |
| Firmware or compiler | Run [the firmware checks](README.md#check-firmware) and relevant LLVM suites. |
| Physical design | Run [the routing checks](AGENTS.md#run-and-verify) and inspect the DRC and verification reports. |
| Benchmark results | Include the profile, frame interval, input revisions and the receipt verification result. |

See [AGENTS.md](AGENTS.md) for build conventions and the [full verification guide](README.md#verify-the-project) for integration testing.

## Send a pull request

Target `main`. Explain the change and how to reproduce it. List checks run and any that need hardware or tools you did not have. Keep generated files under `build/` and leave game data and compiled ROMs out of the patch. Preserve [third-party notices](THIRD_PARTY.md) and document the source and license of new dependencies.
