# RD32I console port

This is a flat NuttX image with built-in applications. The same boot ROM loads it into DDR over UART in simulation and on the [Arty](#arty-bring-up). [Start with the shell](#nuttshell) or [play E1M1](#game-task). Choose a [standalone image](#standalone-boot-and-recovery) to boot the game or the [network shell](#direct-ethernet-shell) from flash. Separate program loading remains open. Check the [compiler's branch range](../../docs/guides/extend.md#change-the-compiler) before enabling larger libraries.

Run `cmake --build --preset default --target check-nuttx` after configuring the root project. It checks the release and guest ABI and runs the kernel and component tests on the interpreter and cached RTL.

## Standalone boot and recovery

The configuration selects the shell slot or the game slot. The LCD and Ethernet games share the latter, so install only the guest that matches the FPGA configuration. Both Ethernet builds start **unauthenticated, plaintext Telnet on every boot**. Use only a [direct cable to a trusted host](#direct-ethernet-shell).

Build and test offline. Neither command programs the board.

```sh
# Network shell, including flash recovery and a simulated Ethernet peer
cmake --build --preset default --target arty-a7-100t-flash-net check-nuttx-flash-net
# LCD game, including the shell override and first frame
cmake --build --preset default --target arty-a7-100t-flash check-nuttx-flash-boot
```

The [layout](../../cmake/designs/ArtyGameMap.cmake) uses byte offsets from the start of the 16 MiB NOR. Paths are relative to `build/targets/`.

| Flash offset | Contents |
|---|---|
| `0x00000000` | First 4 MiB reserved for one FPGA configuration, including its ROM and [NOR reader](../../docs/architecture/spi-dma.md). For raw writes extract the [configuration bytes](../../tools/arty/bitstream.py) from the selected target’s `.bit` file. |
| `0x00400000` | The LCD configuration uses `arty-flash-slot/slot.bin`. The [Ethernet game](#ethernet-game) uses `arty-stream-slot/slot.bin`. Each contains NuttX, Doom and the IWAD. |
| `0x00d00000` | `arty-a7-100t-flash-net` reads `arty-flash-net-slot/slot.bin` with the same `nuttx-telnet` executable used over UART. |

Each [header](../../tools/arty/flash.py) holds four little-endian words, `RD01`, padded byte length, its complement and the UART loader’s word digest. The ROM checks the length against the slot and DDR limits before copying. It hashes the DDR copy before entry. Use trusted images.

Set switches **before** pressing red RESET. SW3 takes precedence.

| Switches | Result |
|---|---|
| All off | `FLASH OK`, then the [network shell](../../docs/results/arty.md#standalone-ethernet-shell), [LCD game](../../docs/results/arty.md#standalone-nuttx-boot) or [Ethernet game](#ethernet-game) selected by the configuration. |
| SW2 on | Both game builds. Boot to NuttShell. Turn SW2 off before typing `doom`. |
| SW3 on | Skip every ROM flash read and enter the 500,000 baud UART loader. |
| Missing or bad slot | The same `RECOVERY` prompt. A jump is refused until a fresh UART load. |

With operator approval, run `python3 tools/arty/bringup.py nuttx-recovery --uart-only` to load and test NuttShell in DDR. Keep SW3 on when opening UART B because JP2 can reset the board. Clear SW3 and press RESET for normal startup. This recovery works even if the kernel hangs.

If the FPGA cannot configure, SW3 cannot help. Power down, remove [JP1](https://digilent.com/reference/_media/programmable-logic/arty-a7/arty-a7-e2-sch.pdf#page=6) for [JTAG mode](https://docs.amd.com/api/khub/documents/FOs3lXmlcWxBhTIFxVKyGA/content#page=17), reconnect USB and use the known-good `nuttx` command below. It bypasses the entire flash design. To test the LCD flash configuration over JTAG with SW3 on, use `nuttx-recovery` without `--uart-only`. Both reload only volatile memory.

Before changing persistent storage, preserve two matching complete dumps and a known-good JTAG image outside the build tree. Test the slot first with a volatile configuration and verify the untouched bytes. Replace the configuration separately only after recovery works. JP1 installed selects SPI boot at power-on. Change the jumper with power off.

## Arty bring-up

Build a [board and guest pair](../../docs/architecture/arty-a7-soc.md#which-system-is-running) offline. These commands never contact the board.

```sh
cmake --build --preset default --target arty-a7-100t-console nuttx-nsh
cmake --build --preset default --target arty-a7-100t-console-lcd nuttx-doom-lcd
```

Follow the [Arty setup](../../docs/architecture/arty-a7.md) and close other serial terminals. With the operator's approval, run `python3 tools/arty/bringup.py nuttx` first. It replaces FPGA SRAM and DDR, verifies DDR readback, checks the shell banner and `uname -srm`, then checks a timed sleep and its exit status. It leaves flash untouched. Reopening UART B can reset the board through JP2.

For E1M1, check the [LCD wiring](../../docs/architecture/arty-a7-lcd.md#connect-and-check-the-panel), release all buttons and set all switches off. Run `python3 tools/arty/bringup.py nuttx-lcd --ask-panel`. This repeats the checks with the game image, then sends `doom`. UART confirms startup through status bar initialization. Check the display and move before reporting visibility. Run receipts live under the guest's `hardware/runs/` directory.

| Arty input | BTN0 | BTN1 | BTN2 | BTN3 | SW0 | SW1 | SW2 | SW3 |
|---|---|---|---|---|---|---|---|---|
| Action | Fire / confirm | Forward | Right | Left | Use | Back | Pause | Menu |

The [pin assignment](../../cmake/platforms/arty-a7/arty-a7-100t-console.xdc) uses the existing [debounced control stream](boards/common/button_stream.c). Return a switch to off before repeating a press. Automap has no onboard input. BTN0 restarts playback only in the separate bare-metal DEMO1 image.

## Direct Ethernet shell

Use a **direct cable to one trusted host**. The [Telnet daemon](https://nuttx.apache.org/docs/latest/applications/netutils/telnetd/index.html) opens a plaintext shell without authentication. Keep this image off shared networks. Only `nuttx-telnet` starts it. Choose [standalone boot](#standalone-boot-and-recovery) for persistent access or upload over UART for a single run.

Build offline with `cmake --build --preset default --target arty-a7-100t-console-net check-nuttx-telnet`. The [pin-level test](../../tests/firmware/check_nuttx_telnet.py) runs the guest in Verilator, checks UART diagnostics, resolves ARP, verifies ICMP echo and runs shell commands over TCP. It needs no network privileges.

1. For standalone use, start with SW3 off and skip the upload. For a volatile run, close serial terminals and, with operator approval, run `python3 tools/arty/bringup.py nuttx-telnet`. The loader verifies DDR and the UART shell. Leave UART B closed after upload if JP2 resets the board.
2. Use `10.0.0.2/30` on the host adapter with no gateway. The [guest](boards/arty-a7-100t/configs/boot/telnet.config) uses `10.0.0.1/30`. The subnet address is `10.0.0.0`.
3. Verify the route goes to that adapter before connecting. For example, on macOS replace `en8` with the direct adapter and remove only the alias you added.

```sh
sudo ifconfig en8 inet 10.0.0.2 netmask 255.255.255.252 alias
route -n get 10.0.0.1   # check the interface before continuing
ping -c 4 10.0.0.1
telnet 10.0.0.1 23
```

Wait for `nsh>`, then use `exit` to log out. Leave the host address in place while using the board. Once finished, `sudo ifconfig en8 -alias 10.0.0.2` removes the temporary address. A VPN may then route the same IP elsewhere. Check the interface again after a cable or power cycle.

| NuttShell command | What to look for |
|---|---|
| `ps` | Tasks, priorities, wait events, stack sizes and CPU use |
| `top` | Live task, CPU and memory summary. Press `q` to quit. |
| `cat /proc/cpuload` | Recent non-idle task time across the system |
| `free` | Heap use and largest free block |
| `rdperf` | SoC cycles, retired instructions, CPI and instruction/data cache activity |
| `dmesg` | Kernel messages, including network errors and warnings |
| `uptime` | Time since startup and load averages |
| `time "uname -srm"` | Elapsed command time. Quote the entire command with its arguments. |
| `ifconfig` | `eth0` address, mask and protocol counters |
| `ls /proc/net` | Interface, protocol statistics and TCP/UDP tables |

The network image uses the [board timer](boards/common/tick.c) to charge elapsed microseconds to the [running task](arch/rd32i/src/dispatch.c) at interrupts, switches and exit. The [conversion](boards/common/timer_scale.h) carries fractional ticks across scheduling events, including a wrap of the low counter word. Interrupt time belongs to the interrupted task. This avoids sampling `lpwork` just as the scheduler wakes it to poll Ethernet. NuttX decays the totals, and each row of `ps` is read separately.

[`rdperf`](apps/rdperf.c) samples all eight hardware counters around a 100 ms sleep. The actual interval includes wakeup latency. Counts include idle, interrupts and other tasks. RD32IMD spins in [idle](arch/rd32i/src/rd32imd/idle.c), so a high instruction count can coincide with low CPU load. The two wait counts can overlap. See the [measurements](../../docs/results/arty.md#nuttx-ethernet-shell).

In the shell image, the [driver](boards/common/ethernet.c) polls the [MAC](../../docs/architecture/arty-a7-soc.md#ethernet) from the low-priority worker. It assumes carrier while enabled. Check physical link and duplex at the host. The PHY negotiates through board straps, with no MDIO monitor or PHY device file. The guest explicitly enables ARP, IPv4, ICMP, TCP and UDP. It uses neither DHCP nor a DNS resolver.

## Ethernet game

Doom starts on the panel with the [board controls](#arty-bring-up) alone. If the stream sockets cannot start, the game releases them and continues locally. Restart the game to retry remote play. The [offline test](../../tests/firmware/check_stream_offline.py) forces Ethernet registration and each socket setup call to fail in separate simulated boots. To join the running game, use the [direct cable](#direct-ethernet-shell) and a full-duplex 100 Mb/s link. For a 3.5-inch shield, follow [parallel TFT](#parallel-tft-shield) below. The default Pico image drives IO8–IO13. Connect the [bare Pico LCD](../../docs/architecture/arty-a7-lcd.md#connect-and-check-the-panel) with power off or leave those pins free. SDL2 is optional for RTL checks. Install its development package before configuring CMake to build the client.

```sh
cmake --preset default -DDOOM_CPU_NUTTX_TESTS=ON
cmake --build --preset default --target doom-stream check-nuttx-doom-stream-live-rtl
cmake --build --preset default --target check-nuttx-flash-stream arty-a7-100t-stream
```

With the operator’s approval, set SW3 on and the other switches off for the volatile UART test. This bypasses any old game stored in flash. Close the serial terminal, then run the following from the repository root.

```sh
python3 tools/arty/bringup.py nuttx-stream
build/targets/doom-stream/doom-stream doom://10.0.0.1
```

The launcher checks NSH, starts `doom` and returns after status bar initialization. Return SW3 to off after the upload so it releases the menu key. Reassert it before resetting a volatile image with a mismatched flash slot. The separate network shell stays available.

The Pico clears to black before E1M1. A viewer [shares the panel picture](../../docs/architecture/arty-a7-soc.md#indexed-ethernet-video) while connected. Closing it leaves local play running. For an [HTML viewer](../../src/doom-stream/README.md#browser-viewer), use the browser bridge in place of the last command. See [controls and protocol](../../src/doom-stream/README.md).

To record a visual check, pass `--ask-panel` to the launcher and start the client in a second terminal. Toggle the map with Tab and compare both displays before answering the prompt.

For offline playback use `check-nuttx-doom-stream-demo1-short-rtl`, then `build/targets/doom-stream/doom-stream --replay build/targets/nuttx-doom-stream/demo1/short.mii`. Add `--headless` before `--replay` to decode without a display. The reported offline replay rate measures only the host decoder and display.

For standalone boot, `arty-stream-slot` packages the autostart guest for the **game slot**. Upgrading from a viewer-dependent build requires both the new slot and its matching FPGA configuration. The matching bitstream uses the game loader. SW2 selects the shell and SW3 selects UART recovery. An LCD guest and an Ethernet guest have different peripherals. Keep each image with its matching guest and obtain separate approval before replacing either flash region.

### Parallel TFT shield

`arty-a7-100t-stream-tft` replaces the Pico output and reuses the `arty-stream-slot` game. It targets the [Hosyond 480 × 320 UNO shield](https://manuals.plus/asin/B0B5ML6R5L) with an ILI9486-compatible 8-bit bus. [Similar shields](https://www.lcdwiki.com/3.5inch_Arduino_Display-UNO) ship with different controllers. See [simulation and timing](../../docs/results/arty-stream.md#parallel-tft).

```sh
cmake --build --preset default --target check-nuttx-flash-stream-tft check-nuttx-doom-stream-live-tft-rtl
cmake --build --preset default --target arty-a7-100t-stream-tft
```

1. **Power off and disconnect the Pico wiring.** Verify the controller, header labels, jack clearance and supply connections before fitting the shield. The [Arty reference manual](https://assets.testequity.com/te1/Documents/pdf/digilent/Digilent_Arty_A7_Reference_Manual.pdf#page=23) rules out 5 V signals. Check that the shield cannot feed a regulator output back into the Arty’s 3.3 V rail. For the regular TFT image leave the SD socket empty. Only the [storage variant](#display-shield-storage) drives it. Touch is unused.
2. Match the [pin map](../../cmake/platforms/arty-a7/arty-a7-100t-tft.xdc). DB0–7 use IO8, IO9, IO2–7. A0–4 carry RD, WR, RS, CS and RESET. RD and SD select (IO10) stay high.
3. With power still off, [open MODE jumper JP1](https://assets.testequity.com/te1/Documents/pdf/digilent/Digilent_Arty_A7_Reference_Manual.pdf#page=17) to prevent automatic configuration from the old Pico image. Fit the verified shield and leave all switches off. Connect power. Ethernet is optional.
4. With operator approval and the streaming game already installed, run `python3 tools/arty/bringup.py nuttx-stream-tft --boot-installed --ask-panel`. This checks JTAG configuration only. The ROM loads the existing game from flash. With no compatible slot, use SW3 and the [UART procedure](#ethernet-game) with mode `nuttx-stream-tft`, omitting `--boot-installed`.
5. Look for white, yellow, cyan, green, magenta, red, blue and black with a white-centered black square at upper left. Wait for E1M1, then optionally connect the [viewer](../../src/doom-stream/README.md#browser-viewer) and compare the map on both screens before answering the panel prompt. Check the small yellow ammo counts, face and gray walls. Solid bars alone can hide a [gamma problem](../../docs/results/arty-stream.md#parallel-tft).

Keep JP1 open for volatile testing. For [standalone boot](#standalone-boot-and-recovery), install the verified TFT configuration at offset zero. If the streaming slot already matches, leave it and the separate shell slot intact. After full flash readback, disconnect power, fit JP1 and reconnect with all switches off. Expect color bars followed by E1M1 without a cable, viewer or host upload.

Before switching displays, disconnect power and open JP1. Remove the old display and restore the matching FPGA configuration before enabling automatic boot again.

### TBT console

DOOM OS is the optional NuttX console that launches the game and returns to Home. TBT is its build target and serial protocol prefix. The Union Aerospace Corporation (UAC) interface uses the Phobos map to navigate between destinations on the parallel TFT.

```sh
cmake --preset default -DDOOM_CPU_TBT_LAUNCHER=ON -DDOOM_CPU_NUTTX_TESTS=ON
cmake --build --preset default --target tbt-home-test tbt-ownership-test tbt-deferred-inputs \
  tbt-preview tbt-power-test tbt-images-test power-meter-test-inputs
ctest --test-dir build -R '^(doom[.]tbt[.]|arty_power_tft[.])' --output-on-failure
cmake --build --preset default --target check-nuttx-tbt-uac-boot-rtl check-nuttx-tbt-rtl \
  check-nuttx-tbt-sessions-rtl check-nuttx-tbt-stress-rtl check-nuttx-tbt-home-rtl check-nuttx-tbt-viewer-rtl \
  check-nuttx-tbt-rejoin-rtl check-nuttx-tbt-stall-rtl check-nuttx-tbt-cold-rtl \
  check-nuttx-tbt-devices-rtl check-nuttx-tbt-pace-rtl check-nuttx-tbt-switch-rtl
```

The `nuttx-tbt` target builds the single UART image at `build/targets/nuttx-tbt/nuttx-tbt.bin`. Its splash animation starts after the loader has verified the upload. The hosted guest suite builds the preview and runs the native tests. The preview checks every frame for unpainted pixels. The hosted NuttX suite checks the splash and Home at the panel pins, starts a game with BTN0, pauses, resumes, quits to Home and relaunches. It also checks that one [viewer session](../../tests/firmware/check_tbt_rejoin.py) follows the panel and that input held at Home cannot move or fire in the game. The local [clock stall test](../../tests/firmware/check_tbt_stall.py) stops Ethernet transmission across launch and checks that the game starts on the panel before video resumes. The longer local [pin test](../../tests/firmware/check_tbt.py) also compares navigation, detail screens and Hangar against the host renderer, then checks the E1M1 opening and an interactive serial shell.

For a volatile run with operator approval, follow the [TFT setup](#parallel-tft-shield) with JP1 open and only SW3 on. Leave Ethernet disconnected or use the direct cable. Run `python3 tools/arty/bringup.py nuttx-tbt --ask-panel` and lower SW3 when the menu appears. The loader checks the UART greeting. Confirm the picture separately.

Tap **BTN2** for the next destination or **BTN3** for the previous one. Release **BTN0** to select **PLAY**, **INFO** or **SHELL**. Play opens the Hangar door before E1M1. **BTN1** leaves a detail page. SW2 skips the splash and initial menu. SW3 still selects ROM recovery.

#### Game image ownership

A shell `doom` or Home PLAY request runs the built-in DOOM 1.9 shareware. The storage build also supports user-supplied copies of The Ultimate DOOM, DOOM II and Heretic. Only the exact retail releases listed in the [edition table](launcher/edition.c) are supported. No retail game data ships with the firmware. The supervisor serializes game, library and transfer requests. A selected file must fit the dedicated DDR window. Shareware must match the built-in copy byte for byte. Retail files must match both the length and SHA-256 digest for the selected release. A partial read, an extra byte, a failed close or a cancelled load cannot publish an image. Game initialization binds the selected bytes after resetting deferred memory. No file remains open during play. Only successful teardown releases the image.

Opening the library reserves the console until the player goes back or chooses an action. A shell command cannot interrupt a selection or a load. Quit applies only to an active game. The [image test](../../tests/firmware/tbt_host/images.c) checks these transitions, cancellation on the last read, descriptor cleanup and rejection of a change in the last byte.

The [switch test](../../tests/firmware/check_tbt_switch.py) uses a separate guest link to compare built-in, unaligned external, intentionally altered and built-in launches at the panel pins. Alternate test identities stay in the fixtures.

#### Display shield storage

The separate storage kernel uses the [parallel shield socket](../../docs/architecture/arty-a7-soc.md#display-shield-sd-socket). Its [SPI driver](boards/common/rd32_sd.c) registers the NuttX MMC/SD slot on first use. The launcher probes FAT32 at boot and leaves the card mounted read-only at `/mnt/sd` while Home is idle. Use 512-byte sectors with a FAT32 volume starting at sector zero or in the first MBR primary partition. The console never formats or repairs a card. Leave the card inserted during access. There is no card-detect pin.

The [volume code](launcher/volume.c) reads through `/dev/sd0`, a block driver over `/dev/mmcsd0`. The storage profile omits the formatter and NuttX block-to-character adapter (BCH). The shell cannot open either raw block device as a file. The storage build limits FAT file creation and write access to the supervisor during a save. It rejects shell redirection before FAT can change a cached directory. The block driver also refuses writes on read-only probes and stops I/O after a failed sector until the next probe. An IWAD upload uses exclusive creation in `DOOMOS`. Each edition has four installation slots. The first uses its standard filename and the others add A, B or C before the extension, as in `DOOM2A.WAD`. Short files stay in place and take a slot. Manage unwanted files on a computer. A power failure during a FAT update can still damage the volume. Back up important data first.

The [simulated card fixture](../../tests/firmware/check_tbt_storage.py) uses disposable sector images and a [test-only writer](../../tests/firmware/tbt_volume.c). Never load the writer onto a board.

#### Browsing the card

The storage build needs `genromfs` and `xxd` on the build host. NuttX mounts the firmware’s read-only ROMFS at `/etc` and runs [rcS](boards/arty-a7-100t/etc/init.d/rcS) once after network setup. It starts Telnet in the background. The serial shell still works without Ethernet or a card. No startup commands come from removable media.

From either shell at Home, try

```sh
cat /etc/init.d/rcS
ls /mnt
cd /mnt/sd
pwd
ls -l
df -h
cd DOOMOS
ls -l
cd ..
```

A new card may have no `DOOMOS` directory. To rescan after inserting a card, run `cd /` and `doom card`, then wait for `TBT HOME` on serial before browsing. The launcher unmounts the card while FTP receives bytes in DDR. During this time `ls /mnt` can be empty. It mounts the card for saving, remounts it for verification and restores read-only browsing at Home. Launching a card game also releases the mount after loading and restores it on quit. Close open files before a transfer or rescan and leave the card inserted until all activity ends.

Use an ANSI terminal for the cyan UAC prompt and current directory. Up and Down recall commands, Left and Right edit the line, and Tab completes command names. NuttX keeps 16 interactive history entries in RAM shared by serial and Telnet sessions. Startup scripts stay out of history. A background command that cannot open its input or output reports a launch error and returns to the prompt. Keep secrets out of the shell.

#### Playing from the library

With the [launcher enabled](#tbt-console), build `nuttx-library` and pair it with `arty-a7-100t-storage-tft`. Use only a dedicated Ethernet cable to a trusted host or leave it unplugged. The kernel starts an unauthenticated Telnet shell. With operator approval and SW3 on, `python3 tools/arty/bringup.py nuttx-library --ask-panel` loads the volatile FPGA and guest images. After startup SW3 can go off. The installed flash image is unchanged.

At boot, the [catalog](launcher/catalog.c) scans the top level of `/mnt/sd/DOOMOS` after the first Home screen and before NSH starts. This works with SW2 on, too. The index stays in memory. It refreshes after an FTP session, **Rescan Card** or `doom card`. No index file is written.

Home previews up to four entries. On PLAY, tap **BTN1** for **Apps**. Move with **BTN2** and **BTN3**, choose with **BTN0**, or go back with **BTN1**. The picker shows the built-in game, individual SD files, FTP and rescan. The detail strip shows the selected filename and size. The [content check](#game-image-ownership) runs on every SD launch. Renaming a supported WAD preserves its edition and save slots. Quit to return to Home.

The scan checks the 12-byte header, directory bounds and file size. Each recognized title is a candidate until verification finishes. Unknown IWADs show **Engine Needed**. PWADs show **Add-on**. Invalid headers and unreadable files show **Invalid**. These entries cannot be started from the picker. The FTP installer accepts only the supported releases.

The index holds 32 regular files with a case-insensitive `.wad` extension. The scan examines up to 256 directory entries, skips dotfiles and accepts names up to 95 bytes. A partial scan is marked in `doom list`. Use `ls -l /mnt/sd/DOOMOS` for the directory itself.

At the shell, `doom list` shows the indexed names, byte lengths and status. Use `doom sd DOOM2.WAD` or `doom sd "My Doom.WaD"` to select a file by name. With no name, `doom sd` tries the first candidate. Standard edition names can still request a matching installation slot if the exact file is absent. `doom card` reports capacity, free space and up to twenty root entries. Use `doom` for the built-in game and `doom quit` during play. Requests run on the supervisor after the shell returns. When the dashboard is active, shell launches and uploads use the library’s progress display. Press **BTN1** to cancel. With the dashboard bypassed at boot, follow the operation on serial or in the FTP client.

#### Heretic

Put your own `HERETIC.WAD` in `/mnt/sd/DOOMOS` or [upload it](#uploading-a-game). Select **Heretic** in Apps or run `heretic` to start the first indexed Heretic candidate at E1M1. Use `doom sd "filename.wad"` for a specific copy. The shell commands `heretic quit` and `doom quit` stop only their respective games. Wait for Home before switching games.

[Chocolate Heretic](../examples/heretic/Heretic.cmake) is built only for the storage launcher. The build needs `patch` and fetches a [pinned engine archive](../../THIRD_PARTY.md#game-engine-and-data) on first use. It applies the console changes in the target directory. A partial link keeps the two engines' symbols private. The supervisor starts a named NuttX task for the verified edition. Each launch resets the deferred data, game heap and input. Both programs share the graphics owner, hardware counters, viewer and save service.

The [console patch](../examples/heretic/console.patch) uses the same fixed-point divide instruction and nonblocking display policy as DOOM. If scanout is busy, the game keeps rendering and skips that presentation. Home, pause and quit still drain the renderer and wait for the display before handing over the screen.

The [wall adapter](../examples/heretic/walls.c) caches opaque columns by texture and wrapped column. The [plane adapter](../examples/heretic/graphics.c) caches 64×64 flats by resolved lump number. Both wait for TP1 before replacing live pixels. Heretic advances two independent 16.16 coordinates. TP1 adds a single packed pair of 6.10 coordinates. The [span check](../examples/heretic/span.h) starts a new command before the packed step would select a different texel. Short columns, shifted flats, sky, special lighting, reduced detail, sprites and translucency retain their software paths. The FPGA image is unchanged.

This port supports single-player play without audio. The viewer uses the [usual controls](../../src/doom-stream/README.md). In play, N and Y cycle through inventory and Enter uses the selected artifact. Hold Backspace during play to fly up or down with W/S, look up or down with A/D, center the view with E or drop with Enter. In menus, Backspace still goes back. Held movement continues across Heretic level changes on the board, keyboard and viewer. After a handoff from Home, release held keys before using them again.

#### Keyboard input

In the storage build, the `doom://` viewer is a [NuttX keyboard lower half](launcher/keyboard.c) at `/dev/kbd0`. Each open gets an independent event queue. The viewer translates the existing INP1 controls into press and release events. It drains each report even while the game loads, preserves quick taps for one game tick and releases held keys on input expiry or disconnect. Mouse turning stays separate. The launcher’s Home and pause controls stay local.

A board with another keyboard can start `keyboard_listen` as a NuttX task with that node’s path as its first argument. Use event mode with `CONFIG_INPUT_KEYBOARD_BYTESTREAM` off. The consumer distinguishes special keys from ASCII, folds letter case and combines held keys from both devices. The keyboard must report the same key code on press and release. A driver that changes the release code when Shift or Ctrl is held can leave a key down. The viewer still sends its defined controls only. This build has no USB host controller. The original non-storage images retain their existing control path to preserve their binaries.

#### Saving and loading a game

On `nuttx-library`, open DOOM’s menu with SW3 or Escape. Choose **Save Game**, select one of the six slots and confirm the proposed map name with BTN0 or Enter. Escape cancels name entry. Choose **Load Game** in the same edition to restore a slot after quitting. Built-in and SD shareware use the same slots. The Ultimate DOOM, DOOM II and Heretic each have their own six. In Heretic, open **Game Files** to save or load.

The [DOOM](../examples/doomgeneric/console_archive.c) and [Heretic](../examples/heretic/archive.c) adapters use each engine’s own serializer with the console’s 176 KiB limit. The game pauses for the [supervisor](launcher/saves.c) to access the FAT32 card through NuttX. The supervisor alternates between two files per slot under `/mnt/sd/DOOMOS/SAVES`. The prefixes are `SHR` for shareware, `ULT` for The Ultimate DOOM, `D2` for DOOM II and `HRT` for Heretic. For example, `D2_1A.SAV` and `D2_1B.SAV` hold the two generations of DOOM II slot 1. A console header identifies the edition, slot and generation. A checksum covers these fields and the archive. Keep both files together when backing up. Only load saves from a trusted card.

The menu normally reads the header and title of each file. When two generations tie with different checksums, it validates both archives. A single valid copy remains selectable. Two valid but conflicting saves require manual recovery. Loading and saving check whole archives before choosing a generation. If a newer save has a readable title and a damaged archive, the menu can show that title while loading the older copy. If one file is unreadable or damaged, loading can use its partner and other slots remain available. Both games display **SD SAVE RECOVERED** when they restore a valid save beside a bad copy. Check your progress before saving again. The supervisor refuses to overwrite an unreadable file. It can reuse a zero-length regular file at a reserved slot name left by an interrupted write.

The supervisor syncs, closes, remounts and compares the new file before reporting success. The last valid generation stays available if the new file is short or damaged and FAT remains intact. If you see **SD SAVE FAILED**, keep playing, check the card and free space, close any shell readers and retry. Flash is unchanged. Home takes precedence before a game tick. An in-progress save finishes before the next Home check.

#### Storage clock

The default cached CPU runs at 65 MHz. The storage TFT also supports [66.600 MHz](../../docs/results/arty.md#storage-at-66600-mhz). Keep that build in its own directory so the board image, timer, serial divider, launcher and simulator use the same clock. From the repository root, with the launcher prerequisites installed, run

```sh
cmake --preset default -B build/targets/arty-666 -DCACHED_CPU_HZ=66600000 \
  -DDOOM_CPU_TBT_LAUNCHER=ON -DDOOM_CPU_NUTTX_TESTS=ON
cmake --build build/targets/arty-666 --target check-nuttx-library-pace-rtl
cmake --build build/targets/arty-666 --target arty-a7-100t-storage-tft nuttx-library
```

To reuse LLVM, Verilator, Yosys and downloaded archives from a completed default build, set up the fresh directory **before** the first configure. Use this instead of the configure line above, then run the same two build commands. CMake unpacks the cached openXC7 archive in the new directory.

```sh
mkdir -p build/targets/arty-666/toolchain
ln -s "$PWD/build/toolchain/llvm" build/targets/arty-666/toolchain/llvm
ln -s "$PWD/build/downloads" build/targets/arty-666/downloads
cmake --preset default -B build/targets/arty-666 -DCACHED_CPU_HZ=66600000 \
  -DDOOM_CPU_TBT_LAUNCHER=ON -DDOOM_CPU_NUTTX_TESTS=ON \
  -DDOOM_CPU_CACHED_GUEST_TOOLS=ON -DDOOM_CPU_CACHED_RTL_TOOLS="$PWD/build/toolchain"
```

Use the default preset directory for the full regression suites and other cached Arty images. Only the storage TFT has a qualified route at the higher clock. Building the targets above leaves the board untouched.

#### Uploading a game

Connect a trusted host directly to the console. Configure the host interface as `10.0.0.2/30`. The storage guest uses `10.0.0.1`. Both anonymous FTP and the existing shell use cleartext. Keep the console off shared networks.

Open **Apps → FTP Transfer** or run `doom transfer`. Use the port shown on screen or printed after `FTP ready`. The receiver tries ports 2121 through 2128 so that a new transfer can start while earlier connections finish closing. Run one command from the repository root, substituting the displayed port and your local file path. Start a new transfer on the console for each file.

```sh
python3 tools/arty/send_wad.py --port 2121 "$HOME/Downloads/DOOM_ULTIMATE.WAD"
python3 tools/arty/send_wad.py --port 2121 "$HOME/Downloads/DOOM2.WAD"
python3 tools/arty/send_wad.py --port 2121 "$HOME/Downloads/HERETIC.WAD"
python3 tools/arty/send_wad.py --port 2121 build/downloads/doom-shareware/doom1.wad
```

The sender maps `DOOM_ULTIMATE.WAD` to `DOOM.WAD` on the card. The receiver accepts one binary upload per session over EPSV or PASV. It offers no directory listing, download or delete commands. It checks space and available slots for the chosen release before accepting data, then verifies the whole upload in DDR before writing. It compares existing files in 16 KiB chunks and reuses a verified duplicate. A file with a broken cluster chain still occupies its slot. The receiver skips it and can use the next free slot. A failed sector read stops the transfer. Occupied names are never overwritten.

Keep the card inserted. Saving a large file can take several minutes after transmission ends. The sender waits for the console’s `226` reply. For a new file this requires a fresh mount, readback, close, unmount and full comparison. Return to the library to play.

A timeout or a failure can leave a partial file, or a complete file whose verification was interrupted. Rescan and verify the entry on launch. Transfer is unavailable while playing or paused.

The [socket tests](../../tests/firmware/check_tbt_transfer.py) use loopback. The [edition fixture](../../tests/firmware/tbt_edition.c) substitutes a generated file and digest, then follows a named shell launch through the handoff to the game. The simulation stops before the engine can read the fixture. The [card tests](../../tests/firmware/check_tbt_storage.py) use an in-memory producer for short and full-size saves. The [network test](../../tests/firmware/check_tbt_network.py) sends a short reference through the simulated Ethernet pins and checks the saved file over Telnet. The button test drives the production guest with Ethernet disabled.

The [save tests](../../tests/firmware/check_tbt_saves.py) exercise the game menus and both banks on disposable cards. The [slot fixture](../../tests/firmware/tbt_saves.c) distinguishes a damaged generation from two valid but conflicting copies. The [keyboard fixture](../../tests/firmware/tbt_keyboard.c) reopens the surviving save through DOOM’s menu after a fresh launch.

```sh
cmake --build --preset default --target check-nuttx-library-ftp \
  check-nuttx-library-network-rtl check-nuttx-library-volume-rtl \
  check-nuttx-library-install-rtl check-nuttx-library-edition-rtl check-nuttx-library-whole-rtl \
  check-nuttx-library-catalog-rtl check-nuttx-library-cold-rtl \
  check-nuttx-library-load-rtl check-nuttx-library-buttons-rtl check-nuttx-library-viewer-rtl check-nuttx-library-pace-rtl \
  check-nuttx-library-saves-rtl check-nuttx-library-slots-rtl check-nuttx-library-keyboard-rtl \
  check-nuttx-library-cuts-rtl
```

To run the [Heretic lifecycle test](../../tests/firmware/check_tbt_heretic_lifecycle.py), point CMake at your own IWAD. The test checks its digest against the guest, preloads the game data into simulated DDR and uses a temporary FAT32 card. It saves, restarts with a damaged partner, verifies the recovery message and checks held controls across level loads. It prints the test guest digest. Clear `DOOM_CPU_HERETIC_WAD` to remove the optional test.

```sh
cmake --preset default -DDOOM_CPU_NUTTX_TESTS=ON -DDOOM_CPU_TBT_LAUNCHER=ON \
  -DDOOM_CPU_HERETIC_WAD="$HOME/Downloads/HERETIC.WAD"
cmake --build --preset default --target check-nuttx-library-heretic-rtl
```

The [two-game test](../../tests/firmware/check_tbt_heretic.py) is optional. It uses your local IWAD on a temporary FAT32 image, verifies both games at the TFT pins and checks that TP1 worked in each session. Run from the repository root with the storage launcher and NuttX tests enabled. Set `build_dir` to the build directory in use.

```sh
build_dir=build/targets/arty-666
cmake --build "$build_dir" --target nuttx-library arty-storage-tft-sim arty-console-preload-rom
python3 -IB tests/firmware/check_tbt_heretic.py "$build_dir/toolchain/llvm/bin/llvm-objdump" \
  "$build_dir/targets" "$build_dir/targets/nuttx-library/nuttx-library.bin" \
  "$HOME/Downloads/HERETIC.WAD"
```

#### Console devices

The launcher [registers four NuttX character drivers](boards/common/rd32_devices.c) before the splash, including when SW2 skips Home. These are board-specific interfaces for the flat build. The stock games keep their existing startup. The [supervisor](launcher/devices.c) opens the devices once and keeps the handles across game exits. If startup fails it releases its own handles and registrations and leaves NSH available.

Each read returns one [complete record](boards/common/rd32_devices.h). A short buffer gives `EMSGSIZE`.

| Path | Read result | Access |
|---|---|---|
| `/dev/rdpanel0` | `struct rd32_panel` with dimensions, idle status, panel-only capability and network frame count | Only the single `O_RDWR` handle gets the indexed pixel address. Other readers get a null address. |
| `/dev/rdbuttons0` | `struct rd32_keys` with raw pins, debounced levels, last change time in timer ticks, queue peak and resync count | Observing the existing sampler leaves queued transitions for the foreground owner. |
| `/dev/rdpower0` | `struct rd32_power` with cumulative microjoules, sample count, epoch and sensor values | Reads return `ENODEV` on an unmetered SoC or `EAGAIN` before the first valid epoch. |
| `/dev/rdperf0` | `uint32_t[COUNTERS]` in `enum counter` order | One latch captures cycles, retired instructions and both cache counter groups together. |

The panel writer draws into the 320 × 200 buffer, writes a complete RGB888 palette when needed and submits [`RD32_PANEL_PRESENT`](boards/common/rd32_io.h) for local display. Palette writes and submissions return `EAGAIN` while busy. A second writer gets `EBUSY`. This ownership rule coordinates cooperating tasks in a shared address space.

Live Stats reads through the file handles. During play the foreground owner uses the same board routines directly for display, input and frame accounting. The storage build keeps the engine and its libc copy and clear routines together so changes to shell code cannot shift them into different instruction cache sets. It aligns the private game heap to 4 KiB so small changes in earlier allocations for the shell or SD card do not shift the game data within a page. The [pace test](../../tests/firmware/check_tbt_pace.py) checks for device file operations during play and compares render work and TFT output with the [pre-driver baseline](../../docs/results/nuttx.md#console-drivers).

#### UAC live statistics

Open **INFO** and tap **BTN0** again for **Live Stats**. Tap **BTN2** or **BTN3** to change pages. Once the first sample arrives, **BTN0** holds it across all pages. Tap again to start a fresh interval. **BTN1** returns to Info. No viewer or Ethernet cable is required.

| Page | Reading |
|---|---|
| Core Trace | The [eight counters](../../rtl/soc/perf_counters.v) cover the interval shown in milliseconds. IPC and CPI are instructions per clock and clocks per instruction. MIPS uses the configured CPU clock. Counts include idle, interrupts and the monitor itself. Cache wait cycles overlap. Hit percentages truncate to three decimal places. |
| Kernel | CPU busy uses the scheduler's decaying non-idle time, independent of instruction throughput. Stack bytes sum the task stack capacities. Heap statistics describe the NuttX allocator. The reserved game arena remains allocated between sessions. |
| I/O Status | The nine input bits are raw synchronized levels. Queue peak and resyncs come from the button driver. Net frames count completed [indexed transmissions](../../rtl/peripherals/ethernet/indexed_scanout.v). Local panel updates do not advance that register. The protocol rows show NuttX counters, which can wrap. They cannot indicate physical link state. |
| Power | Play, quit to Home, then open the monitor to see the last run. The chart shows the last 48 render intervals. Mean time, FPS, cycles and retired instructions cover the run. With a continuous 5 V energy reading, the page shows millijoules per rendered frame, joules, mean watts and millions of instructions per joule. |
| Rail Load | With board sensors, the chart tracks input power. The 5 V reading already includes the shared core and block RAM rail. Core power is estimated from core voltage and combined current. Jack / Bat is the external supply voltage. |
| Silicon | With internal sensors, the chart tracks die temperature. The table shows observed minima, current readings and maxima for the die and three supply voltages. Swing is the difference between the high and low readings. |
| Load Profile | With an energy meter, the bars compare mean power for the latest completed Home and pause waits and the entire active run. The E1M1 row counts the portion of play whose frames ended in that level, including partial attempts. |

The [sampler](launcher/telemetry.c) takes a counter snapshot about every quarter second while Live Stats runs and reads the OS and device statistics in succession. Only the eight hardware counters latch together. Starting a fresh interval clears the sensor charts and extrema. A dash indicates an unavailable reading. The [UAC mark](launcher/pack_mark.py) comes from the pinned IWAD at build time.

The [run meter](launcher/power.c) records each completed draw after the renderer finishes, even if the panel is busy. Startup, the launcher pause screen and the restored frame are excluded. The last complete frame ends the interval. The monitor derives elapsed time, frame rate and MIPS from the generated timer rate in hertz. Keep the guest paired with the FPGA clock it was built for. Starting a fresh monitor interval preserves the run. The [metered TFT](../../docs/architecture/arty-a7-soc.md#energy-meter) build adds live readings. On older hardware Power shows frame timing and marks the meter offline. The other three sensor pages appear only with data from [the board meter](boards/common/meter.c). A missing energy sample invalidates the affected interval. The [native test](../../tests/firmware/tbt_host/instruments.c) checks raw energy and temperature conversion. The [DRP test](../../tests/rtl/power_meter/drp.sv) checks XADC channel order and recovery from interrupted reads.

Build `arty-a7-100t-power-tft` with `nuttx-tbt` or its standalone slot for energy measurements. After playing, quit to Home, enter **INFO → Live Stats** and tap **BTN2** three times for **POWER**. The amber number is mean 5 V bus energy in millijoules per completed draw. The smaller green number is the shared core and block RAM contribution in the same units. The bus already includes that load. These readings include time between draws and use no idle subtraction.

After a metered game exits, the shell prints `TBT POWER`. The frame count is decimal. The remaining totals are hexadecimal. Divide `board_uj` or `core_uj` by 1000 and by the frame count to reproduce the display. Use `ticks` and `samples` to compare the CPU timer with the hardware integration cadence. Interrupted intervals fall back to frame timing.

#### Standalone slot

The separate `arty-tbt-slot` target builds `build/targets/arty-tbt-slot/slot.bin` for the [game slot](#standalone-boot-and-recovery). You can build the slot and run the [cold boot test](../../tests/firmware/check_tbt_cold.py) without a board. Keep the two records together. The ROM verifies the first RD01 record containing the executable. The [launcher](launcher/cold.c) copies the second record into the IWAD region in DDR. The bar tracks the copy and lights its final cell only after readback passes. A missing or damaged second record leaves the shell available and disables Play. Set SW3 and reset to enter recovery. The stock slots and the separate shell slot keep their existing layouts.

#### Home during play

Hold **BTN2 + BTN3** together on the board for 600 ms. Release both when the pause page appears. This also works inside Doom's menu or while Doom itself is paused.

| To | On the pause page |
|---|---|
| Resume | Tap **BTN0** on Resume, or **BTN1** from either page. |
| Quit to the launcher | Tap **BTN2** or **BTN3** to switch to Quit, then tap **BTN0** to confirm. |

The serial and Telnet shells stay live. While paused, `doom` reports that the console is busy and `doom quit` ends the game. Use `doom` at the launcher to start a fresh E1M1. Release held controls before using them again. Turn a slide switch off and back on to repeat its action.

The [pause path](../examples/doomgeneric/console_home.c) runs in the game task between frames. It saves the indexed picture in the private game heap, keeps a copy of the current palette and restores both before restarting the tic clock. If the snapshot does not fit, play continues. See the [simulation results](../../docs/results/nuttx.md#tbt-home-and-relaunch).

The [session state](launcher/session.c) records requests from the shell. The [foreground owner](launcher/foreground.c) controls the display, palette and button queue together. It masks held buttons on transfer and waits for outstanding panel work before handing the screen over. A stalled panel cancels the transfer. An operation by the wrong owner takes the session offline until reset.

The [supervisor](launcher/supervisor.c) lends one child the scratch stack. After the child disappears it drains TP1, checks the guard and resets the [game heap](launcher/game_heap.c), keeping its backing memory reserved for relaunch. A failed check blocks relaunch until reset. Leave the supervisor running. Use `doom quit` for normal shutdown. NuttX installs signal handlers on first dispatch, so a kill sent before the child runs can be ignored. Killing the supervisor requires reset.

The [foreground owner](launcher/foreground.c) controls the indexed frame, palette, display requests and debounced button queue. A handoff waits for the panel and drains outstanding game drawing before the menu writes. Only this owner submits a picture. The hardware reads the same 320 × 200 indices and palette for the TFT and the Ethernet stream. Only the storage launcher uses the SD slot. Touch remains unused.

#### Watching the console

Open the [browser viewer](../../src/doom-stream/README.md#browser-viewer) at Home or during play. Both launchers keep one session through menus, progress screens, play, pause and relaunch. The early splash runs before networking starts. SW2 skips the dashboard. In that mode start the viewer after the game starts, since the desktop client stops after five seconds without a complete picture. Menu navigation still uses the board buttons. At launch and resume the game drops accumulated movement and taps, and a held key needs a release before it acts again.

A [resident task](../examples/doomgeneric/console_remote.c) owns both sockets. It sleeps in `poll` when idle, checks for a pending connection before accepting and expires a silent viewer after two seconds. No game task owns a viewer descriptor. The [viewer adapter](launcher/viewer.c) supplies the next destination when the foreground presents an idle panel. Static pages repeat while a viewer is attached so a late join sees the current page. Without a viewer the panel works locally.

The [Phobos console](launcher/uac.c) draws into the 320 × 200 indexed buffer. The TFT displays it at 320 × 240. The [packer](launcher/pack_uac.py) uses the same shareware IWAD as the game. It extracts the UAC emblem from DOOR2_1 and packs the launcher art into the first record so the splash can appear while the game data loads. The generated atlas stays in the build directory.

The launcher and the monitor share [drawing primitives](launcher/indexed_draw.h). The [preview](../../tests/firmware/tbt_preview.c) gives each frame a name. For an intentional visual change, verify the affected panel pictures and explain the corresponding digest changes in the same commit. The [frame check](../../tests/firmware/check_tbt.py) also verifies the progress cells and Hangar door motion independently.

Navigation pans WIMAP0 and its episode-one lights beneath a slower grid and a fixed instrument frame. The crosshair starts on the original Hangar node. At launch, DOOR2_1 rises between DOORTRAK rails to reveal SKY1. The jambs use W28_5 and W46_38. Animation stops when the selection settles, and the launcher does no rendering during play.

## CTest

The [guest workflow](../../.github/workflows/rtl.yml) caches the verified archives and wheel. Reproduce its NuttX checks locally with

```sh
cmake --preset default -DDOOM_CPU_NUTTX_TESTS=ON
cmake --build --preset default --target check-nuttx-ci
```

CI runs the interpreter and port checks (`nuttx`) and selected pin tests (`nuttx-pins-ci`). The latter boot the Ethernet shell over UART and flash, start the TFT game without a viewer and exercise control, mirrored frames, loss of the transmit clock and reconnection. With the launcher enabled, the same lane runs the loopback FTP client and receiver, simulated SD installation, edition selection and the Ethernet transfer through MII. These use shareware and synthetic data. The TFT cases share one simulator build for each boot path.

After a core or cached SoC change, rebuild both streaming simulators before testing. With the option above enabled, run the short replay, both live panels, network startup faults, a stalled transmitter and the slow link alongside the base suites.

```sh
cmake --build --preset default --target check-rtl-ci check-guest-ci check-arty-ci check-mapped-cores nuttx-test-inputs
ctest --test-dir build --no-tests=error --output-on-failure \
  -R '^nuttx-doom-stream-(demo1-short|live|live-tft|offline|stall|slow)-rtl$'
```

The other kernel fixtures repeat the interpreter workloads in cached RTL. Those runs, the second panel build for Pico, the six network failure boots, the 10 Mb/s comparison, cold boot with both MII clocks stopped and the long replays carry `local-only` to keep the hosted job within its time budget. To include them, build `nuttx-test-inputs` and run `ctest --test-dir build -L nuttx --output-on-failure`. CTest prepares the shared game transcript before its readers and serializes writers of the same dialog. The option also adds these tests to `check-project`. Set it back to `OFF` to keep OS downloads out of the default suites.

The [port build](CMakeLists.txt) stages NuttX and builds the release variants. Register [kernel fixtures](../../tests/firmware/NuttX.cmake) and [game checks](../../tests/firmware/NuttXDoom.cmake) with the other firmware tests. Choose the checker explicitly when a stop line alone cannot establish success.

## Boot the kernel in simulation

Use `check-nuttx-boot` for the shortest path through the real `nx_start`. The interpreter starts in DDR. The cached RTL receives the flat image over UART through the ROM loader. The [boot test](../../tests/firmware/nuttx_boot.c) registers a panic notifier on the board initialization thread. The first application writes the release to stdout, sleeps and checks that the kernel clock advanced. These tests use the [output-only console](boards/arty-a7-100t/configs/boot/polled.config).

`check-nuttx-boot-panic` raises a kernel panic during board initialization. After the application wakes, `check-nuttx-boot-task-panic` raises a task assertion and `check-nuttx-boot-fault` triggers a load fault. The boot tests wait for the final kernel notifier or for the real task assertion handler to return before printing the stop line. The [host check](../../tests/firmware/check_nuttx_boot.py) verifies the ELF, loader bounds and full UART transcript, including all registers on each failure path. Every run must preserve both stack guards.

`check-nuttx-boot-signals` [sends two signals between tasks](../../tests/firmware/nuttx_boot-signals.c). A higher-priority sender preempts the first handler to send the second signal. NuttX queues it until the first handler returns. The test checks delivery order, enabled interrupts and signal masks inside both handlers, and restoration of the original mask and `errno`.

`check-nuttx-boot-lifetime` [restarts a task on caller-owned storage](../../tests/firmware/nuttx_boot-lifetime.c), then creates and retires 1,000 tasks and 1,000 detached pthreads. Each task leaves a console file open for teardown. The test checks that the kernel retires each ID, preserves the supplied stack guards and recovers the same free heap after each group. NuttX drains deferred frees during the `mallinfo` walk.

`check-nuttx-boot-preempt` [sweeps timer deadlines](../../tests/firmware/nuttx_boot-preempt.c) while a minimum-stack pthread [holds register values across voluntary switches](../../tests/firmware/nuttx_preempt.S). The timer handler processes elapsed ticks before waking a higher-priority waiter. The waiter checks the saved frame and worker progress before the worker resumes. The test also compares elapsed counter time with kernel ticks after periodic operation resumes.

`check-nuttx-boot-critical` [blocks a waiter inside nested critical sections](../../tests/firmware/nuttx_boot-critical.c). The first timer wakeup waits for the outer interrupt restore. The second arrives while scheduling is locked and switches tasks only after the last unlock. The waiter exits with interrupts masked. Its successor must resume with interrupts enabled.

`check-nuttx-boot-game-clock` tests the [game clock](../examples/doomgeneric/tic_clock.h) in a kernel task. [`console_wait`](../examples/doomgeneric/console_wait.h) sleeps while there is room for a full sleep, then yields to equal-priority tasks near the deadline. Pass its timer sample to `tic_clock_take` until it returns false. Each success gives the inclusive input cutoff for one due tic. The [fixture](../../tests/firmware/nuttx_boot-game-clock.c) checks rounding, rollover, catch-up and wake timing without the game or display.

`check-nuttx-boot-irq-race` [changes the UART receive mask](../../tests/firmware/nuttx_boot-irq-race.c) while the transmit handler disables its own interrupt. The task tries both changes at each of 1,024 instruction offsets. Each pair of bytes must cause exactly one transmit interrupt and leave the timer enabled.

## Controls

Run `check-nuttx-boot-controls` for the [simulated pin test](../../docs/results/nuttx.md#button-sampling). The [controls fragment](boards/arty-a7-100t/configs/boot/controls.config) enables the periodic [board hook](boards/common/buttons.c). It reads the pins once, then timestamps the sample with the free-running timer. Delayed kernel ticks can run back to back.

The [button stream](boards/common/button_stream.h) qualifies each bit independently. Two matching samples at least half a tick apart confirm a change. A return to the held level cancels that candidate. The queue records one complete mask at the actual confirmation time, even when several keys change together.

Use [`rd32_buttons_take`](boards/common/buttons.h) for one record per interrupt guard. After overflow, `BUTTON_RESYNC` delivers the latest confirmed state and its confirmation time. An epoch flush returns the held state and the current time, preserving pending candidates. Both paths discard stale history and count any overflow in `resyncs`. Build `button-stream-test` and run CTest `input_levels.stream` for the [host checks](../../tests/software/button_stream.c).

Sampling starts at boot so a key held at the shell can qualify before launch. [`console_buttons_start`](../examples/doomgeneric/console_buttons.h) records the counter after flushing input from before play. When the game owner exits, even during startup, `rd32_buttons_stop` disables sampling until reboot. If play began, `console_buttons_finish` then counts any pending overflow. Deterministic play requires zero losses across the whole session, including level loads. The [native level test](../../tests/software/doom_levels.c) checks both boundaries.

## NuttShell

Build `nuttx-nsh` for a flat image with the release's `nsh_main` as the initial task. The three [shell checks](../../tests/firmware/check_nuttx_nsh.py) below share one guest. Cached RTL uploads `build/targets/nuttx-nsh/nuttx-nsh.bin` through the [simulated ROM](../../docs/results/nuttx.md#nuttshell).

```sh
cmake --build --preset default --target check-nuttx-nsh check-nuttx-nsh-writers check-nuttx-nsh-reset
```

These check interactive commands, termination during output and [reset during a foreground command](../../docs/guides/simulate.md). The interpreter runs the reset case uninterrupted to show what the pending input would have done.

`check-nuttx-nsh-stack` links a [separate test guest](../../tests/firmware/nuttx_nsh-stack.c) that replaces `uptime` with a stack report. It runs `help -v` directly and in a child shell, then checks both [stack measurements](../../docs/results/nuttx.md#shell-stack-use) against the space available after TLS and arguments.

`check-nuttx-nsh-assert` links a [diagnostic guest](../../tests/firmware/nuttx_nsh-assert.c) in which `sh -c "sleep 1"` deliberately triggers an assertion in the child shell. When the parent prompt returns, run `echo $?` for the exit status and `dmesg` for the source location and task name. The ordinary guest keeps the release's `sleep` command.

An assertion in the shell itself loses the prompt. Its saved PC can be inside `_assert`. A bad load or illegal instruction stops the whole system, even in a child. Both require a reset, which clears the RAM log. Save the UART output and the matching ELF first.

For a trap, search for the printed PC followed by `:` in `build/toolchain/llvm/bin/llvm-objdump -dt build/targets/nuttx-nsh/nuttx-nsh.elf | less`. Use the ELF for the guest you ran. Match the enclosing symbol and instruction to the source under `tests/firmware` or the staged tree named in `build/targets/nuttx-arty-a7-100t-boot/source.txt`. For example, the [boot fault](../../tests/firmware/nuttx_boot.c) traps at the load under `bad_load`, also named `task_action` in the symbol table. The ELF lacks line tables, so optimized C can be ambiguous.

The [shell profile](boards/arty-a7-100t/configs/boot/nsh.config) uses the serial console below. Wait for `nsh> ` before typing. Use `help` to list commands, `uname -srm` to check the release and `dmesg` to read the RAM log. The terminal echoes input. Readline handles erase and backspace. The [line adapter](apps/console_line.c) rejects the entire command if it cannot fit with its newline and terminator. It builds under the release's `apps/external` hook and links only into the shell.

Run `sleep 30 &` to start a background task. If the shell prints `sh [2:100]`, the PID is 2 and the priority is 100. Use that PID in `kill -0 2` to check the task, then `kill 2` to stop it. Use `echo $?` immediately after a command to see its status. Each command accepts seven words including its name. End a background command with `&`. When you separate commands with `;`, a failed command skips the rest of that line.

**Keep the printed PID.** A foreground command can replace `$!` with the shell's own PID. Then `kill $!` has the same effect as `kill 1`. You lose the prompt until reset. Prefer normal completion when possible. A killed task can [leave heap allocated](../../docs/results/nuttx.md#nuttshell).

A `kill` queued with launch can report success before the task installs its signal handlers, so check the printed PID with `kill -0` and repeat the stop request if it is still running.

The [shell exit wrapper](apps/console_session.c) handles return, `exit` and termination by signal. If the task died waiting for space in the transmit ring, the [serial driver](boards/common/serial.c) resumes the transmitter and releases only that task's locks. Direct deletion of another task would bypass this wrapper. The shell uses signals and the game has no sibling threads.

Build all NuttX code with the [port flags](arch/rd32i/src/cmake/platform.cmake). Plain `char` is unsigned throughout the OS and Apps so the release's readline can promote `0xff` to `int` without confusing it with EOF. The game and its native live reference use the same unsigned convention to keep byte handling consistent. The bare-metal compiler default remains signed.

### Game task

Build `nuttx-doom` for the headless console or `nuttx-doom-lcd` for the LCD console. Both [images](../examples/doomgeneric/NuttX.cmake) combine NSH, the TP1 renderer and the pinned shareware IWAD. The port exports its public headers and ABI in `application.rsp`. NuttX supplies startup, libc and the scheduler. The [console adapter](../examples/doomgeneric/console_platform.c) uses one game clock for command cutoffs and waits for TP1 at each draw.

At the prompt, run `doom` for E1M1. Use New Game to restart before quitting. Quit returns to the shell. Reload the image to launch again. Neither image supports saving games.

Run `check-nuttx-doom-rtl` or `check-nuttx-doom-lcd-rtl` to include the corresponding `-handoff` check. Each uses the real game image and the test preload ROM. It pastes 80 bytes immediately, runs the full shell script and [tests the startup size limit](../../tests/firmware/check_nuttx_limit.py). The headless target also runs `check-nuttx-doom-setup`. It checks serial traffic during initialization, [cancellation](../../tests/firmware/check_nuttx_setup.py) before, during and after it, and rejection of uninitialized game memory.

The [LCD adapter](../examples/doomgeneric/console_display.c) requests a fast classic snapshot only when the panel is idle. A busy PRESENT would stall interrupt service. The game keeps processing controls and drawing during panel startup and scanout. Each snapshot retains its own palette. After Quit the backlight stays on with the last picture.

Run `check-nuttx-doom-lcd-rtl` to take a health bonus and quit on cached RTL with DDR preloaded. The [checker](../../tests/firmware/check_nuttx_lcd.py) compares headless and LCD game state against native Doom, then checks each completed SPI transfer against the draw that requested it. Find traces in `build/targets/nuttx-doom-lcd/pickup/` and [results here](../../docs/results/nuttx.md#lcd-pickup).

Use `check-nuttx-doom-lcd-upload-rtl` for the slower end-to-end test. It sends the LCD game and IWAD through the [ROM loader](../../docs/guides/simulate.md#cached-console) over simulated UART, checks DDR readback and repeats the pickup and shell checks on the uninstrumented game. Traces go under `build/targets/nuttx-doom-lcd/upload/`.

Run `check-nuttx-doom-lcd-kill-rtl` to interrupt display startup and play from NSH. The [test](../../tests/firmware/check_nuttx_lcd_kill.py) checks when the shell answers and how the panel finishes an accepted snapshot independently. Only the case before the first snapshot uses a [test link](../../tests/firmware/nuttx_doom-cancel.c) that yields before the draw. The normal game first yields after it. See the [phase results](../../docs/results/nuttx.md#lcd-cancellation) and traces in `build/targets/nuttx-doom-lcd/kill/`.

Run `cmake --build --preset default --target check-nuttx-doom` for the [interpreter test](../../tests/firmware/check_nuttx_doom.py). It checks the linked IWAD, rejects extra arguments, drives the menu through simulated control pins and verifies shell recovery. The final graphics SRAM snapshot must match the native Quit prompt. This test is separate from `check-nuttx` so kernel tests need no game data. See the [simulation results](../../docs/results/nuttx.md#headless-e1m1).

The test also launches `doom &` and terminates it with `kill` during startup and during play. A [test-only link](../../tests/firmware/nuttx_doom-error.c) triggers engine errors in both phases using keys held at the shell. During play it delays the first command past its deadline so the RTL test can check that the game still yields to the shell. The interpreter watches `playing` to distinguish phases and repeats each script to check that pin reads cease at release. Find each dialogue, pin script and trace under `build/targets/nuttx-doom/`.

Run `check-nuttx-doom-rtl` to repeat the interpreter sessions on the cached headless SoC with [DDR preloaded](../../docs/guides/simulate.md#cached-console). The [RTL checker](../../tests/firmware/check_nuttx_doom_rtl.py) compares UART bytes, bounds receive service gaps and checks scheduling, Quit delay and cleanup. It repeats Menu Quit with a second launch during play. Both runs must consume inputs on the expected tics, complete a TP1 fence before each draw returns and match every native picture, including those after the refusal. Traces go under `build/targets/nuttx-doom/rtl/`.

Run `check-nuttx-doom-walk` for movement, firing, pause and menu controls on the interpreter. A [test link](../../tests/firmware/nuttx_doom-walk.c) records game state after each draw and reports it with the input loss and dropped tic counters at Quit. The [checker](../../tests/firmware/check_nuttx_walk.py) derives commands from simulated pin reads and compares the states with native Doom. `check-nuttx-doom-walk-rtl` adds cached runs of both the test link and the unmodified game and checks every picture.

Both targets also [reload E1M1 twice](../../tests/firmware/nuttx_restart.py) and check which buttons survive each input reset. On cached RTL a shared script starts a Use tap before the first load and confirms both transitions during it. A second script shifts the launch against the timer with leading spaces at the shell so all four samples fit inside the load. Both must discard the tap. The second load tests a Right release across the reset. Find the traces in `walk/` and `restart/` under `build/targets/nuttx-doom/`.

Run `check-nuttx-game-config` to build the shell libraries with controls and check the resolved settings. The [game fragment](boards/arty-a7-100t/configs/boot/game.config) adds NuttX math support for `fabs` and FILE streams for standard I/O. It keeps the small shell's [floating-point parser settings](../../docs/guides/extend.md#change-the-compiler). Only this configuration enables BSD components and selects NuttX's faster Newlib string routines for both kernel and application.

Run `check-nuttx-game-memory` and `check-nuttx-game-strings` on the interpreter and cached RTL. Both run before the scheduler starts and need no game data. The [memory test](../../tests/firmware/nuttx_game-memory.c) checks copy, fill and comparison through 64 bytes. The [string test](../../tests/firmware/nuttx_game-strings.c) checks length, search, comparison, copy and concatenation with high bytes, truncation and padding. Both cover every alignment modulo four and check guard bytes.

The [external application](apps/CMakeLists.txt) registers `doom` with the shell. The [spawn hook](apps/game_stack.c) claims the stack at the bottom of scratch before NuttX writes any task state. A failed spawn returns the claim. After a successful spawn the stack belongs to that task until reboot. Invalid and duplicate invocations get independent heap stacks, and the engine refuses to start there.

The owner [initializes engine globals](apps/game_memory.c) with interrupts enabled. The [build check](check_deferred.py) allows [`doom_run` and `doom_release`](apps/game.h) across this boundary and also `heretic_run` when linked in the storage image. Both launcher images explicitly select the private heap check, which rejects direct allocator imports from deferred objects. The single-run images use the system heap. Keep the shell and game at the same FIFO priority. The game must yield or block to let the shell run.

On exit, the owner stops input. Until initialization finishes it must leave the engine untouched. Once ready, it also [polls TP1 status](../examples/doomgeneric/console_display.c) for at most one game tic. The ordered read follows posted writes. Cleanup must work during a signal or engine error, so it uses the hardware counter and never sleeps or prints. A timeout or TP1 error turns an otherwise successful exit into failure. The shell remains usable. Reboot before reusing graphics memory.

After cleanup the owner checks a guard immediately above TLS and arguments. Damage writes `Doom stack overflow` to the RAM log and prevents a successful exit. A store just below scratch traps immediately. The guard detects writes to those words and cannot catch every overflow.

Run `check-nuttx-nsh-game` for the [small shell fixture](../../tests/firmware/nuttx_nsh-game.c). Append `-return` or `-error` for failed return or explicit exit, and `-startup` or `-playing` to send a signal. Use `-retry` to launch after a usage error and failed spawn, or `-missing` to omit the stack assignment. Use `-guard` and `-guard-high` to corrupt opposite ends of the guard, and `-deep` for a store below scratch. The [checker](../../tests/firmware/check_nuttx_nsh.py) verifies terminal output and the cached RTL execution path.

### Measure DEMO1 in simulation

With the [Doom inputs](../../docs/guides/simulate.md#doom) installed, run the two headless simulations separately. Replace `full` with `short` for the bare opening and use `check-nuttx-doom-demo1-short-rtl` for the NuttX opening.

```sh
cmake --build --preset default --target profile-arty-demo1-tp1-full
cmake --build --preset default --target check-nuttx-doom-demo1-rtl
```

The NuttX test preloads DDR, starts NSH and sends `doom` over the simulated UART. The [test link](../../tests/firmware/nuttx_doom-demo1.c) advances Doom time one command at a time. The scheduler clock, input sampling and TP1 run normally. The full test also checks the exit status, RAM log and return to NSH.

The [checker](../../tests/firmware/check_nuttx_demo1.py) compares the indexed framebuffer with the pinned native stream when the TP1 fence returns in `DG_DrawFrame`. It excludes startup and the first draw from timing. Find the UART, event trace and per-frame counters under `build/targets/nuttx-doom/demo1/`. The [results](../../docs/results/nuttx.md#headless-demo1-throughput) measure unpaced rendering. Live play uses a separate game clock and can skip display transfers.

## Serial console

Run `check-nuttx-serial` for the [interrupt-driven profile](boards/arty-a7-100t/configs/boot/serial.config). The ROM owns the UART until it acknowledges `G`. Once startup has initialized RAM, the [board](boards/arty-a7-100t/initialize.c) seeds the receive ring with bytes already in the FIFO. Only the [lower half](boards/common/serial.c) owns the ring at this point. Once the kernel is running, the board registers `/dev/console` and drains any further arrivals through the serial upper half before idle opens stdio. Syslog goes to `/dev/kmsg` in RAM.

The [guest](../../tests/firmware/nuttx_serial.c) reads a line sent at handoff, prompts, reads another line and checks the RAM log. The [host](../../tests/firmware/check_nuttx_serial.py) verifies the complete echo and compares the transmitted bytes with FIFO arrivals and reads in cached RTL. `TIOCGICOUNT` distinguishes software ring drops from hardware overrun and framing flags. A sticky flag can represent several faults.

`check-nuttx-serial-errors` sends a bad stop bit, then overfills the hardware FIFO with only the RX interrupt masked. The [task](../../tests/firmware/nuttx_serial-errors.c) checks that the error handler cleared each flag before `TIOCGICOUNT` can clear it by polling. It verifies retained bytes, fault counts and recovery. A second bad frame arrives while a higher-priority task waits in `read`. The same read must return the next good byte without a retry.

`check-nuttx-serial-large` repeats the same 80-byte handoff with 16 KiB more BSS to clear. Retest this boundary when the guest grows. Input that arrives while startup initializes memory still depends on the hardware FIFO. For each continuous burst the [checker](../../tests/firmware/nuttx_serial_deadline.py) bounds both the gap between reads and the time left waiting after the receive interrupt asserts. Raising the trigger reduces the space left for arrivals during service.

Use `tcgetattr` before changing console settings. The UART reports its fixed 8N1 format and baud rate. Hardware changes return `EINVAL`. The NuttX upper half handles echo, line editing, `VMIN` and `VTIME`. A raw read waiting on an empty ring can request a batch. If data is already available, handle short reads.

`check-nuttx-serial-registration` forces `uart_register` to fail. The board must report the failure through the polled UART before any task uses the console.

The [UART](../../rtl/peripherals/uart/README.md) interrupts when its transmit queue needs refilling. The driver writes while there is space and reports empty only after the last stop bit. Drain the console before handing it off or resetting it.

`check-nuttx-serial-driver` [fails each IRQ attachment](../../tests/firmware/nuttx_serial-driver.c), retries the first open and exercises the last close before idle takes its permanent reference. It polls `txempty` directly after one byte, two bytes and a full queue because `tcdrain` can sleep past an early result. Cached RTL compares both paths with [stop bits observed on TX](../../docs/guides/simulate.md). A longer write must also refill the FIFO from an interrupt during `tcdrain`. The upper half sleeps between polls, so the caller may resume on the second tick after the final stop bit.

`check-nuttx-serial-ring` [holds the reader](../../tests/firmware/nuttx_serial-ring.c) while interrupts fill the receive ring. It verifies a full ring, counts excess bytes discarded across wrap, and checks the next read. The trace must show receive service during a log write whose contents are read back from RAM.

The [serial interrupt handler](boards/common/serial.c) limits queued transfers per trap and checks for an enabled, pending tick during service. The remaining queue can interrupt again after return. Refusing one transfer ends the upper-half loop. The driver test also writes from the receive callback at that boundary to check that a polled interrupt writer can still make progress. Such synchronous writes can delay the timer. Keep logs in RAM.

`check-nuttx-serial-deadline` [masks one serial source](../../tests/firmware/nuttx_serial-deadline.c) to fill its queue, displaces both caches and releases the source at different offsets before the next tick. The [RTL check](../../tests/firmware/nuttx_serial_deadline.py) requires a blocked task to wake and measures from each actual deadline to the first COUNT high read. The active RX service check starts at release in this deliberate backlog test.

`check-nuttx-serial-load` sends, receives and exchanges 4 KiB through the [real serial driver](boards/common/serial.c). The [guest](../../tests/firmware/nuttx_serial-load.c) checks each received byte and reports short reads and drops. The [checker](../../tests/firmware/nuttx_serial_load.py) compares pin traffic with the application report, measures low-priority task progress and flags tick delays. See the [simulation results](../../docs/results/nuttx.md#serial-throughput).

## Scheduler timing

Use the [simulation results](../../docs/results/nuttx.md) for measured costs. The [checker](../../tests/firmware/nuttx_timing.py) saves raw events and sample tables beside each guest image. Only cached RTL supplies clocks.

- `check-nuttx-boot-handoff` [wakes a higher-priority waiter](../../tests/firmware/nuttx_boot-handoff.c) with warm caches, then displaces the data cache, the instruction cache and both. `handoffs.csv` separates the switch from scheduler and semaphore work.
- `check-nuttx-boot-idle` [runs identical work](../../tests/firmware/nuttx_boot-idle.c) with the periodic timer masked and enabled. The [latency check](../../tests/firmware/nuttx_latency.py) verifies equal foreground instruction counts and writes `ticks.csv` with the deadline, interrupted instruction, handler timing and return for each tick.
- `check-nuttx-boot-load` [moves the deadline across TP1 column bursts](../../tests/firmware/nuttx_boot-load.c) during DDR traffic. It compares regular waits for idle with one long burst that stalls a STATUS read. It also checks latency during cached reads and streaming writes.

## Component tests

- [Delay](../../tests/firmware/nuttx_delay.S) measures the NuttX board driver against the hardware counter.
- [Startup](../../tests/firmware/nuttx_start.S) substitutes a test for `nx_start`, dirties memory and enters startup again.
- [Early fault](../../tests/firmware/nuttx_fault.S) requires both simulators to report a halt. The interpreter also checks the original fault cause and address.
- [Early serial](../../tests/firmware/nuttx_uart.S) checks the exact output of single-byte and bounded string writes. The [driver](boards/common/uart.c) uses the UART's blocking byte store before the scheduler or interrupts are available.
- The [stack test](../../tests/firmware/nuttx_stack.c) links the release's TLS and argument setup routines. It wraps `nx_start` and substitutes a test allocator to check stack ownership, bounds and restart.
- The [diagnostic snapshot](../../tests/firmware/nuttx_snapshot.S) checks every register, the return PC and the interrupt mask saved by `up_saveusercontext` with interrupts enabled and disabled.
- The [register dump](../../tests/firmware/nuttx_registers.S) sends a known frame through the low console. The [output check](../../tests/firmware/check_nuttx_registers.py) verifies every field, including the saved stack pointer used by the scheduler's overflow check.
- The [trap test](../../tests/firmware/nuttx_trap.S) substitutes an assembly dispatcher to check every saved and restored register, both mask states and the stack selected for dispatch.
- The [IRQ test](../../tests/firmware/nuttx_irq.c) starts with an armed deadline, checks mask changes and receives consecutive timer and UART transmit interrupts through the installed vector. Its dispatcher substitutes for the scheduler.
- The [dispatch test](../../tests/firmware/nuttx_dispatch.c) controls the ready list and substitutes the IRQ callback and panic hooks. It checks stale interrupts, an unchanged selection, a wakeup inside an IRQ and voluntary switches between scratch and DDR using the NuttX scheduler's context accounting.
- The [exit test](../../tests/firmware/nuttx_exit.c) replaces task teardown with a routine that overwrites the retiring stack and task record. It checks two suspended frames before resumption and verifies that both surviving tasks run.
- The [signal test](../../tests/firmware/nuttx_signal.c) substitutes a delivery callback. It covers an interrupted task and a suspended task, a switch during delivery, a second queued action and resumption with the original interrupt mask.
- The [trap rejection tests](../../tests/firmware/nuttx_reject.c) cover invalid requests on both task and interrupt stacks, stack bounds, a missing resume frame and bad loads in a task and during teardown. Each image triggers one fault. The [UART check](../../tests/firmware/check_nuttx_reject.py) compares the entire report with the expected cause, value and PC from the linked image. Run this group with `check-nuttx-reject`.

## Configuration and memory

The [boot profile](boards/arty-a7-100t/configs/boot/defconfig) uses integer arithmetic. The pinned freestanding toolchain supplies no math library, so this profile omits libm and conversions such as `strtold`.

The boot build adds [diagnostics](boards/arty-a7-100t/configs/boot/diagnostics.config) for assertions, source locations and outgoing stack checks. The stack test uses a separate `nuttx-configure-release` build without that fragment. This lets it check the `-ENOMEM` return for oversized arguments, where NuttX would otherwise assert first. Both builds use the same staged sources and separate Ninja directories.

The loader places code in DDR. The [SoC map](../../cmake/designs/ArtyGameMap.cmake) supplies the executable window (`ROM0`) as NuttX primary RAM. The generated `memory.ld` describes that window, writable DDR (`SRAM`) and on-chip scratch (`STACK`). A change to any region selects a new build directory. Hardware permits writes to the code window.

The [entry point](arch/rd32i/src/start.S) masks interrupts and installs an early fault vector. It copies initialized data and clears BSS before entering `nx_start`, skipping the prefixes reserved for `*.deferred.o`. This lets the board drain the UART before the receive FIFO fills. The game link budgets entry, stack painting and early data against the FIFO depth and bit period. Until the kernel installs its handler, the vector triggers a nested fault to halt the CPU with the original trap registers intact.

The [linker script](arch/rd32i/src/boot.ld) reserves the idle stack at the top of scratch and the interrupt stack below it. A full frame separates the two so that a trap near the idle limit cannot put saved registers inside the handler's stack. A 16-byte guard sits below the interrupt stack. Startup fills both stacks and guards with `0xdeadbeef` before using the stack. The [heap](arch/rd32i/src/heap.c) gets the remaining writable DDR after BSS.

[Trap entry](arch/rd32i/src/trap.S) saves the frame on the interrupted stack and passes its address, cause and value to `rd32_dispatch` with interrupts masked. Dispatch starts at the interrupt stack top unless the original SP was already on that stack, including its top. In that case it runs below the saved frame to preserve live calls. The returned frame chooses the registers, PC and interrupt mask restored by the return path.

The [dispatcher](arch/rd32i/src/dispatch.c) publishes the interrupted frame while it handles an IRQ. A handler can change the ready list. The new head runs on trap return. Outside a handler, a voluntary switch traps at a single write to the read-only cause register. Only a matching instruction, PC and request advance past that word. Other faults report the original cause, value and PC before calling NuttX panic handling.

[Task exit](arch/rd32i/src/exit.S) masks interrupts and moves to scratch before `nxtask_exit` can release the current stack. Teardown runs outside interrupt context. Its final ready-list head becomes the running task before the restore request. The dispatcher discards the temporary frame on scratch and resumes the new task's saved frame.

For [deferred signals](arch/rd32i/src/signal.c), the recipient resumes in a trampoline below its saved frame. It [must have space for one more frame](../../tests/firmware/nuttx_signal-bounds.c) before any stack write. The trampoline enables interrupts for the callback, then masks them to recheck the queue. Signal return uses the same restore path as exit to resume the original frame. The kernel handles a self-signal in thread context directly.

[Thread stacks](arch/rd32i/src/stack.c) grow down. Thread-local storage (TLS) starts at the allocation address, followed by the argument vector. Caller-supplied stacks must be aligned. A bottom allocation must leave at least the execution space of a minimum-sized pthread after TLS. [Restart](arch/rd32i/src/context.c) rebuilds the saved registers at the top, preserving TLS and arguments.

- `nuttx-inputs` checks the [pinned downloads](Inputs.cmake) on every invocation. It reuses cached files offline and refuses a bad digest. The Kconfig commands import directly from the verified wheel with Python site packages disabled.
- `nuttx-stage` extracts the [release pair](Release.cmake) under `build/targets/nuttx-arty-a7-100t-boot/`. Its `source.txt` points to the active source tree. A pin or patch change selects a separate tree. Port edits reuse it. Removed port files move to `retired-*` beside `src`. After an interruption, rerun the same command to finish the update. Unexpected changes stop the build.
- `nuttx-configure` selects the cached console ISA and configures the real OS and Apps with the project LLVM. Unset shell overrides for compiler flags, include paths and library paths before running it. The release's own `mkversion` reads its archived `.version`. The boot profile excludes the build timestamp. `build.txt` points to the selected Ninja directory. Changes to the [configuration script](configure.py), port file list, Kconfig, defconfig or CMake inputs select a fresh configuration. Ordinary C and assembly edits keep the same one.
- `check-nuttx` compares the staged files and links against both archives. It tests interrupted updates, checks architecture defaults independently with an empty Apps menu and rejects shifted or malformed patch hunks. The [ABI test](../../tests/firmware/nuttx_abi.c) uses the full build's flags to check integer types, limits and format strings.

Keep architecture support in [arch/rd32i](arch/rd32i/) and board choices in [boards/arty-a7-100t](boards/arty-a7-100t/). The [registration patch](patches/0001-rd32i.patch) only inserts lines into the staged OS `arch/Kconfig`. The [staging step](stage.py) also corrects the pinned VFAT parser so the dot in an eight-character basename plus extension does not count against the eleven-byte directory key. The custom board lives outside the OS tree. The [cached console](../../docs/guides/simulate.md#cached-console) provides the simulated hardware.

The SoC map generates the interrupt numbers and masks in `generated/rd32_soc.h`. An IRQ number is the bit index. Use the mask for register access. The [saved context](arch/rd32i/include/irq.h) uses the [two-stack regression](../../tests/firmware/arty_console_switch.S) layout. The [mask functions](arch/rd32i/src/control.S) return the previous enable bit on save or enable. Restore that value when leaving a nested critical section.

The [interrupt controller](boards/common/irq_controller.c) masks every source and installs the trap vector before enabling global interrupts. Changes to one source preserve the other sources and the caller's global mask. The lowest enabled pending line has priority. A negative result means the interrupt has cleared. A level still asserted on return triggers another trap.

The [Arty board](boards/arty-a7-100t/Kconfig) selects a [counter-based delay](boards/common/irq_timer.c). It reads the free-running timer on either side of a low-word sample to detect rollover. Delays use the generated timer frequency and leave the scheduler compare register alone.

The [scheduler tick](boards/common/tick.c) advances from the previous deadline and retains fractional timer counts. A delayed interrupt reports each tick due at entry. The [tick test](../../tests/firmware/nuttx_tick.c) masks interrupts across two deadlines and checks the third against the original schedule. It counts calls in place of the scheduler.
