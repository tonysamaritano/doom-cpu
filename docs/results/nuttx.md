# RD32I NuttX scheduling in simulation

NuttX 13.1.1 on the cached headless console with the kernel at `d0c5296`. All times use simulated CPU clocks. Hardware frequency with interrupts remains unverified.

## Semaphore handoff

Rebuild with `cmake --build --preset default --target check-nuttx-boot-handoff`. Guest SHA-256 `93d7e73f02923b3f57f10c619eaa972222b384936b384c03a7e65f8a3e7423a8`. Sharing the displacement routine with the tick test changed data placement and shortened BSS by 16 bytes. Startup now clears four fewer words, saving 12 instructions. The table uses the rebuilt guest.

The test requires fewer than 1,000 switch clocks with warm caches or either cache displaced alone. **Displacing both missed the goal on every sample.** The table shows minimum / median / maximum across 32 handoffs per row, excluding one timer interruption in the instruction row. The display and TP1 were idle and no other workload used DDR.

| Cache displaced before posting | Switch | Post to first retirement | Post to caller | DDR reads during switch |
|---|---:|---:|---:|---:|
| Neither | 564 / 564 / 564 | 1,229 / 1,229 / 1,230 | 1,359 / 1,359 / 1,360 | 0 |
| Data | 684 / 684 / 686 | 1,550 / 1,550 / 1,553 | 1,700 / 1,700 / 1,703 | 24 |
| Instructions | 891 / 893 / 896 | 1,970 / 1,974 / 1,980 | 2,290 / 2,294 / 2,300 | 88 |
| Both | 1,015 / 1,017.5 / 1,020 | 2,297 / 2,300.5 / 2,304 | 2,637 / 2,641 / 2,646 | 112 |

The [guest](../../tests/firmware/nuttx_boot-handoff.c) primes four handoffs to a higher-priority waiter. Before each measured post it optionally reads one word per 64-byte line over 32 KiB, runs a [jump per line](../../tests/firmware/nuttx_displace.S) over 64 KiB, or does both in that order. The path through `sem_post` can refill lines before the switch. Each DDR read transfers 16 bytes.

The [observer](../guides/simulate.md#cached-console) times the switch from issue of the trapping `rd32_switch` word to retirement of the waiter's first resumed instruction. Both post intervals start at issue of the first `sem_post` instruction. The second ends at the caller's marker immediately after `sem_wait`. The [checker](../../tests/firmware/nuttx_timing.py) retains interrupted samples in `handoffs.csv` but excludes them from the uninterrupted statistics.

## Periodic tick

Rebuild with `cmake --build --preset default --target check-nuttx-boot-idle`. Guest SHA-256 `e029c6e9d6185f1245c2465f4f11ca9096642f338f5558197695a77380d16450`.

| Foreground | Ticks | Masked clocks | Enabled clocks | Extra clocks per tick | CPU share | Latency min / median / max |
|---|---:|---:|---:|---:|---:|---:|
| Small loop | 10 | 6,600,033 | 6,609,703 | 967 | 0.149% | 386 / 386 / 406 |
| Repeated cache sweeps | 17 | 11,623,570 | 11,671,579 | 2,824.1 | 0.434% | 740 / 760 / 764 |

The [guest](../../tests/firmware/nuttx_boot-idle.c) runs the same work twice after warming each path. Only the second run delivers timer interrupts. The difference includes refills after return. The [check](../../tests/firmware/nuttx_latency.py) subtracts handler retirements to verify equal foreground work and requires tick cost below 1% of the 650,000-clock period. Latency runs from the programmed deadline to the first accepted COUNT read in the handler.
