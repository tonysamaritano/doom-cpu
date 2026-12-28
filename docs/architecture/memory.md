# RISC-DOOM memory interface

The [Arty DDR3L port](arty-a7-ddr3.md#reuse-the-controller) is a separate 128-bit burst interface. Its addresses count 16-byte bursts. Connecting it to these byte-addressed CPU ports requires an adapter. See [RD32IMD on the Arty](rd32imd-core.md) for the five-credit fetch and interlocked load timing used by the DDR builds.

## CPU and adapter boundary

The [system module](../../rtl/soc/risc_doom_system.v) connects the core to two ordered ports. It compares each enabled slot's base and mask against the live data address, an adapter-supplied fetch PC and an optional held data address. Slot zero occupies the low 32 bits of each packed address table. Decode is combinational. The adapter decides when to accept a request and records the owner of each later reply.

Only a matching slot can certify that the live request cannot fault. It can make that promise for all accesses after the LSU alignment check, or for one operation after checking device permissions. An unmapped address never qualifies. A conservative classification leaves the final fault decision to the response.

The [local memory adapter](../../rtl/soc/risc_doom_soc.v) presents the live PC and data address. Its ROM, SRAM, UART, SPI and DMA slots guarantee success. TP0 and TP1 use their permission decoder. Data loads have priority on the shared ROM port. A configuration with no ROM window retains the external instruction port for all fetch addresses.

The [cached memory adapter](../../rtl/soc/cached_soc.v) presents a registered fetch PC and a held data address. A scratch or DDR load can also start directly from the live address at acceptance. If DDR stalls, the adapter retries from the held address. Only scratch, graphics SRAM and DDR qualify for the early no-fault promise. MMIO and stores always wait for the held offer. A previous response can release the slot on the same edge as its replacement.

Build `local-adapter-proof` to check every distinct registered local layout. The [proof](../../tests/rtl/soc/Proof.cmake) replaces the CPU with a master that holds stalled, aligned requests. The [monitor](../../tests/rtl/soc/adapter_properties.svh) checks the responding device, one-cycle reply after acceptance, fault status, success promises and cancellation on reset. It takes the expected TP fault from the device's own permission decoder. Unit and firmware tests check register permissions independently. The proof leaves array outputs arbitrary and makes no claim about when a stalled request will be accepted.

The `check-arty-ci` simulations run the [same two fault cases](../../tests/firmware/access_fault.inc) on local TP0, local TP1 and both cached Arty maps. A load from write-only DEST and a byte store to STATUS must trap with the correct cause, address and PC. Each faulting operation is immediately followed by a store that would zero a known SRAM word. The handler skips that store and the test checks the word and the load destination.

## Instruction reads

Fetch uses 32-bit byte addresses and reads one aligned, little-endian instruction word per transaction. The memory adapter places the byte at `req_addr` in `rsp_data[7:0]`. Instruction reads may be speculative, so the SoC must serve them from memory where reads have no side effects.

| Signals | Contract at the rising clock edge |
|---|---|
| `req_valid`, `req_ready`, `req_addr` | Fetch offers an address independently of ready. Both valid and ready high accept one read. A stalled offer keeps valid asserted and its address stable until acceptance or reset. |
| `rsp_valid`, `rsp_data` | Memory returns exactly one response per accepted read, on a later edge and in acceptance order. Fetch always accepts it. |
| `out_valid`, `out_ready`, `out_pc`, `out_instruction` | Both valid and ready high transfer the instruction and its PC to decode. A stalled output holds its payload until transfer, redirect, or reset. |
| `redirect_valid`, `redirect_pc` | The controller supplies a four-byte-aligned target. A redirect suppresses output transfer on that edge. Fetch drops buffered instructions and marks pending old-path reads stale. An older held bus offer stays valid through acceptance and its response is discarded. The latest target wins. |
| `reset` | Shared, synchronous, active high. Request and output valid are suppressed during reset. At the reset edge both endpoints cancel pending work. Memory must suppress subsequent replies for canceled reads. Fetch restarts at the aligned SoC parameter `RESET_PC` (default zero). |

Pipelined fetch reserves up to `fetch_depth` instruction slots, two by default. The circular buffer rounds storage up to a power of two for pointer wrap. The credit limit remains exact. A fresh reply writes the tail slot independently of decode readiness, including when decode consumes that reply directly. Each request reserves space for its PC and response, including any retained bus offer and buffered response. An instruction transfer to decode or the drain of a stale response returns its slot at the rising edge. New requests use registered availability without depending on the current response or decode readiness. A redirect can reclaim a buffered slot for its target on the same edge. With one-cycle memory and decode ready, fetch accepts a new request while the previous one returns and delivers one instruction per clock after startup.

After a sequential instruction, the next PC is its byte address plus four modulo 2³². The controller checks target alignment before redirecting. A retiring taken branch or jump can offer its target on the same edge. Trap entry, interrupt entry and trap return flush architectural work at WB and redirect fetch from the saved WB PC on the following clock. If an interrupt coincides with a retiring transfer, a speculative read of its target may be accepted first and will be discarded. A stalled offer always keeps its address until acceptance.

Decode predicts an aligned backward conditional branch taken and registers its target. EX steers fetch once, even if the branch waits for operands. The prediction travels with the branch to WB. A correctly predicted taken branch keeps its instruction stream. A loop exit redirects to PC + 4. An older WB redirect overrides the speculative target, and data accesses remain subject to the normal issue barriers.

The new stream can use available credit even while older stale reads drain. A subsequent redirect supersedes its target while preserving any held bus offer and discarding its eventual response.

The interface currently represents successful instruction reads. A system that reports instruction-access faults will need response status carried alongside the PC, subject to the same stale-response rules.

The optional instruction cache uses the same fetch interface. During lookup it can accept another address before it knows whether the current access hits. If that lookup misses, the cache saves the younger address and replays it after the fill. Hits can stream on consecutive clocks, and a younger access always responds after the older one. The cache derives acceptance and its RAM enable from registered state and request signals, independent of the tag comparison.

## Data reads and writes

Data accesses use aligned 32-bit words with little-endian byte lanes. EX computes the effective byte address modulo 2³², and MEM offers the request from registered address and operand state. The controller retains the original address, instruction PC and destination until retirement.

| Signals | Contract at the rising clock edge |
|---|---|
| `dmem_req_valid`, `dmem_req_ready` | Both high accept exactly one access. A stalled request holds valid and its payload until acceptance or shared reset. `dmem_req_addr` is the aligned byte address, `dmem_req_write` selects a store, and `dmem_req_mask[i]` selects the byte at address `dmem_req_addr + i` for either direction. A store supplies lane `i` in `dmem_req_data[8*i +: 8]`. |
| `dmem_req_can_fault` | For the offered address, direction and mask, zero guarantees a successful completion. One lets the adapter report an access fault and tells the core to serialize later data requests until the checked completion reaches WB. Classification is independent of ready, valid, and the current response. |
| `dmem_rsp_valid`, `dmem_rsp_data`, `dmem_rsp_fault` | On a later edge, memory returns exactly one response for the oldest accepted request. Consecutive valid cycles carry distinct responses. The core always accepts a response. A successful read returns the selected bytes in their original lanes. A successful write acknowledges its effect and has no defined response data. A faulting response reports an access fault and must have no memory or device effect. |

The LSU checks the operation and its natural alignment before offering the request. A fault at this point completes locally without a bus access. Byte accesses permit every address, halfwords require bit 0 clear, and words require bits 1 and 0 clear. For example, `sh` of `0x1234` at `0x1002` issues address `0x1000`, mask `1100`, and bytes `0x34` and `0x12` in lanes 2 and 3.

An accepted request belongs to the adapter and is irrevocable. Both sides keep acceptance order, so responses carry no transaction ID. The default and Arty DDR profiles use `DATA_OUTSTANDING=2`. The single-slot variant uses one. The LSU uses a FIFO to match each response to the accepted operation's width and byte offset. The controller uses an in-order queue for retirement metadata. The core offers a request only when registered state shows space for both its reply and its completion. When a completion transfers to WB on an edge, its LSU slot can be reused in the following cycle. A response on the current edge never supplies combinational credit to accept a new request on that edge.

An adapter can accept a new request and deliver a previous response on the same edge. A synchronous SRAM or one-cycle-hit cache can thus accept independent accesses on consecutive clocks. A variable-latency adapter must reserve a slot before accepting, keep replies ordered through a miss, and stop accepting when its registered capacity is exhausted. Memory response data, response validity, or a tag decision cannot feed same-cycle request admission, fetch request valid, or a RAM enable. Reserve capacity from registered state or buffer the request and response across the boundary.

Shared synchronous active-high reset suppresses handshakes. At its edge the core and adapter cancel pending replies and clear their transaction bookkeeping. Memory must preserve a store already performed and suppress its canceled acknowledgement. Device state resets according to each peripheral's reset contract.

The cached adapter can keep `dmem_req_ready` high during reset. The core holds `dmem_req_valid` low, so no request transfers. The graphics bridge exposes its registered return slot through `rsp_available` for this capacity check. Only `rsp_valid` delivers a reply, and reset clears the return slot.

## Pipeline ordering

Decode reads the register file and registers the absolute conditional branch target. EX compares branch operands and computes arithmetic results, jump targets and effective byte addresses. Memory instructions leave MEM after LSU acceptance. An in-order queue holds their architectural state until the matching completion can enter WB. Younger non-memory results queue behind older work even if their values are ready. WB retires successful instructions and resolves redirects, CSRs, synchronous faults and external interrupts.

Decode takes each operand from its youngest pending writer in EX, MEM, the completion queue or WB, or from the register file if there is no pending writer. ALU and upper-immediate results are available in EX. When an older load is accepted, a dependent instruction can enter EX with an operand marked for that load's queue slot. EX uses the extended value when the matching response completes successfully. The same completion can forward to a waiting decode operand. One-cycle memory adds one bubble between a load and its immediate consumer. The EX result passes through the MEM register before any data request can use it. Jump links and CSR reads become available at WB. Store addresses and store data use the same forwarding paths. Register zero creates no register dependency.

With RD32IM selected, MEM holds the destination and issues one multiply/divide request using the forwarded operands. Dependent instructions can consume the result on the completion cycle. Multiply and divide share an adder. Radix-4 Booth multiplication processes 17 digits, including the extension bits for unsigned high products, and registers its result on the 18th clock after acceptance. Division and remainder take 32 iterations and register their result on the 33rd clock. Both memory and arithmetic requests obey the same in-order issue boundary.

With Tier 1 D enabled, `d.spot` forwards its result from EX. For `d.lbux`, both address operands participate in dependency checks. EX computes the register sum, and MEM issues a regular unsigned byte read through the LSU. `d.fixmul` selects bits 47:16 from the Booth result. For a nonsaturating `d.fixdiv`, the divider starts with the upper 16 bits of the numerator magnitude in the remainder register and the lower 16 bits shifted into the dividend. This generates the scaled quotient in the ordinary 32 division steps. While idle, the divider prepares the saturation limit from the operand signs. Only an accepted saturating request publishes that limit on the following cycle. The iterative result is meaningful only when `ext_done` is asserted.

A redirect, trap or interrupt at WB suppresses data issue and invalidates younger pipeline work. A new access may be offered once older work can no longer squash it. The rule applies to every access, including cacheable loads and reads with register zero as destination. An MMIO read can acknowledge a device event. Guaranteed accesses may pipeline, and a possibly faulting request stops younger data issue until its completion has passed the fault check. A misaligned or failed request traps with its own PC and has no register or memory effect. Fetch may drain speculative instruction reads while the core is halted.

An enabled external interrupt can flush younger work at an ordinary retirement boundary. A pending enabled interrupt stops fresh data offers while the core drains irrevocable work, including any stalled offer that must finish its handshake and accepted M or D operations. This bounds the work ahead of interrupt entry when the adapter eventually accepts a held offer and returns all outstanding replies. The handler entry requires the interrupt level to remain asserted through the retirement boundary. An empty WB retains the next architectural PC during a fetch stall. [Interrupt entry rules](../isa/risc-doom.md#external-interrupt)

At a rising edge, `retire_valid` identifies a successful instruction at `retire_pc`. `wb_write` qualifies an actual register-file write with `wb_rd` and `wb_data`. A store retires after memory acknowledges the accepted write.

## Micro-architecture knobs

The sections above describe the default selection of every `RISC_DOOM_UARCH_*` knob. For programs that follow the platform’s code visibility rules, other settings preserve architectural results, memory ordering and the retired instruction stream.

| Knob value | Timing difference from the default |
|---|---|
| `fetch=serial` | One instruction slot. Every response enters the buffer, and fetch waits one idle cycle after decode takes or discards it. Independent instructions retire four clocks apart. |
| `fetch_skid=buffered` | Pipelined fetch can hold one packet before decode without adding a credit or a cycle. The [comparison proof](../../tests/rtl/risc_doom/fetch/skid_compare.sv) checks the same requests, predictions and deliveries as the default direct path. |
| `fetch_depth=3,4,5` | Pipelined fetch can keep more requests in flight across a longer instruction path. A redirect drains stale responses in request order. |
| `forwarding=none` | Decode stalls while EX, MEM, the completion queue or WB holds a writer of a source register, then reads the register file after the writeback edge. No operand is deferred to a load slot. |
| `load_bypass=registered` | The LSU captures every response and offers completion on the following cycle. |
| `load_use=interlocked` | Decode waits for a pending load when it is the youngest writer of a source. With forwarding enabled and one-cycle SRAM, the immediate consumer takes one extra cycle. Independent loads and stores can still issue on successive clocks. |
| `lsu_offer=registered` | An idle LSU registers a legal request and offers it to the bus on the next cycle. Issue is still acknowledged only when the bus accepts it. |
| `redirect_offer=next-cycle` | A redirect records its target, and fetch offers it on the following cycle. |
| `multiplier=radix2` | Multiplication adds one partial product per iteration and registers its result on the 33rd clock, like division. |
| `multiplier=pipelined-final` | EX registers the two remaining Booth reduction rows. MEM adds them and forwards the selected product word, including bits 47:16 for `d.fixmul`. Independent products can issue on successive clocks. |
| `divider=pipe19` | A 19-stage radix-4 pipeline accepts independent divides on successive clocks. Dependencies wait for the earlier destination, and other instruction classes wait for the divide burst to drain. Backpressure holds operands and instruction metadata together. A flush discards younger results. |
| `data_outstanding=1` | The LSU and completion queue hold one data access. The next access waits for its completion. |
| `branch_predict=none` | Backward branches resolve at WB like every other taken transfer. |
| `branch_target_buffer=64,256` | [Predict direct transfers during fetch](rd32imd-core.md#optional-branch-target-buffer) and predict aligned direct jumps on a miss in decode. Requires pipelined fetch and the backward rule. The default is zero entries. |

## Executing code written to RAM

For coherent, uncached executable RAM, the adapter must make each store visible to new instruction reads by the time it acknowledges the store. Enter rewritten code with an unchanged indirect `jalr` after the stores. The [core regression](../../tests/rtl/risc_doom/core/core_test.cpp) checks both the first and repeated transfer with fast and stalled stores.

A predicted direct `jal` can fetch the old target before a store completes. Neither a direct jump, a conditional branch nor fallthrough guarantees a fresh fetch. Separate noncoherent instruction storage or caches require platform-specific synchronization before entry.

## SoC adapters

The base profile maps 16 KiB of ROM at address zero. The external port presents a byte offset and samples one aligned 32-bit word on the rising edge. A data load takes priority over a simultaneous instruction request. Fetch retains the stalled request and retries on the next available edge. ROM stores are acknowledged and discarded. A data access outside all enabled address windows raises an access fault with the effective byte address in `trap_value`. Faulting loads preserve their destination register. Faulting accesses have no memory or device effect.

The [base SoC](../../rtl/soc/risc_doom_soc.v) synchronous SRAM, shared ROM, UART, SPI and DMA register adapters each respond one cycle after acceptance. The SRAM services CPU accesses first and records the owner of each accepted read so a DMA reply reaches the DMA engine. UART and SPI backpressure comes from device state and arbitration. DMA register readiness can also depend on an in-progress transfer. The SoC preserves order across destinations even when one request responds while another destination accepts. It sets `dmem_req_can_fault` for unmapped addresses and accesses rejected by an enabled texel register decoder. An unmapped request receives a fault response one cycle after acceptance. The [Arty data port](arty-a7-e1m1.md#cpu-data-accesses) has its own fault classification and timing.

## Cycle timer and interrupt levels

The [irq_timer](../../rtl/peripherals/irq_timer/irq_timer.v) accepts one aligned full word per clock and replies one cycle later. Its [register list](../../cmake/designs/IrqTimer.cmake) generates byte offsets for software and word indices for RTL. Partial accesses, wrong directions and unused words fault without effects. Reads sample state before the accepting edge. Reset cancels requests and replies.

| Offset | Register | Access | Effect |
|---|---|---|---|
| 0, 4 | COUNT_LO, COUNT_HI | Read | CPU cycles since reset. Read high, low, high and retry if the high words differ. |
| 8 | COMPARE_LO | Write | Stage the low half without touching the active deadline. |
| 12 | COMPARE_HI | Write | Commit both halves using the last staged low word and clear the timer source. |
| 16 | PENDING | Read | Raw levels. Bit 0 is the timer. Bits 1 through SOURCE_COUNT are external inputs. |
| 20 | ENABLE | Read/write | Reset to zero. Each set bit enables its source. Unused bits read as zero. |

One owner writes both halves with interrupts masked. The staged word and deadline reset to all ones. A deadline of all ones disables the timer. On each running edge except a commit, the timer samples whether the unsigned count has reached the active deadline. This adds one clock of latency. An overdue deadline reasserts on the edge after commit. Do not schedule across the 64-bit wrap.

Outside reset, IRQ reports the enabled levels sampled one clock earlier. Masking and reading leave sources intact. Acknowledge external levels at the device. Acknowledging the last event must clear its level on the accepting edge. With a direct one-cycle reply and load bypass, the CPU can take an interrupt two clocks after acceptance. Another IRQ register would let a stale level trigger a trap at that boundary. The [transition proof](../../tests/rtl/irq_timer/irq_timer_properties.svh) checks every starting count, including low-word carry, and the [bus regression](../../tests/rtl/irq_timer/irq_timer_test.cpp) checks consecutive accesses and interrupt timing.

## Input levels

The [input register](../../rtl/peripherals/input_levels/input_levels.v) samples each active-high pin independently through two flip-flops. A full-word read returns the synchronized levels from before the accepting edge. Writes and partial reads fault. Reset clears both stages and cancels outstanding replies.

The [proof](../../tests/rtl/input_levels/input_levels_properties.svh) checks the digital transitions. Starting with edge 1 after reset, a read accepted at COUNT `c` takes place on edge `c + 1` and sees pins from edge `c - 1`. A pin held from reset first reads high at COUNT 2. The [phase check](../../tests/rtl/input_levels/input_phase.sv) samples the timer and input register together.

Pins can settle on different cycles. Software must debounce each bit and can miss pulses between reads.
