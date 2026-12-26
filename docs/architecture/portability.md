# Port the cached SoC

Start at [arty_game_soc](../../rtl/soc/arty_game_soc.v). Its historical name is used in timing reports. It takes clocks, resets and a memory service. It contains the CPU, caches, scratch SRAM, graphics, UART and optional LCD. Keep the PHY, PLLs, pads and constraint files in your platform.

## Board contract

| Supply | Contract |
| --- | --- |
| Clocks | Drive `clk` (CPU), `gfx_clk` and `mem_clk` continuously. The [reference profile](../../cmake/designs/CachedTiming.cmake) uses 65 MHz, 25 MHz and a 12 ns controller period. Set `CLOCK_HZ` to the CPU frequency. The SoC rounds clocks per UART bit from `UART0_BAUD` (default 500,000) and requires at least four. Recheck SPI dividers and panel margins. |
| Cold reset | Cancel outstanding work across all three domains. Hold reset through PLL lock and memory training. Release memory and graphics before the CPU. Requalify on calibration loss. The [reference sequencer](../../rtl/boards/arty_reset.v) assumes specific clock ratios. Recheck its sample counts and synchronizers at other rates. |
| External memory | On a rising `mem_clk` edge, accept when `req_valid && req_ready`. The 24-bit address counts **16-byte beats**. Bit 0 of the active-high mask selects the low byte. Accept stalls by lowering ready. |
| Completion | Give exactly one in-order `rsp_valid` per read or write, starting no earlier than the next clock. There is no response backpressure or error channel. The [bridge](../../rtl/memory/arty_cache_ddr.v) allows 16 unanswered beats. A subsequent read must observe earlier masked stores. Cancel pre-reset replies. |
| Pins | Bind RX, TX, BTN0, execution status and optional LCD outputs. Keep electrical settings, board pin assignments and interface timing outside the SoC. On LCD, BTN0 restarts standalone playback without retraining memory. Host verification ignores it. Headless has no replay button. |

## Bring up a port

1. Reuse the [cached hardware and firmware views](../../cmake/designs/ArtyGameSoc.cmake). Register a board top that instantiates the cached design plus your memory controller and clock/reset sources. Preserve the boot image, [address windows](../../cmake/designs/ArtyGameMap.cmake) and guest layout together.
2. Build `check-arty-ci` for the reference integration. The `arty-boot-ecp5-map` and `arty-lcd-boot-ecp5-map` targets map the same unmodified RTL and ROM on a second family. Run `ctest --preset default -R '^synthesis[.]cached[.]'` after building the maps and generic estimates. The checks reject unknown cells and demand RAM inference for each array over 4,096 bits.
3. Budget RAM by port geometry and depth. Headless and LCD map to 235 and 269 ECP5 blocks respectively. Both exceed the 208 blocks on an ECP5-85. These are mapping results only. Even reducing the instruction cache to `I_INDEX_BITS=7` leaves 219 or 253 blocks. No current profile fits that device. The 2 Mbit graphics SRAM alone uses about 128 blocks.
4. Simulate stalls, ordered replies and reset during a refill. Match native frames and active colors. Then route with device-specific clock, I/O, synchronizer placement and FIFO crossing constraints. Check all domains, reset release and bus skew before testing hardware. See the [reference integration](arty-a7-soc.md).

## Check the ASIC boundary

`cmake --build --preset default --target check-mapped-cores` runs the same
directed and randomized RD32I and RD32IMD programs on Yosys netlists
with functional cells from the pinned Nangate45 Liberty. It needs the
platform files, Yosys and Verilator. OpenROAD linking, physical timing
and viewer exports are separate checks.
