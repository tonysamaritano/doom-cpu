# E1M1 on the Arty A7-100T

This test boots RD32IMD from block RAM, transfers the game and IWAD over USB, executes the program from DDR3L and checks the first gameplay frame of E1M1. The host compares all 64,000 bytes of the on-chip index buffer with a native DoomGeneric run. The guest stops drawing after that frame and serves readback requests.

The [Arty SoC overview](arty-a7-soc.md) covers the complete address map and system data paths. E1M1, [DEMO1](arty-a7-demo1.md) and [LCD playback](arty-a7-lcd.md) share the boot and cache contracts below. Only the LCD image drives the display.

## Run on hardware

Follow the [Arty setup](arty-a7.md) and [DDR3L checks](arty-a7-ddr3.md) first. Use the on-board Digilent USB connection. Close anything else using UART B.

```sh
git submodule update --init toolchain/llvm-project third_party/doomgeneric
cmake --preset default
python3 tools/arty/bringup.py e1m1-smoke
python3 tools/arty/bringup.py e1m1
```

Each command rebuilds the necessary targets, checks the selected FPGA, programs volatile configuration SRAM and overwrites volatile DDR3L and graphics memory. Add `--serial SERIAL` when more than one board is attached. The commands leave flash alone.

* **Smoke** loads a small DDR executable, exercises the data path and writes a coordinate pattern into graphics RAM.
* **E1M1** loads the TP1 guest and embedded Doom v1.9 shareware IWAD. At 500,000 baud, the payload alone takes about 93 seconds on the wire. The host waits for the ROM's readback digest before starting the guest.
* **CPU baseline** uses `python3 tools/arty/bringup.py e1m1-cpu`. It loads the software renderer on the same FPGA design and checks the same native frame.
* **Results** are in `build/targets/<guest>/hardware/frame.idx` and `receipt.json`. The guest target is `arty-e1m1-smoke`, `arty-e1m1-game` or `arty-e1m1-game-tp1`. Only successful comparisons generate a receipt. Check its UTC timestamp and image hash when repeating a test.

LD4 indicates DDR calibration. LD5 indicates release of the CPU reset. LD6 latches execution in DDR. LD7 indicates a halted CPU. The default trap vector points at an unmapped instruction so an unhandled exception halts the core before it can continue in the loader. RESET requests another cold boot and invalidates both caches. Upload the guest again after reset. PROG clears the configuration.

## Reproduce without a board

```sh
cmake --build --preset default --target check-arty-e1m1
cmake --build --preset default --target check-arty-e1m1-game
cmake --build --preset default --target check-arty-e1m1-small-cache
cmake --build --preset default --target arty-a7-100t-e1m1
```

| Target | What it checks |
|---|---|
| `check-arty-e1m1` | Bridge stalls and resets, ROM handshake, invalid sizes, bad digest, rejected launch, trap recovery, smoke image readback, host protocol, board lint, synthesis and CPU, FIFO and TP1 proofs. The handshake test stops before launching the smoke image. |
| `check-arty-e1m1-game` | Adds a bad digest across two packets, launches the smoke program and reads its frame over the simulated UART. Then it preloads the DDR model and starts each game guest directly at the entry point. Both renderers must match the native frame. The TP1 guest must also issue accelerator writes. |
| `check-arty-e1m1-small-cache` | Repeats the TP1 game check with an 8 KiB instruction cache. |
| `arty-a7-100t-e1m1` | Routes the headless image and verifies the clocks, DDR pins and packed bitstream. |

The guest checks `gametic == 1`, episode 1, map 1 and active level play with demo playback disabled. The native run uses the software renderer with the same `-warp 1 1 -skill 3` settings. Its frame SHA-256 is pinned in [CheckE1M1.cmake](../../firmware/examples/doomgeneric/CheckE1M1.cmake). The [board renderer adapter](../../firmware/examples/doomgeneric/e1m1_tp1.c) stages source texels, full 64×64 flats, light tables and descriptors in local graphics RAM. Each pool waits for completion before reusing live slots. Software retains access for drawing and readback. The guest fences outstanding work before reporting completion.

## Memory and clock ownership

The [firmware profiles](../../cmake/designs/ArtyE1M1Map.cmake) give each program its own [linker view](../../firmware/runtime/rom.ld) of the same physical memory. The loader hands off once. The guest establishes its own stack and never returns.

| Storage | Loader | E1M1 guest | DEMO1 guests, including LCD |
|---|---|---|---|
| Boot ROM, 16 KiB at `0x00000000` | Reset vector, loader and initial data | Unused | Unused |
| Scratch, 64 KiB at `0x10000000` | Stack, data and 4 KiB receive buffer | Unused | Stack grows down from `0x10010000` |
| Graphics SRAM, 256 KiB at `0x10040000` | Unused | 320×200 index buffer, TP1 staging starts at `0x10050000` | Same allocation, with [texture reuse](arty-a7-demo1.md#texture-reuse) |
| DDR image, 8 MiB at `0x20000000` | Writes and verifies uploaded bytes | Entry point, code, constants, IWAD and initial data | Same as E1M1 |
| DDR data, 8 MiB at `0x22000000` | Unused | Writable data, BSS, heap and stack | Writable data, BSS and heap |

The two DDR regions are linker allocations inside a single 256 MiB hardware window. [Startup](../../firmware/runtime/crt0.S) copies initialized data from the image to writable memory and zeros BSS. The [IWAD](../../firmware/examples/doomgeneric/wad.S) stays in the image. The hardware permits data writes throughout DDR and has no instruction-cache invalidation on stores. Keep executable code immutable from launch until reset.

### Instruction fetch

The [`rd32imd-arty-ddr` profile](../../cmake/designs/RiscDoomCore.cmake) keeps the load-use interlock and allows five outstanding fetches. This covers four clocks to deliver a hit and one to reuse the registered credit. The [SoC](../../rtl/soc/arty_e1m1_soc.v) counts accepted instruction-cache requests until their replies return, including old requests after a redirect. It drains those replies before switching back to the boot port. A data access to boot ROM wins over a simultaneous fetch. Instruction fetches outside ROM and DDR return zero, an illegal instruction.

### CPU data accesses

Scratch and DDR loads can start on the edge that accepts the CPU request. The scratch RAM and idle data bank sample the address early. Only an accepted request can produce a reply. A DDR load that arrives during tag clear or a store update waits in the registered request slot. Stores always use that slot.

The SoC can replace the slot when a registered peripheral reply moves into the CPU response register. The CPU sees that reply one clock later. The LSU checks alignment before issue. The [data interface](memory.md#data-reads-and-writes) marks only scratch, graphics SRAM and the full 256 MiB DDR window as guaranteed to return without an access fault. This classification says nothing about the time to completion. All other data accesses serialize until the core checks their replies. Boot ROM writes complete without changing storage. Writes to performance counters and accesses to unmapped data addresses fault.

The [data-port test ROM](../../tests/firmware/arty_data.S) runs on the boot model in `check-arty-e1m1`. It checks paired loads, masked stores followed by reads, a busy data cache and reset during a refill. It also checks the fault address, cause and PC and verifies that a younger store cannot change scratch. To rerun just this test after building the model and test ROM, use `ctest --preset default -R '^arty_e1m1[.]data$'`.

### DDR ordering

The [cache banks](../../rtl/memory/arty_cache_bank.v) are direct-mapped with 64-byte lines. The instruction bank holds 1,024 lines (64 KiB) and the data bank holds 512 (32 KiB). During instruction lookup the bank can accept one younger request. On a miss it saves that address, retries the original access after refill and replays the younger one. The data bank serializes lookups.

1. **Post a store.** Enqueuing the command in the [16-entry FIFO](../../rtl/memory/arty_cache.v) triggers the CPU store reply. Both banks use that FIFO for refills. A hit updates selected bytes before another data lookup. A miss leaves the resident line alone. This is write-through with no allocation on a store miss.
2. **Order a miss.** Both banks share one outstanding line refill. A store can post during an instruction refill. The data bank wins a new tie and a stalled older offer keeps its place. The first cold instruction refill after the loader jumps must follow older image stores. A data hit can return updated bytes while their store is still queued.
3. **Issue DDR requests.** The [DDR adapter](../../rtl/memory/arty_cache_ddr.v) expands a line read into four consecutive 128-bit requests. A store uses one masked request. A separate 16-entry ring records whether each outstanding reply is a read or a write. Only read replies write the selected cache bank.
4. **Publish the line.** The last beat writes the dual-clock RAM on the same memory edge that toggles completion. The CPU domain synchronizes that toggle before installing the tag and retrying the lookup.

The [cache regression](../../tests/rtl/arty_cache/cache_test.cpp) blocks requests and replies independently, fills both queues, checks cold fetches behind posted stores and injects reset during a partial refill. Its DDR model assumes ordered replies. The [controller pin regression](arty-a7-ddr3.md#reproduce-the-build-without-a-board) tests the other side of that contract.

### Graphics ordering

TP1 and graphics SRAM run together at 25 MHz. The [graphics bridge](../../rtl/soc/arty_graphics.v) sends CPU accesses to both through a single 16-entry FIFO. An output register holds a request while TP1 is stalled. A successful store response means the FIFO accepted the write. Earlier staging writes reach SRAM before the following GO can start.

Reads enter the same queue and block younger CPU accesses until their reply returns. A framebuffer read sees earlier CPU writes. A STATUS read can still report busy while TP1 draws. Poll until busy clears before reusing staging memory or reading completed pixels. The STATUS queue count describes TP1's internal work and excludes the bridge FIFO.

The CPU and TP1 use the [same permission decoder](../../rtl/peripherals/texel/texel_pipeline_v1_access.v). Partial register accesses, undefined offsets and reads of write-only fields fault locally and never enter the FIFO. Invalid job contents remain [TP1 STATUS errors](texel-pipeline.md). In the LCD build, [PRESENT](arty-a7-lcd.md#data-path) uses the same ordered path after the software fence. LCD configuration, palette updates and status stay in the CPU domain.

### Clock crossings

The [board wrapper](../../rtl/boards/arty_a7_e1m1.v) waits for both PLLs to lock and RESET to be released, then holds the controller in reset for 2¹⁹ controller clocks (about 6.29 ms). The [reset sequencer](../../rtl/boards/arty_reset.v) samples calibration at 83⅓ MHz. Any low sample clears the shared run signal. Release requires 20 consecutive high samples, so even a one-cycle dropout holds the adapter in reset for at least 240 ns, six graphics periods. The 25 MHz graphics domain takes two samples of this registered signal. The 65 MHz CPU waits for both a two-stage synchronizer on the same signal and four samples of graphics release. The direct path stops the CPU before a cleared completion toggle can be mistaken for a new acknowledgement.

Run `check-arty-ci` for the [reset regression](../../tests/rtl/arty_reset/arty_reset_test.v). The harness independently delays the two routes to the synchronizers by up to one controller period. It interrupts cache refills and a [guest](../../tests/firmware/arty_reset.c) driving DDR, scratch, TP1 and LCD transfers. It checks command and completion counts and requires the guest to finish a fresh self-check. A negative control bypasses the direct CPU reset and must observe a phantom completion. The memory model cancels outstanding responses on reset. A controller that retains responses across loss of calibration would need its own drain or reset protocol.

On cold reset the [DDR wrapper](../../rtl/memory/xc7_ddr3.v) masks commands and replies until the old calibration clears. In [pinned UberDDR3](https://github.com/AngeloJacobo/UberDDR3/blob/8421f916c76f165d271704ad088f4a0ca7e4e3ca/rtl/ddr3_controller.v#L2141-L2165), controller reset clears the read and ACK pipeline. The pending stages clear at lines 966–980. After training the calibration state stays in `DONE_CALIBRATE` (lines 3358–3366). The short calibration pulses in the regression model a hypothetical controller with the same cancellation guarantee. The [pin regression](../../tests/rtl/ddr3_controller/controller_test.sv) checks retraining with an outstanding read.

Cold reset cancels pending work and invalidates cache tags. Scratch and graphics SRAM retain writes already made. Reload the DDR image after reset. The [FIFO proof](../../tests/rtl/async_fifo/Proof.cmake) checks ordering and capacity, including the 16×64 DDR and 16×71 graphics queues. Its [reset assumptions](../../tests/rtl/async_fifo/async_fifo_properties.svh) require both sides to assert reset together and sample it before either side resumes. The proof permits staggered release. It does not cover the board's synchronization delays on reset assertion.

The [route check](../../cmake/flows/xc7/verify.py) requires paths in both directions between the CPU and each peripheral clock. It bounds every reported crossing to the shorter clock period. Timing estimates alone cannot establish metastability margins, DDR eye width or board stability across operating conditions.

## Serial protocol and benchmark scope

The [ROM loader](../../firmware/examples/arty-e1m1-boot/main.c) answers `?` with `BOOT` and a newline. `L` takes two little-endian words for padded byte length and [word digest](../../tools/arty/pixels.py). A zero, unaligned or oversized length returns `!`. The ROM accepts with `<` and acknowledges each 4 KiB block, including the final partial block, with `.`. Wait for each acknowledgement so the one-byte UART receive register cannot overrun while the ROM copies the block from scratch to DDR.

The ROM reads the entire image through the CPU data path and sends `V` and the computed digest. A match enables `G`, which returns `+` and jumps to `0x20000000`. Otherwise `G` returns `!`. This checks for accidental transfer errors in CPU-visible data. Reads can hit the data cache. Use the [standalone DDR test](arty-a7-ddr3.md) for direct memory checks and load only trusted executables.

The guest sends `SMOK` or `E1M1` followed by a newline. Send `m` to read eight little-endian 32-bit counters, `r` for the raw row-major indices and `?` to repeat the marker. The [host tool](../../tools/arty/e1m1.py) checks lengths, digest, execution counters, all indices and the trailing marker.

The [counters](../../rtl/soc/arty_perf.v) start at the first retired DDR instruction and freeze on the first counter read. They record clocks, instructions retired, instruction-cache requests, instruction line refills, instruction wait cycles, data-cache requests, data line refills and data wait cycles. The request counts include hits. Wait cycles include normal access latency and can overlap with each other and with execution. The interval includes C startup, WAD processing, level setup, rendering and the final fence. It excludes upload and serial readback. At 65 MHz the 32-bit cycle counter wraps after about 66 seconds. [DEMO1 timing](arty-a7-demo1.md) uses UART frame markers for sustained playback.

## Measured behavior

The results below describe the original two-slot E1M1 build (`afbf249`). It used 100 RAMB36E1 and 18 RAMB18E1 primitives, equivalent to 109 of 135 full blocks. CPU, DDR controller and graphics clocks ran at 65, 83⅓ and 25 MHz. With seed 4, the original routed estimates were 71.02, 93.88 and 42.83 MHz respectively. A second placement at seed 6 also met all three targets. The estimates do not qualify operation at the higher rates. See [DEMO1](arty-a7-demo1.md) for the subsequent hardware measurements.

### Is instruction capacity the bottleneck?

The two Verilator profiles run the same TP1 guest at the same three clock rates with a 32 KiB write-through data cache and an ordered DDR latency model. In both runs, TP1 issued 23,142 SRAM writes and the guest produced the pinned frame.

| I-cache | Instruction line refills | Data line refills | Clocks through first frame |
|---|---:|---:|---:|
| 8 KiB | 50,260 | 59,079 | 84,402,046 |
| 64 KiB | 2,695 | 59,079 | 83,471,192 |

More instruction capacity cut refills by 94.6% but saved only 1.1% of total clocks. That comparison isolates capacity and conflict misses. It says little about the cost of a hit, a redirect or a later gameplay frame.

The larger improvement came from reducing the number of transfers. With 64 KiB of instruction cache, the original byte-oriented copy and fill loops produced 3,039,728 DDR writes and took 144,303,201 clocks. [Aligned word copies and fills](../../firmware/examples/doomgeneric/e1m1_memory.c) reduced that to 1,382,846 writes and 83,471,192 clocks, a 42.2% reduction in elapsed cycles. The [current build](../../firmware/examples/doomgeneric/CMakeLists.txt) links these routines into both the E1M1 and DEMO1 board guests. Run the guard and tail checks on the interpreter and RTL after building the firmware suites with `ctest --preset default -R 'firmware[.]arty-e1m1-memory'`.

### Arty readback

Three pairs of cold boots on one Arty A7-100T alternated `e1m1-cpu` and `e1m1`. Each command reloaded the same bitstream, recalibrated DDR, transferred the selected guest and compared its returned frame. All six measurements below matched the native SHA-256 `d52e4c6b5a93bef31d1439678d8d529c3970f97e26b559cb31bde6e3d325511f`.

| Renderer | Run 1 clocks | Run 2 clocks | Run 3 clocks | Median at 65 MHz | I refills per run |
|---|---:|---:|---:|---:|---:|
| RD32IMD software | 78,703,491 | 78,780,699 | 78,710,640 | 1.210933 s | 3,713 |
| RD32IMD and TP1 | 78,852,000 | 78,849,043 | 78,771,473 | 1.213062 s | 2,695 |

The TP1 median was 2.13 ms longer (0.18%). The CPU stages texture and lighting data into graphics SRAM as part of this measurement. A draw-only comparison after loading the level would be needed to estimate a sustained rendering benefit. Use the on-chip counter divided by 65,000,000 for the interval. Host serial timing includes USB buffering. The simulated preload and physical boot also leave different data cache contents at entry, and the memory model uses a fixed response latency.
