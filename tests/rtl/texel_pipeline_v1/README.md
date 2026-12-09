# TP1 RTL verification

```sh
cmake --build --preset default --target texel-pipeline-v1-sim
ctest --preset default -R '^texel_pipeline_v1[.]'
```

The tests write individual Verilator coverage receipts and a merged report to
`build/targets/texel-pipeline-v1-sim/tests/coverage/`. The strict coverage
gate requires every nonexcluded line, branch, expression, FSM state, FSM
arc and toggle direction in `texel_pipeline_v1.v` and `texel_setup.v`.
The report includes raw totals for each module and lists each fixed bit
or unreachable point excluded by the configured SRAM window, encoding or
formal invariant.

| Case | Evidence |
| --- | --- |
| `mmio` | Address, direction and lane faults, GO range checks, context publication errors and sticky status |
| `ordered` | Full legacy queue, registered credits, staging snapshots, final stalled store, and random programs |
| `reset` | Reset during each setup state, pending read responses and a stalled pixel store |
| `planes` | Span closure order, signed fixed-point arithmetic, row-cache reuse and clear, and malformed bounds and tables |
| `walls` | Staged and resident tiers, reciprocal boundaries, clipped coordinates, and invalid lookup results |
| `mixed` | Both live wall contexts, overlapping plane and pixel work, and painter order across legacy and setup commands |
| `captured` | A real DEMO1 wall tier, two cropped span rows, and a sprite column with independently captured GO fields |
| `data-toggle` | Every row-cache entry, maximum-width resident directories, address endpoints, divider thresholds and wall context reference limits |

Every case checks the address, byte mask and color of each accepted SRAM
store against an ordered per-pixel scoreboard. Each case runs with and
without next-edge write acknowledgements. Both modes model next-edge read
responses and vary SRAM grants independently of MMIO traffic. The
captured case relocates inputs into seeded SRAM so it runs without the
capture artifacts.

`texel-pipeline-v1-proof` checks the direct pixel-port contract and the
setup endpoint against their RTL, then proves the wrapper against both
contracts. The proof elaborates the standalone 512 KiB and indexed Doom
8 MiB SRAM windows. It uses an arbitrary-data model of synchronous RAM
macros, next-edge SRAM read responses, and optional next-edge write
acknowledgements.
