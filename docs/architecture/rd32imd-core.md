# RD32IMD on the Arty A7

The [Arty SoC](arty-a7-soc.md) runs a single-issue, in-order [RISC-DOOM core](../../rtl/cores/risc_doom/risc_doom_core.v) at 65 MHz. It can retire one instruction per cycle and accept a second data access before the first retires. A younger instruction can only cause an irreversible device effect when older instructions can no longer squash it.

## Which core is in the bitstream?

[ArtyGameMap.cmake](../../cmake/designs/ArtyGameMap.cmake) selects `rd32imd-arty-ddr-btb64-skid` for the loader and guests. The [SoC manifest](../../cmake/designs/ArtyGameSoc.cmake) uses the same profile for hardware and simulation. The LCD and headless DDR builds share this core.

| Selection in [RiscDoomCore.cmake](../../cmake/designs/RiscDoomCore.cmake) | Effect |
|---|---|
| `rd32i` | Base integer instructions, registers, load/store unit (LSU), control transfers and precise traps |
| `rd32im` | Adds integer multiply, divide and remainder |
| `rd32imd` | Adds the [D instructions](../isa/risc-doom.md#d-extension-tier-1) for fixed point, texture indexing and indexed byte reads |
| `rd32imd-arty-ddr` | Same ISA as `rd32imd`. Inherits `load_use=interlocked` and sets `fetch_depth=5`. The ordinary RD32IMD defaults are deferred load use and depth two. |
| `rd32imd-arty-ddr-btb64` | Adds the [64-entry branch target buffer](#optional-branch-target-buffer) to the interlocked five-credit profile. |
| `rd32imd-arty-ddr-btb64-skid` | Adds the [one-entry fetch buffer](memory.md#micro-architecture-knobs) without changing instruction latency. |
| `rd32imd-arty-ddr-pipelined-final` and `rd32imd-arty-ddr-btb64-pipelined-final` | [Multiplier experiments](../results/arty-multiplier.md) with the same two DDR profiles and iterative divider. |

The Arty uses full forwarding, response-edge load bypass, issue-edge LSU offers, same-edge branch repair and a 64-entry branch target buffer with backward prediction on a miss. Multiply uses iterative radix-4 Booth and divide uses iterative radix-2. The pipelined multiplier and 19-stage divider belong to other profiles. `icache_index_bits=0` disables the optional cache **inside the core**. The [Arty cache](../../rtl/memory/line_cache.v) outside it supplies the 64 KiB instruction and 32 KiB data caches.

## From fetch to retirement

```mermaid
flowchart TB
    I["ROM or I-cache"] --> F["IF · 5 credits"]
    F --> D["ID · decode and operands"]
    D --> X["EX · ALU, compare, address"]
    X --> M["MEM · issue"]
    M <-->|"one request"| A["Iterative mul/div"]
    M --> L["LSU · 2 slots"]
    L <--> B["SoC data port"]
    M -->|"metadata"| Q["2 completion slots"]
    L -->|"result or fault"| Q
    Q -->|"oldest ready"| W["WB · commit"]
    M -->|"non-memory, queue empty"| W
    W -.->|"repair or trap"| F
```

The diagram follows instruction ownership. Forwarding and speculative fetch steering are described below. Signal prefixes `d_`, `x_`, `m_`, `q_` and `w_` identify decode, execute, memory, the completion queue and writeback in the integrated RTL.

1. **IF.** [Fetch](../../rtl/cores/risc_doom/risc_doom_fetch.v) distinguishes accepting an address, receiving a word and handing that word to decode. Five credits cover pending and buffered reads, including stale replies still owed. Storage wraps at eight entries. A fresh reply can go straight to decode when the buffer is empty.
2. **ID.** [Decode](../../rtl/cores/risc_doom/risc_doom_decode.v) selects the unit and its local operation. Disabled encodings are illegal. For each used source other than `r0`, the core checks EX, MEM, queued results from newest to oldest, WB, then the [register file](../../rtl/cores/risc_doom/risc_doom_regfile.v). An unavailable youngest result stalls decode even if an older value is ready. When EX can advance, that stall inserts a bubble. Otherwise EX retains its packet.
3. **EX.** [Execution](../../rtl/cores/risc_doom/risc_doom_core_ex.v) forwards ALU, upper-immediate and `d.spot` results. A dedicated comparison uses the operands directly for branches. An indexed `d.lbux` adds two registers here and becomes an ordinary unsigned byte load in MEM. Jump links and CSR reads wait for WB.
4. **MEM.** A load or store leaves MEM on LSU acceptance. An [iterative arithmetic](../../rtl/cores/risc_doom/risc_doom_muldiv.v) operation waits for an empty completion queue, issues once on `ext_valid && ext_ready`, and holds MEM through `ext_done`. The result can then forward to decode. The same unit implements `d.fixmul` and `d.fixdiv`.
5. **Queue and WB.** Every accepted memory operation carries PC, destination and control metadata in the two-entry completion queue. The [LSU](../../rtl/cores/risc_doom/risc_doom_lsu.v) separately tracks addresses, byte lanes, extension and replies for memory operations only. A non-memory result takes the direct WB path only when the queue is empty. Otherwise it queues in order or waits for space. A full queue returns credit on the next cycle after a pop. Only [commit](../../rtl/cores/risc_doom/risc_doom_commit.v) can retire an instruction, write registers or update trap state.

### A load followed by a dependent store

For a ready core test bus with next-cycle replies, the [directed test](../../tests/rtl/risc_doom/core/core_test.cpp) checks these edges. The Arty adapter adds its own [data path latency](arty-a7-e1m1.md#cpu-data-accesses).

| Edge | Arty core profile |
|---|---|
| N | The load is accepted. The dependent store waits in ID. |
| N + 1 | The successful head reply forwards its extended value to ID. The store enters EX and the load enters WB. |
| N + 2 | The load retires. The store enters MEM. |
| N + 3 | The LSU offers the store. A ready adapter accepts it. |

The default deferred profile can offer that store at N + 2 by feeding the reply directly into EX. Interlocking removes that path. Independent guaranteed-success requests can still issue on adjacent cycles. For a posted write, the adapter can acknowledge a queue entry well before the device performs the work. See [DDR ordering](arty-a7-e1m1.md#ddr-ordering) and [graphics ordering](arty-a7-e1m1.md#graphics-ordering).

### What reset cancels

MEM can calculate whether a slot will be free before reset reaches the pipeline. The LSU reports capacity through `issue_available`. WB supplies `irq_pending` and `flush_pending` for that calculation, including the effect of an interrupt-enable write in WB. Outside reset, a valid MEM instruction releases its slot exactly when it completes.

Reset still suppresses LSU acceptance, execution requests, queue insertion, redirects, retirement and register writes on the same edge. It clears the valid bits. In the optional pipelined multiplier the product rows and operation can change on that edge. The next multiply writes both as it enters MEM, before it can use the product. See the [reset checks and placement results](../results/arty-timing-margin.md).

## Redirects and faults

* On a table miss, decode predicts an aligned backward branch or direct jump taken. EX sends a correction once, even while stalled. WB keeps a correct prediction, repairs a loop exit to PC + 4, or redirects to an unpredicted taken target. WB steering wins over a younger prediction. Fetch discards buffered words and drains older replies, including the response to any offer already held on the bus.
* Queued taken or predicted transfers, illegal instructions and system instructions other than CSR reads block younger data issue. A WB flush suppresses new issue and clears younger packets. The LSU rejects misalignment locally. A possibly faulting access blocks subsequent data issue through its completion. This relies on the SoC honoring [`dmem_req_can_fault`](memory.md#data-reads-and-writes) for every accepted access.
* A synchronous fault suppresses retirement and writeback, records the faulting PC, and takes priority over an interrupt. Trap entry and `tret` flush at WB and steer fetch on the next cycle. In cores using [external interrupts](../isa/risc-doom.md#external-interrupt), the handler waits for held offers and accepted work to drain. The [Arty integration](../../rtl/soc/cached_soc.v) ties the interrupt input low.
* Hardware starts at PC zero. The reset trap vector is `0x00004000`, just beyond the boot ROM. Unless software changes the vector, a fault fetches an illegal zero word there. A second fault while handling the first latches `halted` until reset. The [board loader](arty-a7-e1m1.md) requires a fresh upload after reset.

### Optional branch target buffer

The default `branch_target_buffer=0` keeps the backward-branch policy above. The `rd32imd-arty-ddr-btb64` and `rd32imd-arty-ddr-btb256` profiles change that one knob. Both use pipelined fetch, the same ISA and the same cache sizes.

1. **Lookup.** On an accepted fetch, the [BTB](../../rtl/cores/risc_doom/risc_doom_btb.v) reads the entry for the next sequential word. The synchronous bank holds a full tag, the last direction and a word-aligned target. The first address after a redirect or a predicted transfer uses the decode fallback. Stalls hold the lookup.
2. **Speculation.** Fetch records the hit, direction and chosen successor in one 32-bit slot per live request. Accepting a request fixes its successor even if the table changes while memory stalls. A redirect discards the old metadata. Stale responses drain without consuming new slots.
3. **Validation.** Decode predicts aligned direct `jal` instructions taken. A conditional branch uses the recorded direction on a hit and the backward rule on a miss. Decode checks the opcode and target against the accepted successor. EX corrects a mismatch once, before a younger instruction can advance. This also recovers from a trained PC that now holds a store, an illegal word or an indirect jump.
4. **Resolution.** WB compares the actual outcome with the validated prediction. Older traps, interrupts and repairs take priority. Only retired conditional branches and direct jumps train the table. A simultaneous read and write of one entry returns the old contents. Reset invalidates all entries and the pending lookup without clearing the bank.

On BTB cores the incoming WB packet carries its fall-through address. A nonempty queue supplies the PC before the memory reply arrives because direct completions cannot pass its head. This keeps a branch repair and the next fetch prediction from adding four twice in one cycle. The [core proof](../../tests/rtl/risc_doom/core/prove.ys.in) checks the value at the commit input for every valid packet, including queued completions. Other cores compute PC + 4 in WB.

An Arty instruction fetch outside executable memory returns the illegal word zero. It cannot read a device. A squashed word cannot raise a trap. The controller proof allows arbitrary prediction metadata so correctness is independent of table accuracy. A separate check connects the real redirect and interrupt wires before the proof replaces the fetch packet. Run `check-rtl-ci` to include both Arty predictor sizes and the depth-five fetch proof.

## How to check the boundary

```sh
cmake --build --preset default --target \
  risc-doom-core-rd32imd-arty-ddr-btb64-sim risc-doom-core-rd32imd-arty-ddr-btb64-proof \
  risc-doom-fetch-btb-depth-5-sim risc-doom-fetch-btb-depth-5-proof
ctest --preset default -R '^risc_doom\.(core\.rd32imd-arty-ddr-btb64|fetch\.btb-depth-5)\.'
```

The [core proof](../../tests/rtl/risc_doom/core/prove.ys.in) drives the actual decoder with arbitrary packets and register values. It checks [ordering and cancellation](../../tests/rtl/risc_doom/core/controller_properties.svh) and [commit behavior](../../tests/rtl/risc_doom/core/commit_properties.svh). [Fetch properties](../../tests/rtl/risc_doom/fetch/fetch_properties.svh) separately track a chosen read across stalls and redirects. These are safety checks. They assume the bus contract and cannot establish that memory will eventually reply. [Directed and randomized programs](../../tests/rtl/risc_doom/core/) exercise the integrated fetch, register file and arithmetic. The [board data test](../../tests/firmware/arty_data.S) exercises the SoC address classification, including a fault with a younger store.
