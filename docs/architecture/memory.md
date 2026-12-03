# RISC-DOOM memory interface

## Instruction reads

Fetch uses 32-bit byte addresses and reads one aligned, little-endian instruction word per transaction. The memory adapter places the byte at `req_addr` in `rsp_data[7:0]`. Instruction reads may be speculative, so the SoC must serve them from memory where reads have no side effects.

| Signals | Contract at the rising clock edge |
|---|---|
| `req_valid`, `req_ready`, `req_addr` | Fetch offers an address independently of ready. Both valid and ready high accept one read. A stalled offer keeps valid asserted and its address stable until acceptance or reset. |
| `rsp_valid`, `rsp_data` | Memory returns exactly one response per accepted read, on a later edge. Fetch always accepts it. The single outstanding read identifies the response. |
| `out_valid`, `out_ready`, `out_pc`, `out_instruction` | Both valid and ready high transfer the instruction and its PC to decode. A stalled output holds its payload until transfer, redirect, or reset. |
| `redirect_valid`, `redirect_pc` | The controller supplies a four-byte-aligned target. A redirect suppresses output transfer on that edge. Fetch drops any buffered instruction and drains any stale memory transaction. The latest target wins, even if an older read is still stalled. |
| `reset` | Shared, synchronous, active high. Request and output valid are suppressed during reset. At the reset edge both endpoints cancel pending work. Memory must suppress subsequent replies for canceled reads. Fetch restarts at the aligned SoC parameter `RESET_PC` (default zero). |

After a sequential instruction, the next PC is its byte address plus four modulo 2³². The controller checks target alignment before redirecting. With a stalled request, redirect changes the next useful fetch address while the original bus offer stays live.

The interface currently represents successful instruction reads. A system that reports instruction-access faults will need response status carried alongside the PC, subject to the same stale-response rules. A future load/store port can reuse the request and response timing with its own write data and byte enables.
