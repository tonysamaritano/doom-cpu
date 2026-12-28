# Build and view a chip layout

These layouts use the Nangate45 evaluation library for design studies and films.

## Set up OpenROAD once

Use the pinned Docker image. Fetch it while online. Builds then run it with networking off.

```sh
image=ghcr.io/librelane/librelane
digest=sha256:f91b21d75f79871f9ccf37451020b5d2f7b3236881a997ff709c561e8280a30f
docker pull "$image@$digest"
docker tag "$image@$digest" "$image:3.0.14"
```

To use a native build instead, configure with `-DDOOM_CPU_OPENROAD_EXECUTABLE=/absolute/path/to/openroad`. For offline cell libraries, configure with `-DDOOM_CPU_NANGATE45_SOURCE_DIR=/path/to/nangate45`, keeping the upstream `lib/` and `lef/` folders.

The build rechecks cached platform files against the manifest before use. Platform files, the [shareware IWAD](simulate.md#doom) and NuttX inputs share the [download policy](../../cmake/Download.cmake). A failed transfer gets two retries. A completed transfer with the wrong hash fails immediately and leaves the cache untouched.

## Pick a layout

| Target | Result |
|---|---|
| `pong-nangate45` | The smallest full route. Start here |
| `risc-doom-core-nangate45` | RD32I core |
| `risc-doom-core-rd32im-nangate45` | RD32IM core |
| `risc-doom-core-rd32im-icache-nangate45` | RD32IM with a 2 KiB instruction cache |
| `rd32i-rev1-chip-nangate45` | First RD32I chip, with 16 KiB SRAM and pads |
| `rd32imd-tp1-chip-nangate45` | RD32IMD and TP1 chip, with 512 KiB SRAM and pads |
| `doom-video-layouts` | All five chips used in the video |

Add `-synth` to a core target for the netlist alone. `rd32imd-tp1-chip-nangate45-plan` estimates area and pads without a route.

A build passes only with complete routing, no detailed-router violations, valid placement and connected supplies. Check `openroad-verify.log` and `drc.rpt` in the target folder.

## View it

Open the target's ZIP in the [layout viewer](../../tools/viewer/index.html). It holds one DEF and the matching LEFs. Use Die mode for a chip with pads. See the [viewer](../architecture/viewer.md) and [circuit activity](../architecture/circuit-activity.md) pages.

To render a picture of the SRAM layout, use `tools/scripts/render-sram-layout`. It needs Pillow.

The `risc-doom-core-rd32im-icache-nangate45-signed` target draws a logo in the top metal. Set `DOOM_CPU_LAYOUT_PYTHON` to a Python with `klayout==0.30.4.post1`, and `DOOM_CPU_SIGNATURE_SVG` to use your own mark.

## Check timing

`risc-doom-core-rd32i-nangate45-characterization` and `risc-doom-core-rd32imd-nangate45-characterization` extract the wires and time the core. Read `closed` in `timing-receipt.json`. A run that finishes with violations still writes a receipt.
