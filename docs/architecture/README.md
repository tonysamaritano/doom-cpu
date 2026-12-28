# RISC-DOOM architecture

Start with the [Arty A7-100T SoC](arty-a7-soc.md) for the working console or the [portability contract](portability.md) for another board. Follow one transaction from its producer to the component that reports completion. The links below pair the relevant contract with its implementation.

| Question | Reference | Start in the source |
|---|---|---|
| Which CPU and peripherals are in this build? | [System diagram and address map](arty-a7-soc.md) | [Board configuration](../../cmake/designs/ArtyGame.cmake) → [board wrapper](../../rtl/boards/arty_a7_game.v) → [SoC](../../rtl/soc/cached_soc.v) |
| How does the console boot and play locally? | [Standalone boot and recovery](../../firmware/nuttx/README.md#standalone-boot-and-recovery) · [controls](../../firmware/nuttx/README.md#controls) | [Boot ROM](../../firmware/examples/arty-game-boot/main.c) · [NuttX port](../../firmware/nuttx/) |
| How do the panel and Ethernet share a picture? | [Ethernet game](../../firmware/nuttx/README.md#ethernet-game) · [stream measurements](../results/arty-stream.md) | [Capture](../../rtl/soc/frame_capture.v) · [packet sender](../../rtl/peripherals/ethernet/indexed_scanout.v) · [TFT](../../rtl/soc/tft_scanout.v) |
| Where can instructions stall, redirect or trap? | [RD32IMD pipeline](rd32imd-core.md) · [ISA](../isa/risc-doom.md) | [Core](../../rtl/cores/risc_doom/risc_doom_core.v) · [profiles](../../cmake/designs/RiscDoomCore.cmake) |
| Who owns a request after acceptance? | [Memory interface](memory.md) · [Arty cache ordering](arty-a7-e1m1.md#ddr-ordering) · [Queue proofs](arty-ordering.md) | [Cache and refill arbitration](../../rtl/memory/line_cache.v) · [async FIFO](../../rtl/memory/async_fifo.v) |
| How does a program get into DDR3L? | [Loader and linker views](arty-a7-e1m1.md) · [controller](arty-a7-ddr3.md#reuse-the-controller) | [ROM firmware](../../firmware/examples/arty-game-boot/main.c) · [DDR wrapper](../../rtl/boards/xc7_ddr3.v) |
| Which pixels can TP1 touch and when? | [TP1 commands and ownership](texel-pipeline.md#arty-submission-and-ownership) · [graphics SRAM layout](arty-a7-demo1.md#graphics-sram-layout) | [Renderer adapter](../../firmware/examples/doomgeneric/arty_tp1.c) · [graphics bridge](../../rtl/soc/cached_graphics.v) |
| What reaches the LCD? | [Snapshot, registers, timing and wiring](arty-a7-lcd.md) | [Capture and scaler](../../rtl/soc/lcd_controller.v) · [panel controller](../../rtl/peripherals/spi/pico_lcd.v) |
| What does a reported FPS number include? | [DEMO1 protocol](arty-a7-demo1.md) · [Board ledger](../results/arty.md) · [Measurements](../results/arty-games.md) | [Guest markers](../../firmware/examples/doomgeneric/benchmark_platform.c) · [host checks](../../tools/arty/demo1.py) |

## Other configurations and tools

- [First boot and standalone tests](arty-a7.md) isolate clocks, UART, CPU, SRAM and the original single-clock TP1 path. The [DDR3L benchmark](arty-a7-ddr3.md) exercises external memory independently.
- The [generic SoC](../../rtl/soc/risc_doom_soc.v) supports different peripheral sets, including [SPI and transmit DMA](spi-dma.md). See the [runtime](rd32i-runtime.md), [lessons from the first pipeline](../learning.md) and [simulation benchmarks](../results/pipeline-ladder.md).
- [Physical viewer](viewer.md), [circuit activity](circuit-activity.md) and [shot keys](shot-keys.md) describe inspecting and filming layouts. The [physical design targets](../guides/physical.md) cover the ASIC experiments.
- [Contributing](../../CONTRIBUTING.md) lists checks for a change. [Build conventions](../../AGENTS.md) explain target registration, source ownership and generated files.
