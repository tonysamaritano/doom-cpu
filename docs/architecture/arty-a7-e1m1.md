# E1M1 on the Arty A7-100T

This test boots RD32IMD from block RAM, transfers the game and IWAD over USB, executes the program from DDR3L and checks the first gameplay frame of E1M1. The host compares all 64,000 bytes of the on-chip index buffer with a native DoomGeneric run. The guest stops after that frame. There is no video output or continuous gameplay loop.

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

The short check covers both bridges with unrelated clocks, stalls and resets, ROM handshake, host protocol, board lint, synthesis and the CPU, FIFO and TP1 proofs. The [FIFO proof](../../tests/rtl/async_fifo/Proof.cmake) checks ordering, capacity and shared reset with independent clocks. Build `async-fifo-proof` to run it separately. The long check sends a corrupted image, checks rejection, loads the smoke program and reads its frame over the simulated UART. The game test runs both the CPU and TP1 guests. It preloads the DDR model and starts at the guest entry point to skip the multi-megabyte serial upload. Both must match the native frame. The TP1 run also requires accelerator writes to SRAM. The small-cache test repeats that game with an 8 KiB instruction cache. The final target routes and verifies the bitstream.

The guest checks `gametic == 1`, episode 1, map 1 and active level play with demo playback disabled. The native run uses the software renderer with the same `-warp 1 1 -skill 3` settings. Its frame SHA-256 is pinned in [CheckE1M1.cmake](../../firmware/examples/doomgeneric/CheckE1M1.cmake). The [board renderer adapter](../../firmware/examples/doomgeneric/e1m1_tp1.c) stages source texels, full 64×64 flats, light tables and descriptors in local graphics RAM. Each pool waits for completion before reusing live slots. Software retains access for drawing and readback. The guest fences outstanding work before reporting completion.

## Memory and clock ownership

| CPU address | Window | Use |
|---|---:|---|
| `0x00000000` | 16 KiB | Bitstream-initialized boot ROM and reset vector |
| `0x10000000` | 64 KiB | Boot stack, data and UART packet buffer |
| `0x10040000` | 256 KiB | Graphics SRAM. The 320×200 byte buffer starts here, with staging at `0x10050000` |
| `0x20000000` | 256 MiB | DDR3L. The first 8 MiB hold the executable and WAD |
| `0x22000000` | 8 MiB within DDR | Linked writable data, BSS, zone and stack |
| `0x40000000` | 8 bytes | UART |
| `0x40000040` | 64 bytes | TP1 registers |
| `0x40000080` | 32 bytes | Performance counters |

The [linker views](../../cmake/designs/ArtyE1M1Map.cmake) describe two programs on one [SoC](../../rtl/soc/arty_e1m1_soc.v). The ROM treats the application region as writable. The application treats it as immutable. A data store does not invalidate an instruction line, so code must remain unchanged from launch until reset.

The `rd32imd-arty-ddr` core keeps the load-use interlock and allows five outstanding fetches. This covers four clocks to deliver a hit and one to reuse the registered credit. The SoC counts accepted cache requests until their replies return, including old requests after a redirect. It drains those replies before switching back to ROM.

### CPU data accesses

Scratch and DDR loads can start on the edge that accepts the CPU request. The scratch RAM and idle data bank sample the address early. Only an accepted request can produce a reply. A DDR load that arrives during tag clear or a store update waits in the registered request slot. Stores always use that slot.

The SoC can replace the slot when a registered peripheral reply moves into the CPU response register. The CPU sees that reply one clock later. The LSU checks alignment before issue. Only scratch, graphics SRAM and the full 256 MiB DDR window guarantee success for every legal access. The decoder uses the configured base of each window. TP1 registers, the other peripherals, ROM and unmapped addresses remain serialized until the core checks their replies.

The [data-port test ROM](../../tests/firmware/arty_data.S) runs on the boot model in `check-arty-e1m1`. It checks paired loads, masked stores followed by reads, a busy data cache and reset during a refill. It also checks the fault address, cause and PC and verifies that a younger store cannot change scratch. To rerun just this test after building the model and test ROM, use `ctest --preset default -R '^arty_e1m1[.]data$'`.

### DDR ordering

The CPU has separate 64 KiB instruction and 32 KiB data caches. A store completes for the CPU when it enters the same 16-entry [queue](../../rtl/memory/arty_cache.v) used for both banks’ refills. A data hit updates the selected bytes through the CPU port before another lookup. A store miss leaves the resident line alone. A later miss, including the first instruction fetch after loading an image, must follow older stores through DDR. A data hit can finish while its write is still queued.

The [DDR request logic](../../rtl/memory/arty_cache_ddr.v) holds one command in an output register and tracks up to 16 outstanding beat replies in order. A line read issues four consecutive 128-bit requests. Only read replies write the selected bank. One refill owns that bank until the last beat is written and the completion toggle crosses back to the CPU. The CPU can continue posting stores during an instruction refill. Shared cold reset cancels queued work, clears both caches and restarts DDR calibration. The loader must reload the image.

### Graphics ordering

TP1 and graphics SRAM run together at 25 MHz. The [graphics bridge](../../rtl/soc/arty_graphics.v) sends CPU accesses to both through a single 16-entry FIFO. An output register holds a request while TP1 is stalled. A successful store response means the FIFO accepted the write. Earlier staging writes reach SRAM before the following GO can start.

Reads enter the same queue and block younger CPU accesses until their reply returns. A framebuffer read sees earlier CPU writes. A STATUS read can still report busy while TP1 draws. Poll until busy clears before reusing staging memory or reading completed pixels. The STATUS queue count describes TP1's internal work and excludes the bridge FIFO.

The CPU and TP1 use the [same permission decoder](../../rtl/peripherals/texel/texel_pipeline_v1_access.v). Partial register accesses, undefined offsets and reads of write-only fields fault locally and never enter the FIFO. Invalid job contents remain [TP1 STATUS errors](texel-pipeline.md). Shared reset discards queued commands and replies. SRAM retains writes that already took effect.

### Clock crossings

The CPU scratch RAM and caches stay outside graphics arbitration. The [DDR controller](arty-a7-ddr3.md) runs at 83⅓ MHz with a 333⅓ MHz memory clock. The route gate requires crossings in both directions between the CPU and each peripheral clock. It bounds every reported crossing to the shorter clock period so successive Gray pointer changes cannot overlap in transit. Timing estimates alone cannot establish metastability margins, DDR eye width or board stability across operating conditions.

## Serial protocol and benchmark scope

The ROM answers `?` with `BOOT` and a newline. `L` takes two little-endian words for padded byte length and [word digest](../../tools/arty/pixels.py). The ROM accepts with `<` and acknowledges each 4 KiB block, including the final partial block, with `.`. It reads the entire image back and sends `V` and the digest. A valid `G` returns `+` and jumps to the application. This checks accidental transfer errors. Use only trusted executables.

The guest sends `SMOK` or `E1M1` followed by a newline. Send `m` to read eight little-endian 32-bit counters, `r` for the raw row-major indices and `?` to repeat the marker. The [host tool](../../tools/arty/e1m1.py) checks lengths, digest, execution counters, all indices and the trailing marker.

Counters start at the first retired DDR instruction and freeze on the first counter read after rendering. They record clocks, instructions retired, instruction requests, instruction line refills, instruction wait cycles, data requests, data line refills and data wait cycles. Wait cycles include normal access latency and can overlap with each other and with execution. The interval includes C startup, WAD processing, level setup, rendering and the final fence. It excludes upload and serial readback. It cannot predict sustained frames per second.

## Measured behavior

The original two-slot 100T build used 100 RAMB36E1 and 18 RAMB18E1 primitives, equivalent to 109 of 135 full blocks. CPU, DDR controller and graphics clocks run at 65, 83⅓ and 25 MHz. With seed 4, the original routed estimates were 71.02, 93.88 and 42.83 MHz respectively. A second placement at seed 6 also met all three targets. The board checks the first frame at the configured rates. The estimates do not qualify operation at the higher rates. See [DEMO1](arty-a7-demo1.md) for the subsequent hardware measurements.

### Is instruction capacity the bottleneck?

The two Verilator profiles run the same TP1 guest at the same three clock rates with a 32 KiB write-through data cache and an ordered DDR latency model. In both runs, TP1 issued 23,142 SRAM writes and the guest produced the pinned frame.

| I-cache | Instruction line refills | Data line refills | Clocks through first frame |
|---|---:|---:|---:|
| 8 KiB | 50,260 | 59,079 | 84,402,046 |
| 64 KiB | 2,695 | 59,079 | 83,471,192 |

More instruction capacity cut refills by 94.6% but saved only 1.1% of total clocks. That comparison isolates capacity and conflict misses. It says little about the cost of a hit, a redirect or a later gameplay frame.

The larger improvement came from reducing the number of transfers. With 64 KiB of instruction cache, the original byte-oriented copy and fill loops produced 3,039,728 DDR writes and took 144,303,201 clocks. [Aligned word copies and fills](../../firmware/examples/doomgeneric/e1m1_memory.c) reduced that to 1,382,846 writes and 83,471,192 clocks, a 42.2% reduction in elapsed cycles. This optimization applies only to the E1M1 guests. The existing DEMO1 comparisons keep their original implementation. Run the guard and tail checks on the interpreter and RTL after building the firmware suites with `ctest --preset default -R 'firmware[.]arty-e1m1-memory'`.

### Arty readback

On one Arty A7-100T, alternate `e1m1-cpu` and `e1m1` for three pairs of cold boots. Each command reloads the same bitstream, recalibrates DDR, transfers the selected guest and compares its returned frame. All six measurements below matched the native SHA-256 `d52e4c6b5a93bef31d1439678d8d529c3970f97e26b559cb31bde6e3d325511f`.

| Renderer | Run 1 clocks | Run 2 clocks | Run 3 clocks | Median at 65 MHz | I refills per run |
|---|---:|---:|---:|---:|---:|
| RD32IMD software | 78,703,491 | 78,780,699 | 78,710,640 | 1.210933 s | 3,713 |
| RD32IMD and TP1 | 78,852,000 | 78,849,043 | 78,771,473 | 1.213062 s | 2,695 |

The TP1 median was 2.13 ms longer (0.18%). The CPU stages texture and lighting data into graphics SRAM as part of this measurement. A draw-only comparison after loading the level would be needed to estimate a sustained rendering benefit. Use the on-chip counter divided by 65,000,000 for the interval. Host serial timing includes USB buffering. The simulated preload and physical boot also leave different data cache contents at entry, and the memory model uses a fixed response latency.
