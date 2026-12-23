# How the Arty queues preserve ordering

A CPU transfer belongs to the device on an edge with both valid and ready high. The CPU consumes each response on the next edge with response-valid high. There is no response backpressure. A store can retire when its command is safely queued. A device reply to that store must never finish a later CPU read. Reset cancels unfinished work, including posted writes. It cannot undo writes that have already reached memory.

Run `cmake --build --preset default --target arty-cache-proof arty-graphics-proof` for the Yosys induction checks. Both targets include the [asynchronous FIFO proof](../../tests/rtl/async_fifo/async_fifo_properties.svh). The same checks run in `check-rtl-ci`.

## From the CPU to DDR

| Boundary | What the proof follows | Assumptions |
|---|---|---|
| [Cache bank](../../tests/rtl/arty_cache/bank/bank_properties.svh) | Accepted addresses and directions through lookup, refill, replay and the registered reply. A miss can strand a younger instruction. The younger word must still be second. A store hit reserves the update cycle. | One step per CPU edge, initial synchronous reset. Hit decisions and RAM read data are arbitrary. The proof checks word selection, not tag or memory contents. |
| [Both banks to the queue](../../tests/rtl/arty_cache/arbiter_properties.svh) | One refill owner, the two completion samples, a store's entire masked word and address from CPU acceptance through queue insertion, and the inverse packing into DDR. The data bank wins a fresh tie. An older offer retains priority through a full queue. | FIFO space is arbitrary outside reset. Completion may toggle once for a pending refill and must then remain stable until the next refill. Both properties follow from the neighboring components under the reset contract. |
| [DDR port](../../tests/rtl/arty_cache/ddr/arty_cache_ddr_properties.svh) | A pending command and all 16 live reply tags. Older stores, four consecutive read beats and younger stores keep their order. A write reply cannot fill a line. Only the fourth registered fill toggles completion. | The queue supplies commands in order. At most one refill is active. Each accepted beat receives one ordered reply strictly after acceptance. Data and stalls are arbitrary. Controller reset discards pre-reset replies. |

Both the full and small instruction caches use the same checks. Two-line configurations also exercise short paths through cold initialization. The bank checks use a decreasing rank from lookup to reply. Only a stalled grant or a missing fill may stop it. Under fair service, each waiting bank wins a free slot, every older store retires and the four replies reach the selected bank. Executed code must remain immutable until cold reset. These checks do not establish coherence between instruction and data caches.

## From the CPU to graphics

The [bridge proof](../../tests/rtl/arty_graphics/formal/graphics_properties.svh) checks the LCD and headless variants. It follows an arbitrary accepted command through the FIFO and the additional graphics slot. A count of older commands decreases on each endpoint acceptance, even if new writes arrive. A blocking read or snapshot stays last. The same read must own the capture or device response, the completion toggle and the final CPU reply. The check compares the actual SRAM and TP1 request pins, command payloads, rejection paths and local LCD operations.

The [environment](../../tests/rtl/arty_graphics/formal/endpoints.sv) projects the proven 16-entry FIFO onto the watched command and the one possible blocking command. Other entries may be any legal posted writes. The SoC cannot select LCD and TP1 together. The real SRAM arbiter and TP1 permission decoder are present. Accepted SRAM and TP1 reads return a word one cycle later. Their data, TP1 contention and stalls are arbitrary. Capture may take any number of cycles. Pixel values, texture arithmetic and panel timing are checked separately in simulation.

## Reset and progress

Both domains must sample a shared reset before either leaves it. Release order and relative clock rates can vary. No CPU acceptance, FIFO transfer, DDR issue or endpoint acceptance is allowed in the corresponding reset domain. A held valid alone does not constitute a transfer. The [reset regression](../../tests/rtl/arty_reset/main.cpp) separately exercises the physical release sequence and skew between domains.

Safety holds for arbitrary stalls. Eventual delivery requires continued clocks, no further reset, eventual FIFO space and visibility, eventual acceptance of held DDR and TP1 offers, eventual controller replies, completion of captures and palette readiness. The progress argument uses the inductive bounds and decreasing counts above. It imposes no latency bound. Digital induction does not model metastability or check routed delays. See [DDR ordering](arty-a7-e1m1.md#ddr-ordering) and [LCD behavior](arty-a7-lcd.md).
