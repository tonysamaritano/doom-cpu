# Benchmark the Arty A7-100T's external memory

Use this after the [lights and CPU checks](arty-a7.md). The standalone FPGA image drives the entire 256 MiB DDR3L chip through the same [controller wrapper](../../rtl/memory/xc7_ddr3.v) as the [Arty game SoC](arty-a7-soc.md). A hardware traffic generator replaces the CPU and caches. It verifies returned data and counts controller clocks. The results measure the DDR port in isolation.

## Follow a run

Use the same bare A7-100T and USB data cable on J10. Close any serial terminal. This operation **overwrites all external RAM** and replaces the current FPGA configuration until power loss or reprogramming. It leaves QSPI flash alone.

```sh
python3 tools/arty/bringup.py ddr3
```

The [runner](../../tools/arty/bringup.py) builds the checks and bitstream, verifies the FPGA ID, loads volatile memory and sends commands through UART B at 115200 8N1. It runs three trials. To run more, use `python3 tools/arty/bringup.py ddr3 --trials 32`. To return to the CPU, run `python3 tools/arty/bringup.py cpu`. The original `all` smoke test stays independent of DDR.

| What to watch | What is happening |
|---|---|
| LD4 turns on | The controller trained its input timing. Calibration is necessary before the first request. |
| LD5 turns on | The FPGA checks each byte enable. It then writes a unique pattern to each 16-byte address, reads it all back and repeats with every bit flipped. |
| LD5 stays on briefly | The FPGA times 65,536 individual reads spread across RAM. Each waits for the previous reply. This phase can finish between USB polls. |
| LD4 and LD6 lit | The current trial passed. A new trial clears LD6. |
| LD7 lit | The test stopped. Capture the error before resetting. |

Before timing starts, the [traffic generator](../../rtl/boards/ddr3_bench.v) clears burst zero and updates one byte at a time. It drives the opposite value on the other 15 lanes and checks all 16 bytes after each write. A broken mask can corrupt a neighbor even when full-width writes work.

Writing the whole chip before reading it back catches address aliasing. If two different addresses reach the same storage, the second write destroys the first pattern. Inverting it exercises both values of every bit. The generator holds requests stable while the controller stalls and waits for every acknowledgment, including writes, before changing phases.

## Reuse the controller

Declare a dependency on the `xc7_ddr3` block in [Xc7Ddr3.cmake](../../cmake/designs/Xc7Ddr3.cmake). The [benchmark wrapper](../../rtl/boards/arty_a7_ddr3.v) and [game wrapper](../../rtl/boards/arty_a7_game.v) each supply the pins, 83⅓ MHz user clock, 333⅓ MHz memory clock and its 90° phase, and the 200 MHz delay reference. The memory block configures [UberDDR3](https://github.com/AngeloJacobo/UberDDR3/tree/8421f916c76f165d271704ad088f4a0ca7e4e3ca) for one 2 Gbit x16 device with 14 row bits, eight banks and 10 column bits. The external IP owns training, command scheduling, refresh and the physical interface. ECC and the built-in traffic generator are disabled.

| Signal | Contract on the rising edge of `clk` |
|---|---|
| `reset`, `calibrated` | Assert active-high reset at startup and reset the client's request and reply tracking with the controller. Reset cancels pending work. Treat old data as unspecified. The wrapper waits for the old training indication to clear before accepting a new calibration. |
| `req_valid`, `req_ready` | Both high accept one burst. Hold valid, address and payload stable through stalls. Multiple requests can be in flight. |
| `req_addr[23:0]` | A **burst index**. For a 16-byte-aligned offset, use bits 27 through 4. The last index, `0xffffff`, addresses the last 16 bytes starting at `0x0ffffff0`. |
| `req_write`, `req_data`, `req_mask` | A high write bit selects a store. Mask bit 0 enables data bits 7 through 0, the lowest byte. Use `16'hffff` for full writes and reads. |
| `rsp_valid`, `rsp_data` | Each accepted read or write receives one ordered reply unless reset cancels it. Consume every valid cycle. Only read replies carry meaningful data. |

For example, CPU byte address `0x20000023` is DDR offset `0x23`. A store goes to burst index 2 with mask `0x0008` and the byte in bits 31 through 24. A cache miss for that address fetches the entire 64-byte line at burst indices 0 through 3. The [game cache adapter](arty-a7-e1m1.md#ddr-ordering) implements width conversion, reply tracking and the clock crossing.

The wrapper holds the upstream Wishbone cycle active and gates requests and replies with `calibrated`. There is no reply backpressure or error channel at this boundary. The standalone benchmark detects a missing reply with a watchdog. The game adapter assumes progress and ordered replies while calibrated. A missing reply can stall a refill until reset. See [game reset sequencing](arty-a7-e1m1.md#clock-crossings).

### Refresh timing

The [Micron 2 Gbit DDR3L specification](https://file.hstatic.net/1000180878/file/mt41k128m16_ddr3l_sdram.pdf#page=1) calls for 8,192 refreshes in 64 ms up to 85 °C. This profile targets at most 7.8 µs between periodic refresh commands in normal operation. Higher temperatures require a different refresh policy.

The pinned controller counts 7.8 µs of idle time in its refresh sequencer, then spends additional clocks draining requests, precharging and refreshing. The [pin-test results](../results/arty-bringup.md#ddr3l-refresh-and-throughput) show how this overhead extends the interval. The [one-line adjustment](../../cmake/designs/xc7-ddr3-refresh.patch) reserves 50 user clocks (600 ns) for that overhead. CMake applies it to a build copy for lint, simulation and synthesis. The regression measures actual REF commands under load. The Micron simulation model alone does not check the average refresh rate.

## Read the numbers

[Digilent specifies](https://digilent.com/shop/arty-a7-100t-artix-7-fpga-development-board/) a 16-bit bus clocked at about 333 MHz. DDR moves data on both edges. At 333⅓ MHz that gives **666⅔ MT/s** per pin and **1,333.33 MB/s** of peak bandwidth across all 16 data pins. Reads and writes share those pins. Measure each direction separately.

The [board wrapper](../../rtl/boards/arty_a7_ddr3.v) derives a 333⅓ MHz memory clock and an 83⅓ MHz controller clock from 100 MHz. Eight 16-bit transfers form a 16-byte burst. The controller can accept at most one burst per 12 ns clock. The counters include stalls and refresh, from the first offered request through the last acknowledgment, inclusive. USB polling and calibration are outside these intervals.

| Result | Calculation per trial | Interpretation |
|---|---|---|
| Sequential write or read | 536,870,912 bytes × 1,000 ÷ (direction clocks × 12) | Decimal MB/s for the two complete sweeps in that direction. Multiple requests can overlap. |
| Scattered read | Sample clocks × 12 ÷ 65,536 | Mean nanoseconds per isolated 16-byte read, including the request cycle. Reversing the burst index bits samples one burst per 4 KiB region in a deterministic order. |

The [host](../../tools/arty/ddr3.py) reports median sequential rates and the mean scattered-read time across trials. It requires a new run ID and two identical final snapshots. Each run has a directory under `build/targets/arty-a7-100t-ddr3/hardware-ddr3/runs/`. After all trials pass, `hardware-ddr3/latest` selects that run and `build/targets/arty-a7-100t-ddr3/hardware-ddr3.json` follows its result. Check the UTC time, image hash, serial port and cycle counts. A failure leaves the previous success selected.

The [worked example](../results/arty-bringup.md#ddr3l-refresh-and-throughput) converts the counters from a board trial into throughput and latency.

The streaming test overlaps requests. The scattered test pays the wait for each read individually. A CPU cache miss also pays for the memory adapter, arbitration, clock crossings and the remaining beats of the line.

## Diagnose a failure

- **No DDR1 reply** means the host could not read the [status console](../../rtl/boards/ddr3_console.v). Check the port, use red RESET and re-run the independent lights loopback.
- **Calibration timeout** means the console answered but the controller was not ready within ten seconds. Capture the reported controller state, board revision, bitstream hash and power arrangement. Check the clock and DDR pin reports before retrying.
- **Data mismatch** reports the first failing 16-byte block as a byte offset. The XOR mask has a one wherever the observed bit differed. The least significant byte represents the lowest byte in the burst. Keep the report and compare repeats before suspecting a physical lane.
- **Progress timeout, lost calibration or invalid acknowledgment** stops the test. The traffic generator times out after 2²² clocks without acceptance or response. Reset or reload before starting again.

## Reproduce the build without a board

Install Autoconf, gperf and `patch` alongside the [project prerequisites](../../README.md#quick-start). CMake builds the pinned simulators and fetches the controller on first use.

```sh
cmake --preset default
cmake --build --preset default --target check-arty-a7-ddr3
cmake --build --preset default --target check-ddr3-startup
cmake --build --preset default --target arty-a7-100t-ddr3
```

`check-arty-a7-ddr3` runs the following checks, also included in `check-project`.

- Full-board Verilator `-Wall` lint uses [reviewed exceptions](../../tests/rtl/ddr3_lint/third_party.vlt) for the pinned Xilinx declarations and upstream RTL. Project RTL has no waivers.
- The [pin regression](../../tests/rtl/ddr3_controller/controller_test.sv) uses Icarus Verilog with the real controller and PHY RTL, behavioral Series 7 primitives and the Micron device model. It checks calibration, addresses at the pins, byte masks, mixed traffic, ordered replies, stalls, refresh and reset with a read pending. It shortens the initial reset and CKE waits. See `build/targets/ddr3-controller-sim/simulation.log`.
- The Verilator bench and console tests exercise injected faults, counter accounting, UART serialization and restart. Host fixtures check protocol errors and bitstream packaging.

The optional `check-ddr3-startup` runs one boot with hardware power-up delays. It substitutes 4,096 reproducible pseudorandom reads and masked writes for the short alternating workload, then checks refresh through 30 µs of inactivity and reads the data back. Allow several minutes. Reset and retraining stay in the fast test because the Micron model carries its previous refresh timestamp through reset.

Only the bitstream target requires openXC7. The [pin map](../../cmake/platforms/arty-a7/arty-a7-100t-ddr3.xdc) comes from [Digilent's A7-100 project](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/arty-a7-100/E.0/1.1/mig.prj). The [build check](../../cmake/platforms/arty-a7/verify_ddr3.py) inspects the emitted bank and clock settings. CMake never programs the board.

The router estimates controller timing. The bench demonstrates operation on the connected board. It cannot establish electrical margins across temperature, voltage and devices or long-term retention. For CPU and renderer measurements, see the [first E1M1 frame](../results/arty-games.md#e1m1-first-frame), [DEMO1 playback](../results/arty-games.md#measured-playback) and [game hardware ledger](../results/arty.md).
