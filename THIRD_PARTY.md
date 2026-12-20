# Licensing and third-party materials

The [MIT license](LICENSE) covers the original RISC-DOOM RTL, software, tools and documentation except where a separate notice applies. The following materials have their own terms.

## Game engine and data

[DoomGeneric](https://github.com/ozkl/doomgeneric) is a Git submodule under `third_party/doomgeneric`. Its [GPL version 2 text](LICENSES/GPL-2.0.txt) is included here for source checkouts without submodules. See the upstream files for their individual copyright and license notices.

The [engine patches](firmware/examples/doomgeneric/patches/) modify GPL-covered DoomGeneric sources and retain the terms of the patched files. The following files in [the port](firmware/examples/doomgeneric/) carry explicit `GPL-2.0-or-later` notices.

- `benchmark_platform.c`
- `libc_port.c`
- `live_platform.c`
- `wad_memory.c`

The Doom v1.9 shareware IWAD is separate game data. The [build step](firmware/examples/doomgeneric/PrepareWad.cmake) verifies a local copy or downloads it when a Doom target needs it. The game data and Doom branding are outside this project's MIT grant. The firmware ROMs and ELFs embed the IWAD. Keep them out of source contributions and release archives.

## Toolchain and physical design

- [RISC-DOOM LLVM fork](https://github.com/tonysamaritano/risc-doom/tree/main-risc-doom) — the `toolchain/llvm-project` submodule includes Clang, LLD, compiler-rt and LLVM libc. See the [LLVM license and exceptions](https://github.com/llvm/llvm-project/blob/main/llvm/LICENSE.TXT) and component notices in the pinned checkout.
- [OpenROAD](https://github.com/The-OpenROAD-Project/OpenROAD) — the [RDIO45 generator](tools/layout/padlib.py) and [pad library](cmake/platforms/nangate45/io/rdio45.lef) follow the layout conventions of `test/Nangate45_io/dummy_pads.lef`. See the [BSD 3-Clause notice](LICENSES/OpenROAD.txt).
- [Nangate45](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/58710a4b342a6f8b3e4b1a87b51def0e2121bcc6/flow/platforms/nangate45/LICENSE) — the [platform manifests](cmake/platforms/nangate45/) identify external physical library inputs. Viewer ZIPs include copies of LEFs. Check the notices for those inputs before sharing generated layouts.

## Viewer

| Component | License |
| --- | --- |
| [Three.js](tools/viewer/vendor/three.min.js) | [MIT](tools/viewer/vendor/LICENSE-three.txt) |
| [Archivo](tools/viewer/fonts/archivo-latin.woff2) | [SIL Open Font License 1.1](tools/viewer/fonts/archivo-OFL.txt) |
| [JetBrains Mono](tools/viewer/fonts/jetbrains-mono-latin.woff2) | [SIL Open Font License 1.1](tools/viewer/fonts/jetbrainsmono-OFL.txt) |

The [font manifest](tools/viewer/fonts/provenance.json) lists sources and checksums. Standalone film pages embed these notices alongside the libraries and fonts.
