# Port the cached SoC

Start at [cached_soc](../../rtl/soc/cached_soc.v). The [hardware map](../../cmake/designs/ArtyGameMap.cmake) selects devices. The [manifest](../../cmake/designs/ArtyGameSoc.cmake) selects a panel and optional packet DMA. All profiles expose the same ports. Keep the PHY, PLLs, pads and constraint files in your platform.

## Board contract

| Supply | Contract |
| --- | --- |
| Clocks | Drive `clk` (CPU), `gfx_clk` and `mem_clk` continuously. The [reference profile](../../cmake/designs/CachedTiming.cmake) uses 65 MHz, 25 MHz and a 12 ns controller period. Set `CLOCK_HZ` to the CPU frequency. The SoC rounds clocks per UART bit from `UART0_BAUD` (default 500,000) and requires at least four. Recheck SPI dividers and panel margins. |
| Cold reset | Assert active-high `reset`, `gfx_reset` and `mem_reset` in their respective domains. Cancel outstanding work. Hold through PLL lock and memory training. Release memory and graphics before the CPU. Requalify on calibration loss. The [reference sequencer](../../rtl/boards/arty_reset.v) assumes specific clock ratios. Recheck its sample counts and synchronizers at other rates. |
| External memory | On a rising `mem_clk` edge, accept when `req_valid && req_ready`. The 24-bit address counts **16-byte beats**. Bit 0 of the active-high mask selects the low byte. Accept stalls by lowering ready. |
| Completion | Give exactly one in-order `rsp_valid` per read or write, starting no earlier than the next clock. There is no response backpressure or error channel. The [bridge](../../rtl/memory/line_cache_bridge.v) allows 16 unanswered beats. A subsequent read must observe earlier masked stores. Cancel pre-reset replies. |
| Console | Bind `rx` (idle high), `tx`, `halted` and `executing`. The timer counts CPU edges. UART and optional MAC interrupts enter the [interrupt controller](../../rtl/peripherals/irq_timer/irq_timer.v) internally. |
| Controls | Drive `buttons` with active-high levels, zeroing unused bits. The [input device](../../rtl/peripherals/input_levels/input_levels.v) synchronizes each level. Only bare-metal LCD playback uses the separate debounced `btn0` replay input. |
| Flash | Supply `flash_miso` and route `flash_mosi`, `flash_cs_n` and `flash_clk` for [mode 0 reads](../../rtl/peripherals/spi/flash_reader.v). The wrapper owns write protection, configuration pin handoff and chip deselection through reset. |
| Ethernet | The full-duplex MII PHY supplies separate `eth_rx_clk` and `eth_tx_clk` (25 or 2.5 MHz). Sample `eth_rx_dv`, `eth_rxerr` and `eth_rxd[3:0]` on RX. Drive `eth_tx_en` and `eth_txd[3:0]` on TX. Both clocks may stop. The [MAC](../../rtl/peripherals/ethernet/mii_mac.v) asserts reset asynchronously and releases it on each local clock. The board provides PHY reset, reference clock and straps. |
| Display | Both panels use `lcd_cs_n`, `lcd_dc` and `lcd_reset_n`. SPI adds `lcd_clk`, `lcd_din` and `lcd_bl`. The 8080 shield takes `tft_data[7:0]` and `tft_wr_n`. The board keeps reads and SD disabled and leaves the internal backlight status off the shield pins. |

The CPU `reset` port is one bit by default. For a high fanout design set `RESET_COPIES=6`. Tie every bit to the same reset or drive them from simultaneous copies of one register. No region may enter or leave reset separately. The Arty [flash handover](../../rtl/boards/arty_flash_startup.v) gives the performance counters their own copy and groups the interrupt controller with the MAC. A [proof](../../tests/rtl/arty_reset/arty_flash_startup_properties.svh) checks the original startup delay and immediate flash deselection on loss of calibration.

Tie unused device inputs low and leave unused outputs open. See the [reference wrapper](../../rtl/boards/arty_a7_game.v) for pad and clock ownership. A same-word collision in [dual-clock RAM](../../rtl/memory/dual_clock_ram.v) yields undefined read data. The display waits for a complete capture. The MAC ignores speculative reads until a slot crosses its descriptor FIFO and a new read completes.

## Bring up a port

1. Reuse the [cached hardware and firmware views](../../cmake/designs/ArtyGameSoc.cmake). Register a board top that instantiates the cached design plus your memory controller and clock/reset sources. Preserve the boot image, [address windows](../../cmake/designs/ArtyGameMap.cmake) and guest layout together.
2. Run `cmake --build --preset default --target check-arty-ci`. For each registered profile, [the checks](../../tests/cmake/check_cached_estimate.py) compare the generic memory geometry and reject undeclared large arrays. [The ECP5 check](../../tests/cmake/check_ecp5.py) requires native cells and evidence of RAM inference for every array over 4,096 bits.
3. Budget physical RAM by depth and port geometry. The [mapping results](../results/arty-stream.md#portable-memory-maps) show why the reference profiles exceed an ECP5-85.
4. Simulate stalls, ordered replies and reset during a refill. Match native frames and active colors. Then route with device-specific clock, I/O, synchronizer placement and FIFO crossing constraints. Check all domains, reset release and bus skew before testing hardware. See the [reference integration](arty-a7-soc.md).

## Check the ASIC boundary

`cmake --build --preset default --target check-mapped-cores` runs the same
directed and randomized RD32I and RD32IMD programs on Yosys netlists
with functional cells from the pinned Nangate45 Liberty. It needs the
platform files, Yosys and Verilator. OpenROAD linking, physical timing
and viewer exports are separate checks.
