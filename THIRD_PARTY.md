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

The storage launcher builds [Chocolate Heretic 3.1.0](https://github.com/chocolate-doom/chocolate-doom/tree/chocolate-doom-3.1.0/src/heretic) from a [pinned source archive](firmware/examples/heretic/Inputs.cmake). The extracted tree retains upstream notices and [COPYING.md](https://github.com/chocolate-doom/chocolate-doom/blob/chocolate-doom-3.1.0/COPYING.md). The [console patch](firmware/examples/heretic/console.patch) follows the terms of the patched files. The C adapter and headers in [the port](firmware/examples/heretic/) are GPL-2.0-or-later. The small SDL headers declare the types and constants used when building without the desktop front end. No SDL library is linked.

Heretic game data and branding are outside this project's MIT grant. Supply your own IWAD separately. Neither the source archive nor the console image contains it. Keep IWADs, save files, simulated cards and game images out of contributions.

## Console dependencies

The optional [console inputs](firmware/nuttx/Inputs.cmake) include [Apache NuttX and Apps](https://nuttx.apache.org/download/). Each release archive carries its own LICENSE and NOTICE. The configuration tools run directly from the [Kconfiglib](https://github.com/ulfalizer/Kconfiglib) wheel under the ISC license.

## Toolchain and physical design

- The [Arty flow](docs/architecture/arty-a7.md) downloads a [pinned openXC7 distribution](cmake/OpenXC7.cmake). The [distribution scripts](https://github.com/openXC7/distribution#license) use GPL-3.0. The package components retain their individual licenses, including [nextpnr](https://github.com/openXC7/nextpnr), [Project X-Ray](https://github.com/openXC7/prjxray), its [device database](https://github.com/openXC7/prjxray-db) and [FASM](https://github.com/openXC7/fasm). The board pin assignments follow [Digilent’s Arty A7-100 master XDC](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc).
- The [DDR3L port](docs/architecture/arty-a7-ddr3.md) builds three controller and PHY sources from [UberDDR3](https://github.com/AngeloJacobo/UberDDR3/tree/8421f916c76f165d271704ad088f4a0ca7e4e3ca/rtl) by Angelo Jacobo, [GPL-3.0-or-later](https://github.com/AngeloJacobo/UberDDR3/blob/8421f916c76f165d271704ad088f4a0ca7e4e3ca/LICENSE). The [manifest](cmake/designs/Xc7Ddr3.cmake) pins the download. The [refresh timing patch](cmake/designs/xc7-ddr3-refresh.patch) retains the controller's license. The DDR3L pins follow [Digilent’s Arty A7-100 E.0/1.1 memory configuration](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/arty-a7-100/E.0/1.1/mig.prj).
- The DDR3 tests use [Icarus Verilog 13.0](https://github.com/steveicarus/iverilog/tree/v13_0) and the upstream [simulation models](https://github.com/AngeloJacobo/UberDDR3/tree/8421f916c76f165d271704ad088f4a0ca7e4e3ca/testbench), including Micron Technology's DDR3 bus functional model. These downloads retain their own notices and stay under `build/`.
- Hardware checks use separately installed [openFPGALoader](https://github.com/trabucayre/openFPGALoader) (Apache-2.0) and [pySerial](https://pypi.org/project/pyserial/3.5/) (BSD).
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
