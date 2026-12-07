# RISC-DOOM memory interface

## Instruction reads

Fetch uses 32-bit byte addresses and reads one aligned, little-endian instruction word per transaction. The memory adapter places the byte at `req_addr` in `rsp_data[7:0]`. Instruction reads may be speculative, so the SoC must serve them from memory where reads have no side effects.

| Signals | Contract at the rising clock edge |
|---|---|
| `req_valid`, `req_ready`, `req_addr` | Fetch offers an address independently of ready. Both valid and ready high accept one read. A stalled offer keeps valid asserted and its address stable until acceptance or reset. |
| `rsp_valid`, `rsp_data` | Memory returns exactly one response per accepted read, on a later edge. Fetch always accepts it. The single outstanding read identifies the response. |
| `out_valid`, `out_ready`, `out_pc`, `out_instruction` | Both valid and ready high transfer the instruction and its PC to decode. A stalled output holds its payload until transfer, redirect, or reset. |
| `redirect_valid`, `redirect_pc` | The controller supplies a four-byte-aligned target. A redirect suppresses output transfer on that edge. Fetch drops any buffered instruction and drains any stale memory transaction. If the request slot is available and no older offer is held, fetch offers the target on the redirect edge. The latest target wins, even if an older read is still stalled. |
| `reset` | Shared, synchronous, active high. Request and output valid are suppressed during reset. At the reset edge both endpoints cancel pending work. Memory must suppress subsequent replies for canceled reads. Fetch restarts at the aligned SoC parameter `RESET_PC` (default zero). |

Fetch may accept a replacement request on the edge that returns the previous response. A memory adapter retires the old transaction and records the new one on that edge. With a one-cycle response and decode ready, fetch delivers one instruction per clock after startup. The response goes directly to decode or, if decode stalls, into a one-word buffer.

After a sequential instruction, the next PC is its byte address plus four modulo 2³². The controller checks target alignment before redirecting. A target accepted on the redirect edge starts the new instruction stream. If refused, its offer remains stable until accepted or reset. A subsequent redirect supersedes that target while preserving any held bus offer and discarding its eventual response.

The interface currently represents successful instruction reads. A system that reports instruction-access faults will need response status carried alongside the PC, subject to the same stale-response rules.

## Data reads and writes

The controller issues a load or store only once it can commit the memory access. This applies to reads as well as writes because an MMIO read can acknowledge a device event. Address generation adds the base register and signed byte offset modulo 2³² before issue. The controller retains the instruction PC and destination register until completion.

| Signals | Contract at the rising clock edge |
|---|---|
| `issue_valid`, `issue_ready` | Both high transfer one operation. `issue_store` selects the store class, `issue_operation` is the decoder’s class-local operation, `issue_addr` is the effective byte address, and `issue_data` supplies the store operand. The source holds its offer until transfer or reset. |
| `req_valid`, `req_ready` | Both high accept one memory access. The LSU holds the request stable while stalled. `req_addr` is the aligned word address, `req_write` selects a store, and `req_mask[i]` selects the byte at `req_addr + i` for either a read or a write. On stores, lane `i` comes from `req_data[8*i +: 8]`. The adapter accesses only selected bytes. |
| `rsp_valid`, `rsp_data` | Memory pulses one response on a later edge for each accepted request. A read returns selected bytes in their original lanes. A write receives an acknowledgement after its side effect. The LSU always accepts the response. |
| `out_valid`, `out_ready` | Both high transfer one completion. Its payload stays stable while stalled. `out_addr` is the original effective byte address. `out_data` holds the extended load result, or zero for a store or fault. `out_illegal` and `out_misaligned` identify faults for the controller to handle before writeback. |

The LSU checks the operation first, then its natural alignment. A fault completes locally before any bus request. Byte accesses permit every address, halfwords require bit 0 clear, and words require bits 1 and 0 clear. For example, `sh` of `0x1234` at `0x1002` issues address `0x1000`, mask `1100`, and bytes `0x34` and `0x12` in lanes 2 and 3.

For a legal, aligned access, an idle LSU offers the bus request during the first eligible MEM cycle. A ready adapter can accept it on the same edge that transfers the operation from MEM to the LSU. If the adapter stalls, the LSU still takes ownership on that edge and holds the request unchanged until acceptance or reset. With a ready synchronous SRAM, the next edge delivers the response to MEM and the following edge retires the instruction. Independent accesses can reach SRAM every two clocks.

For a successful access, the LSU offers completion on the response edge. MEM can consume the extended load value or store acknowledgement immediately. If MEM stalls, the LSU captures the payload and holds it until transfer. One issue remains active through completion. Shared synchronous reset suppresses issue acceptance, bus requests, and output transfers, and both endpoints discard pending replies. An accepted store is irrevocable across reset. The adapter must preserve its side effect and suppress its canceled acknowledgement. The data port currently assumes successful memory responses.

## Pipeline ordering

The base core uses the registered memory response and the fetch stall buffer as its IF/ID boundary. Decode reads the register file, then EX computes arithmetic results, transfer targets and effective byte addresses. MEM holds the instruction through its LSU response. WB retires successful instructions and resolves redirects, CSRs, synchronous faults and external interrupts.

Decode takes each operand from its youngest pending writer in EX, MEM or WB, or from the register file if there is no pending writer. ALU and upper-immediate results are available in EX. A load can forward the extended value when the LSU completes successfully in MEM. Until then its consumer stalls, even if an older value is available for the same register. Jump links and CSR reads become available at WB. Store addresses and store data use the same forwarding paths. Register zero creates no dependencies, and store issue remains subject to the retirement and flush rules below.

With RD32IM selected, MEM holds the destination and issues one multiply/divide request using the forwarded operands. Dependent instructions can consume the result on the completion cycle. Multiply and divide share an adder. Radix-4 Booth multiplication processes 17 digits, including the extension bits for unsigned high products, and registers its result on the 18th clock after acceptance. Division and remainder take 32 iterations and register their result on the 33rd clock. Both memory and arithmetic requests obey the same in-order issue boundary.

With Tier 1 D enabled, `d.spot` forwards its result from EX. For `d.lbux`, both address operands participate in dependency checks. EX computes the register sum, and MEM issues a regular unsigned byte read through the LSU. `d.fixmul` selects bits 47:16 from the Booth result. For a nonsaturating `d.fixdiv`, the divider starts with the upper 16 bits of the numerator magnitude in the remainder register and the lower 16 bits shifted into the dividend. This generates the scaled quotient in the ordinary 32 division steps. A saturating request registers the limit on the acceptance edge.

A redirect or fault at WB invalidates every younger stage and takes priority over LSU issue. Consequently every accepted data request is on the committed path, including MMIO reads with register zero as their destination. Fetch may finish a speculative instruction read while the core is halted. Decode and the data port stay idle until reset.

An enabled external interrupt can flush younger work at the same boundary as an ordinary retirement. Once MEM issues a request to the LSU or multiply/divide unit, the core defers interrupt entry until its result can retire. This also protects side-effecting reads and stores whose bus requests have been offered under backpressure. An empty WB retains the next architectural PC, including the target of a retired redirect, so interrupt entry can proceed during a fetch stall. The [interrupt entry rules](../isa/risc-doom.md#external-interrupt) specify the saved state.

At a rising edge, `retire_valid` identifies a successful instruction at `retire_pc`. `wb_write` qualifies an actual register-file write with `wb_rd` and `wb_data`. A store retires after memory acknowledges the accepted write.

## Executing code written to RAM

For coherent, uncached executable RAM, the memory adapter must make a completed store visible to subsequent instruction reads by the time it acknowledges the store. Firmware can then store the new words and execute an unchanged `jal` or `jalr` into the updated region. In-order retirement puts the store acknowledgement before the jump redirect. Fetch discards any old target word and reads the target again.

Fallthrough into rewritten code can consume a prefetched word. A system with noncoherent instruction storage or caches needs a platform-specific synchronization operation before the jump.

## Base SoC ROM

The base profile maps 16 KiB of ROM at address zero. The external port presents a byte offset and samples one aligned 32-bit word on the rising edge. A data load takes priority over a simultaneous instruction request. Fetch retains the stalled request and retries on the next available edge. Each accepted read receives its own response. A ROM store completes without modifying storage.
