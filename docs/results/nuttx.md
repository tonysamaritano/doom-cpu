# RD32I NuttX scheduling in simulation

## Semaphore handoff

NuttX 13.1.1 on the cached headless console, kernel at `a489299`, guest SHA-256 `f6c8403bb76bf3bf81d2341e72174d914ee2f1f7097fcea0c8b501d5bea0028f`. Rebuild with `cmake --build --preset default --target check-nuttx-boot-handoff`. These are simulated CPU clocks. Hardware frequency with interrupts remains unverified.

The test requires fewer than 1,000 switch clocks with warm caches or either cache displaced alone. **Displacing both missed the goal on every sample.** Each cell shows minimum / median / maximum across 32 uninterrupted handoffs. No measured handoff overlapped a timer interrupt. The display and TP1 were idle and no other workload used DDR.

| Cache displaced before posting | Switch | Post to first retirement | Post to caller | DDR reads during switch |
|---|---:|---:|---:|---:|
| Neither | 564 / 564 / 564 | 1,229 / 1,230 / 1,230 | 1,359 / 1,360 / 1,360 | 0 / 0 / 0 |
| Data | 684 / 684 / 687 | 1,530 / 1,531.5 / 1,534 | 1,700 / 1,701.5 / 1,704 | 24 / 24 / 24 |
| Instructions | 891 / 893 / 939 | 1,970 / 1,974 / 2,044 | 2,292 / 2,294.5 / 2,348 | 88 / 88 / 96 |
| Both | 1,015 / 1,018 / 1,019 | 2,278 / 2,282.5 / 2,284 | 2,638 / 2,643 / 2,647 | 112 / 112 / 112 |

The [guest](../../tests/firmware/nuttx_boot-handoff.c) primes four handoffs to a higher-priority waiter. Before each measured post it optionally reads one word per 64-byte line over 32 KiB, runs a [jump per line](../../tests/firmware/nuttx_displace.S) over 64 KiB, or does both in that order. The path through `sem_post` can refill lines before the switch. Each DDR read transfers 16 bytes.

The [observer](../guides/simulate.md#cached-console) times the switch from issue of the trapping `rd32_switch` word to retirement of the waiter's first resumed instruction. Both post intervals start at issue of the first `sem_post` instruction. The second ends at the caller's marker immediately after `sem_wait`. The [checker](../../tests/firmware/nuttx_timing.py) retains interrupted samples in `handoffs.csv` but excludes them from the uninterrupted statistics.
