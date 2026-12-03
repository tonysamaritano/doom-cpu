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
