# RD32I console port

Run `cmake --build --preset default --target check-nuttx` after configuring the root project. This checks source staging and architecture selection. Kernel execution is still untested.

- `nuttx-inputs` checks the [pinned downloads](Inputs.cmake) on every invocation. It reuses cached files offline and refuses a bad digest. The Kconfig commands import directly from the verified wheel with Python site packages disabled.
- `nuttx-stage` extracts the [release pair](Release.cmake) under `build/targets/nuttx-arty-a7-100t-boot/`. Its `source.txt` points to the active source tree. A pin, patch or file list change selects a separate tree. Editing an existing port file updates just its copy.
- `check-nuttx` compares the staged files and links against both archives. It checks the real OS configuration with an empty Apps menu and rejects shifted or malformed patch hunks.

Keep architecture support in [arch/rd32i](arch/rd32i/) and board choices in [boards/arty-a7-100t](boards/arty-a7-100t/). The [registration patch](patches/0001-rd32i.patch) only inserts lines into the staged OS `arch/Kconfig`. The custom board lives outside the OS tree. The [cached console](../../docs/guides/simulate.md#cached-console) provides the simulated hardware.
