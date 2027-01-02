# Run firmware and Doom in simulation

There are two ways to run a program.

| Runner | Use it for | Speed |
|---|---|---|
| Interpreter, `rd32-interpreter` | What the program does | Fast. No timing |
| Verilator, any `*-sim` target | How many clocks it takes, and pin behavior | Slower. Cycle accurate with modeled memory |

Both load the same raw ROM. Set up the submodules and PyYAML as shown in the [README](../../README.md#pick-a-check). The first firmware build compiles Clang, the linker and the runtime from source.

When editing RTL, list included files in the design's `HEADERS`. The [simulation build](../../cmake/flows/simulation/Verilate.cmake) tracks both sources and headers so a change that splits or joins generated C++ files works in the same build directory.

## Hello World

```sh
cmake --build --preset default --target hello-world-c rd32-interpreter
build/targets/rd32-interpreter/rd32-interpreter --profile rd32i-base \
  --stop-on-line 'Hello, world!' build/targets/hello-world-c/hello-world-c.bin
```

`--profile` picks the memory map, devices and instructions. Text sent to the UART appears on stdout. See the [local profiles](../../cmake/designs/RiscDoomSoc.cmake) and the [console application](../../cmake/designs/ArtyGameSoc.cmake).

## Cached console

Run the [timer guest](../../tests/firmware/arty_console_timer.S) and [switch sweep](../../tests/firmware/arty_console_switch.S) in the interpreter and both cached RTL models. All three check precise access faults, masked delivery and interrupt return during memory traffic. The sweep varies the timer deadline across two voluntary context switches, then repeats with the first task in a critical section. Each task must regain its own interrupt mask. An interrupt at the switch instruction must resume there so the task still makes its request.

```sh
cmake --build --preset default --target rd32-interpreter arty-console-sim arty-console-lcd-sim \
  arty-console-shallow-lcd-sim arty-console-timer arty-console-switch arty-console-uart \
  arty-console-batch arty-console-dialog arty-console-load arty-console-inputs arty-console-pins \
  arty-console-preload-rom arty-console-ddr
ctest --preset default -R '^arty_console(_lcd|_functional)?\.' --no-tests=error
```

The interpreter starts `--profile rd32imd-console` at the application entry point. It models the code and data windows, scratch, TP1 graphics memory, UART interrupts, input levels and timer. COUNT advances once per CPU step plus blocking serial waits. Use the RTL models for the boot loader, serial pins, caches, performance counters, LCD and cycle measurements.

For cached RTL, run `--console IMAGE` in `build/targets/arty-game-rom/` to upload and verify the image over simulated UART. The `DDR readback` line reports CPU clocks from the final block acknowledgement through the ROM's `V` marker. Only this wait scales with the image size. Include both upload and readback in `--cycles`.

For tests that exclude upload time, run `--console IMAGE --preload` in `build/targets/arty-console-preload-rom/`. On each boot the simulator copies the image into DDR, logs the skipped upload and starts the [test ROM](../../tests/firmware/arty_console_preload.S). A preload file may include fixture data beyond the boot image, up to the simulated DDR capacity. UART uploads still use the profile’s image limit. Both paths use the same console options after the image and optional flag.

Console simulations start with a [nonzero pattern](../../sim/common/ddr_fill.h) in DDR so the guest must initialize its own data. The [DDR test](../../tests/firmware/arty_console_ddr.S) compares data loads with a trapped instruction fetch beyond the image. On cached RTL a warm reset must preserve a marker outside the image on both launch paths.

The [input guest](../../tests/firmware/arty_console_inputs.S) checks that all controls start released. Partial reads, writes and accesses to either adjacent word must trap before a younger store can reach scratch. The [input register](../architecture/memory.md#input-levels) leaves debouncing to software.

Receive bytes arrive ten bit periods apart. The interpreter measures the [UART receive timeout](../../rtl/peripherals/uart/README.md) from the last accepted byte, even during a blocking write or an accelerated polling loop. For a queued transmitter it models the one-clock transfer into the shifter separately from stop-bit completion. The original one-byte profiles keep their immediate shifter load.

All three models run the [UART guest](../../tests/firmware/arty_console_uart.S). It checks TX ready and idle, an interrupt return immediately after a read, overrun and recovery. The [batch guest](../../tests/firmware/arty_console_batch.S) times the delay between raw availability and the receive interrupt for a full batch and a lone trailing byte. The [console settings](../../cmake/designs/CachedTiming.cmake) supply the triggers to both simulators and the guest.

Larger receive batches let a high-priority reader sleep long enough for a lower-priority writer to refill TX during a paste. The timeout still wakes a reader for a single keystroke. When changing the trigger, check how many bytes leave TX while RX is active. A complete echo can hide a long pause in one direction.

For a half-duplex test, insert `--exchange PROMPT BYTES` before `--stop-on-line`. The runner expects that exact first line from the guest, sends the text bytes back to back without a newline, then listens for the success line. The guest must wait until the burst ends before replying.

For full duplex, use `--dialog FILE` before `--stop-on-line`. Each line contains a prompt and a reply in hex, separated by one space. For example, `3e20 68690d` sends `hi` and a carriage return after the guest prints `> `. A dash in place of the first prompt starts input at handoff. Each match starts one burst. Overlapping bursts and unfinished scripts fail. The runner prints all guest output, including echoes during transmission. The [dialog test](../../tests/firmware/check_console_dialog.py) compares it byte for byte.

Append ` bad-stop` to a single-byte reply to inject a framing error. For example, `3e20 ff bad-stop` drives the stop bit low for one bit period after sending `ff`, then returns RX to idle. The UART discards the byte and sets its framing flag. The interpreter models the same error at frame reception.

In an RTL dialog, `3e20 reset` resets the SoC after the last stop bit of `> `. The runner keeps the DDR model, verifies a fresh upload through the ROM and continues the script under the original cycle limit. Use `-` again for input at the new handoff. A reset requires an actual prompt and an idle host transmitter. The interpreter starts the guest directly and rejects reset actions.

The [LCD load guest](../../tests/firmware/arty_console_load.S) initializes the panel before its prompt. The RTL runner allows the first prompt byte to use the remaining cycle budget. Run `ctest --preset default -V -R '^arty_console_lcd\.load\.'` to see receive gaps, timer ticks and cache misses. The [checks](../../tests/firmware/check_console_load.py) require ordered reception with an idle panel. Halving the FIFO or skipping the idle check must each produce a reported overrun and a normal exit.

To run another DDR guest, link it for `rd32imd-console` or `rd32imd-console-lcd` and substitute its binary and success line below.

```sh
cd build/targets/arty-game-rom
../arty-console-sim/app/arty_game_sim --console ../arty-console-timer/arty-console-timer.bin \
  --stop-on-line OK --cycles 3000000
```

The runner reads `boot.mem` in its working directory. It verifies the upload, starts DDR execution and prints guest UART output. Omit the binary to run a custom ROM directly. The cycle budget includes reset and upload. The line stop requires an exact newline-terminated marker before the limit. For a CRLF terminal, include the carriage return in the marker on both models, as in `--stop-on-line $'OK\r'` in Bash or Zsh. These simulations use the [console memory map](../architecture/arty-a7-soc.md#cpu-address-map). Hardware timing with interrupts remains unverified.

To [trace CPU events](../../sim/arty_game/console_events.h), insert `--events events.csv 20000000,20000004` after any `--exchange` or `--dialog` and before `--stop-on-line`. Supply aligned hexadecimal PCs without prefixes. Each CSV row uses the timer count just before a CPU edge. The [timer regression](../../tests/firmware/check_console_events.py) compares observed and ordinary runs.

For a completed picture, add `--frame-pc HEX_PC` after the watch list. Choose a watched instruction after the graphics fence. Each retirement there adds a `frame` row with the digest of the 320 × 200 pixel indices in `value`. The runner fails if TP1 has active or queued work at that edge or the PC never retires. The check covers writes through the fence. A later CPU store can still be queued at the marker. Check draw and fence order separately since an early sample can find TP1 idle.

To measure a prefix without changing the guest, replace `--stop-on-line LINE` with `--stop-after-frames N` when using `--frame-pc`. The simulation stops on the Nth frame edge, even during a UART byte. The dialog and input script must be complete by then.

Append `--profile-pc HEX_PC metrics.csv` to a cached console run or a `--demo1-timed` run with a frame CSV. Each retirement of that PC samples the cumulative [TP1 counters](../../sim/arty_game/tp1_profile.h) just before the CPU edge. For a matched measurement, locate the first instruction after the call to `tp_fence` in each guest's `DG_DrawFrame`. Compare differences between consecutive rows. The ordinary bare-metal frame CSV still uses UART markers.

The [frame regression](../../tests/firmware/check_console_frame.py) needs no game data. On both cached console models it checks that an empty plane prevents sampling during setup and a direct span prevents sampling during pixel writes. After the fence it compares the full picture with an independently generated pattern.

On the cached LCD console, `display_config` and `palette` carry the accepted register writes. A read of PRESENT while busy produces one `present_busy` row when the stall starts. The `present` row marks acceptance and carries the previous frame count. The first idle cycle with an incremented count produces `display_idle` and can accept the next request.

The [SPI decoder](../../sim/common/pico_lcd.h) marks reset release, chip select, sleep-out, display-on, clear and picture data. On CS release, `lcd_half_period` gives CPU clocks per pixel clock half-cycle and `lcd_end` gives the digest of the entire displayed 240 × 240 RGB565 image, including borders. Match these completions to accepted presentations in order. Rendering may already have changed graphics SRAM. The [panel regression](../../tests/firmware/check_console_panel.py) checks color bars across a reset and compares timing with tracing off.

Put `--dialog FILE` before `--events` to include both UART directions after loader handoff. Compare the bytes sent by the host with FIFO arrivals, reads and the count delivered to the application. Unread bytes can leave the output transcript unchanged. On transmit, `tx_push` marks acceptance into the queue and `tx_end` marks the end of a stop bit. The runner stops at the middle of the final marker's stop bit, so that byte has no completion row.

### Pin scripts

Add `--pins FILE` before `--dialog`, `--exchange`, `--events` or `--stop-on-line` on a console run. Without a script, all controls stay released. The [script reader](../../sim/common/pin_script.h) takes an initial nine-bit mask followed by optional sections. Use one space between fields. Each `after` waits for fresh guest UART bytes in hex. Follow it with one or more positive, increasing CPU clock offsets and replacement masks, both decimal. This example presses bits 0 and 2 together after `PLAY\r\n`, then releases them.

```text
initial 0
after 504c41590d0a
1857143 5
5571429 0
```

If the last byte arrives at COUNT `o`, offset `n` drives the edge after COUNT `o + n - 1`. The first read that can see it has COUNT `o + n + 1`. A section ignores bytes until the preceding section finishes. Reset discards a partial match and clears the synchronizer. External time, scheduled changes and held levels continue.

Keep changes outside level loads. End a section with the press that starts the load and release it first in the next section, after the new prompt. The success line must arrive after every change.

With `--mii`, UART markers received before the Ethernet peer starts can schedule edges during the exchange. The runner checks that all edges fired when the peer finishes.

On stderr, `pins epoch` records the external clock at reset release, `pins origin` the clock and section number, and `pins edge` the drive edge and mask. Edge zero gives the initial mask. Each `pins read` gives the external clock and COUNT just before acceptance, then the returned word. The [pin test](../../tests/firmware/check_console_pins.py) checks these against the script and [guest echo](../../tests/firmware/arty_console_pins.S). Run the [host checks](../../tests/software/pin_script.cpp) with `pin-script-test` and CTest `input_levels.script`.

A `reset` row records the first reset edge. Its `value` is the TX FIFO occupancy just before reset clears it. Split the trace there before computing intervals because the timer restarts. The trace excludes UART traffic during each upload.

| Event | Meaning |
|---|---|
| `issue`, `retire` | Decode hands a watched PC to execute, or writeback retires it. A speculative issue can be discarded. |
| `deadline` | COUNT equals the active compare. PC is the next architectural instruction. Value says whether it retires on this edge. |
| `trap` | First sample after entry. PC and value are the saved PC and cause. |
| `read` | The timer accepts a legal read inside a handler. Value is the byte address. The timer regression checks the count against the word the guest read. |
| `resume` | First retirement outside the handler after trap return. |
| `rx_push`, `rx_pop` | A frame enters the FIFO or a DATA read consumes its oldest byte. Value holds the byte. PC is zero. |
| `tx_end`, `tx_short` | The stop bit ends at the expected boundary or the TX pin falls early after the midpoint. Value holds the decoded byte. PC is zero. |

## Doom

For processor or cached SoC changes, run the [NuttX streaming regressions](../../firmware/nuttx/README.md#ctest) on both panel models.

Start with a single [wall column](../learning.md). Build `benchmark-wall-poc`
for RD32I or `benchmark-wall-poc-rd32im` for hardware multiplication. Both
measure the draw between the same two code markers and check the checksum.

Test [console input](../../firmware/examples/doomgeneric/console_input.c) without a WAD. The [native harness](../../tests/software/doom_commands.c) runs the pinned engine through command creation with NuttX's unsigned `char`. It substitutes accepted key samples for pins and records commands in place of world updates.

```sh
cmake --build --preset default --target doom-command-test
ctest --test-dir build -R '^doom[.]console[.]commands$' --no-tests=error --output-on-failure
```

Each key can change once per command. A second change delays its entire group so short taps survive. The [test](../../tests/software/check_doom_commands.py) checks the deferral limit, simultaneous releases, restarts, timer wrap and missed deadlines. When a stall exceeds the catch-up limit, the newest interval still produces a command. Earlier intervals only update held state and loss counters.

Run the [level test](../../tests/software/doom_levels.c) to exercise the same input loop in the native game. It feeds synthetic samples through the [button filter and queue](../../firmware/nuttx/README.md#controls) and [game adapter](../../firmware/examples/doomgeneric/console_buttons.c). The host supplies the clock and substitutes single-threaded calls for the interrupt guards.

```sh
cmake --build --preset default --target doom-level-test
ctest --test-dir build -R '^doom[.]console[.](levels|walk)$' --no-tests=error --output-on-failure
```

The [walk](../../tests/software/check_doom_walk.py) drives all nine controls and compares the native state and indexed picture streams with [pins from an interpreted NuttX run](../results/nuttx.md#live-input-reference). To inspect another sequence, pass `--walk` after the IWAD path and clock frequency. Feed one decimal held mask per line. Each `T` row reports the command, player and world state, pause, menu, automap and picture digest. Row zero is the opening frame.

Use `--walk --lcd` to add a `P` row after each draw. It gives the tic, the RGB565 palette digest and the digest of the entire 240×240 panel, including the black borders. The native test also walks through a health bonus to check the temporary palette change and its reversal.

The [logical bindings](../../firmware/examples/doomgeneric/console_game.c) restore held movement, fire and use when the game clears its keys on load. Pause, menu and automap require a fresh press. In menus, forward and back move the cursor, fire selects or confirms, and menu cancels. Hold fire through a menu restart and the player waits for a fresh press before shooting.

The adapter keeps one sample private until its command can use it. A level load discards that sample and the queued history, then starts a new clock at the flush time. The test holds forward across a reload with a second fire press deferred. Forward must resume once and the stale press must disappear. An overflow counts as lost input even if recovery restores the same held state.

Board pins remain unassigned. Weapon selection is automatic until a manual control is assigned.

Rendering targets download the v1.9 shareware IWAD and check its SHA-256. To use your own copy, configure with `-DDOOM_CPU_SHAREWARE_WAD=/path/to/doom1.wad`.

| Core | Check | Longer benchmark |
|---|---|---|
| RD32I | `check-doom-index-rd32i` | `benchmark-doom-index-rd32i` |
| RD32IM | `check-doom-index` | `benchmark-doom-index` |
| RD32IMD | `check-doom-index-rd32imd` | `benchmark-doom-index-rd32imd` |
| RD32IMD with TP0 | `check-doom-index-rd32imd-tp` | `benchmark-doom-index-rd32imd-tp` |
| RD32IMD with TP1 | `check-doom-index-rd32imd-tp1` | `benchmark-doom-index-rd32imd-tp1` |

These profiles use one-cycle on-chip memory. For the caches and DDR of the real board, use the [cached SoC benchmarks](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation).

A check compares every frame with native Doom and the clock counts with a stored receipt. A benchmark writes `intervals.csv`, `frames.sha256` and `receipt.json` under `build/targets/<profile>-sim/benchmark/`. Verify a receipt before you quote it.

```sh
python3 tests/firmware/check_doom_index.py --verify-receipt \
  --output build/targets/rd32imd-index-bench-sim/benchmark
```

To estimate FPS, divide the CPU clock in hertz by mean clocks per frame. Startup and level loading are not counted.

## Watch it on macOS

| Target | Shows |
|---|---|
| `view-doom-index-rd32imd-tp1` | Doom on the core with TP1 |
| `view-doom-index-rd32imd-tp` | Doom on the core with TP0 |

Close the window to stop. The terminal prints clocks per frame, clocks per instruction, TP1 load and playback speed about once per second. The window uses one fixed palette, so color flashes do not appear. The [LCD simulation](../architecture/arty-a7-demo1.md) shows real palettes.

For one picture without a window, build `capture-doom-index-rd32imd-tp`. It writes `doom-frame.ppm` under `build/targets/rd32imd-tp-index-bench-sim/`.

`check-doom-index-video` compares three multiplier and divider designs on one ROM and writes `build/targets/doom-index-video/replay/table.md`.

## Write firmware

- Declare an image with `doom_cpu_add_firmware_image` in [firmware/Images.cmake](../../firmware/Images.cmake). Test images go in [tests/firmware/Images.cmake](../../tests/firmware/Images.cmake).
- `PROFILE` picks the hardware. The build derives the compiler flags, linker script and register headers from it.
- For assembly called from C, follow the [calling convention](../isa/risc-doom.md#integer-calling-convention).
- The [runtime page](../architecture/rd32i-runtime.md) lists the C library and arithmetic support.
- Use a volatile byte access for device registers. The compiler may drop an unused `__builtin_rd32i_d_lbux`.
- SRAM contents are unspecified at power-up and survive a CPU reset.

Run one test with `ctest --preset default -R '^firmware[.]dma-lcd$'`.
