# RD32I NuttX scheduling in simulation

NuttX 13.1.1 on the cached headless console. The three scheduler tests use the kernel at `d0c5296`. The serial tests identify their drivers below. All times use simulated CPU clocks. Hardware frequency with interrupts remains unverified.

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

## Tick latency under load

Rebuild with `cmake --build --preset default --target check-nuttx-boot-load`. Guest SHA-256 `cb5f155bca88ace3d8b56600e6448294561c670061b5d3e00ff9d1aebd3abe1b`.

| Foreground | Ticks | Latency min / median / max | Instruction at worst deadline |
|---|---:|---:|---|
| Read one word per line over 16 KiB | 12 | 465 / 466 / 468 | Add |
| Write and verify one word per line over 128 KiB | 12 | 465 / 473 / 489 | Store |
| DDR and TP1, wait every eight columns | 64 | 414 / 436 / 482 | Load |
| Negative control, wait after all 32 columns | 64 | 408 / 565.5 / 3,256 | STATUS read |

The [guest](../../tests/firmware/nuttx_boot-load.c) varies when it starts 32 full-height columns relative to the next tick. Between submissions it writes and reads back five DDR words on separate lines. The checker verifies 1,600 pixel writes per eight-column batch. In the control the longest STATUS stall delayed trap entry by 2,810 clocks.

The idle and loaded tests allow up to 1,000 clocks to the first COUNT read. The control must delay trap entry by more than 1,000 clocks at STATUS. These sample maxima cover synthetic column traffic only. Walls, planes and LCD transfers remain unmeasured here.

## Tick latency during console interrupts

Run `check-nuttx-serial-deadline` on the NuttX 13.1.1 serial profile. The [guest](../../tests/firmware/nuttx_serial-deadline.c) masks one UART source to build a backlog, displaces both caches and releases the source at 32 offsets before the real tick. An interrupt wakes a blocked reader or writer. The [checker](../../tests/firmware/nuttx_serial_deadline.py) counts RX reads and TX writes together in each trap. The limit for this serial workload is 1% of the tick period, or 6,500 simulated CPU clocks from deadline to first COUNT high read.

| Driver | Worst RX | RX misses | Worst TX | TX misses |
|---|---:|---:|---:|---:|
| Unbounded at `5624be7` | 13,131 | 26 | 7,470 | 4 |
| Up to 32 bytes at `c616269`, check the timer every four | 5,327 | 0 | 4,711 | 0 |

The same test source produced guest SHA-256 `3d2ae00fc589686187438782ddb1ada5ad37afa1b49589765fa1d538057c7ed1` with the earlier driver and `acd259c88bfdaf1f36db6a7d13ffd9139cc7d29123be07bc48b520b2f6033228` with bounded service. Both used a receive trigger of 16. These samples cover queued I/O. Synchronous writes inside callbacks can extend the masked interval.

## Serial throughput

`check-nuttx-serial-load` ran the driver at `c616269` with guest SHA-256 `610f419bb729c37d1ffadbc874f94250dd8155f7426364af0b295f4fbd40b900`. The interpreter and cached RTL delivered all 4,096 bytes in each active direction without errors. The figures below are RTL simulation at 500,000 baud, 8N1.

| Workload | VMIN | TX line rate | TX bytes during RX | Spare CPU |
|---|---:|---:|---:|---:|
| Single write | — | 99.92% | — | 65.73% |
| Paste | 1 | — | — | 28.17% |
| Paste | 64 | — | — | 55.37% |
| Higher-priority reader and separate writer | 1 | 88.83% | 3,581 | 0.32% |
| Higher-priority reader and separate writer | 64 | 99.77% | 4,032 | 24.59% |
| One task echoing each read | 1 | 99.86% | 4,060 | 0.39% |

TX rate uses the 4,095 intervals between payload stop bits. With separate tasks the paste starts after 64 TX bytes. Spare CPU compares progress of a low-priority loop with its tick-on calibration during RX, or during TX for the single write. **Continuous echo and the higher-priority reader at VMIN 1 leave almost no CPU for other work.** The worst tick latency was 3,322 clocks across 76 ticks.

At RX trigger 8 the same guest delivered every byte but paused TX for 5,261,051 clocks during the first duplex paste. Trigger 16 cut that gap to 21,321. Trigger 24 lost 11 of 6,000 bytes in the separate [LCD snapshot test](../../tests/firmware/arty_console_load.S). The console keeps 16.
