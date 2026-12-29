# RD32I NuttX scheduling and console in simulation

NuttX 13.1.1 on the cached console, headless unless marked LCD. All times use simulated CPU clocks. The [Arty route estimates](arty.md#routed-nuttx-console-images) are separate from these simulation measurements.

The [NuttX port](../../firmware/nuttx/README.md#nuttshell) now builds the kernel and Apps with unsigned `char` so that a received byte cannot equal EOF. This changed code generation and placement. The tables use rebuilt images unless marked otherwise. See this file at `93fe50c` for the signed builds.

The [interpreter suite](../../firmware/nuttx/README.md#ctest) passed 70/70 on macOS at `445a83e`. A separate clean build at `a379654` passed all 70 and reproduced all 56 guest binaries it built. Omitting r27 from the [trap save and restore](../../firmware/nuttx/arch/rd32i/src/trap.S) in that copy failed eight tests and blocked the dependent walk. The new workflow step has yet to run on GitHub or Linux.

## NuttShell

`check-nuttx-nsh` uses two entry points from the [pinned Apps archive](../../firmware/nuttx/Inputs.cmake). Background commands add the built-in registry, `sh`, signal actions and task management to the interactive guest.

| Input or output | SHA-256 |
|---|---|
| `system/nsh/nsh_main.c` | `205c97e0f9ed94182635b94887bfe2ad1ac3825f41b2368ca3429f3ee78e2e16` |
| `system/nsh/sh_main.c` | `fa3ed7217c6e53d2006d102a450a8c749f8cf33f090556c848f2dcea2ef8547f` |
| Guest, 123,824 bytes | `af45062a0eea6b93923f5bf9a233b021f21a9dd07e47954958a9525bc0311a9b` |

Moving task exit handling into the shell added 28 bytes to the plain NSH image and changed code placement. See `f0256df` for the previous measurements. Both models matched all 1,371 terminal bytes for 656 bytes of input. The interpreter took 4,129,863 steps from DDR. Cached RTL took 169,523,744 CPU clocks including the ROM upload. Of the 80 bytes sent at handoff, the first waited 29,951 clocks for service against an 81,900-clock limit. Peak RX occupancy was 24 of 64. During a long echo the receiver accepted all 39 bytes of the next three commands.

The [test](../../tests/firmware/check_nuttx_nsh.py) started `sleep 4 &`, checked that the child existed and terminated it. In RTL the scheduler released its task control block 363,035 clocks after entry to `cmd_sleep`. A second probe reported no such task and status 1. The next successful command restored status 0.

The shell accepted 62 characters, rejected longer lines through Enter and stayed usable after `0xff` alone, inside an argument and after a full fragment. The test stops halfway through the last LF stop bit with the next prompt and erase sequence queued. It does not measure interactive response on a board.

`check-nuttx-nsh-writers` killed the second of five concurrent `help -v` tasks. At `9569283` this stranded the TX mutex and neither model regained the prompt. With the exit handler, four full 344-byte reports arrived and the shell answered both `echo` and `help -v`. The interrupted writer emitted 186 bytes on the interpreter and 265 on cached RTL. The runs took 16,267,938 steps and 179,607,391 clocks respectively.

At `f0256df`, an interpreter probe replaced `uptime` with a reading of `mallinfo().uordblks` at the prompt. Killing 40 background sleepers left 17,920 bytes allocated, 448 per task. In a control with 40 background echoes that finished normally, heap usage returned to the starting value of 10,220 bytes.

`check-nuttx-nsh-reset` pasted `sh -c "help -v"` followed by `echo STALE`. The uninterrupted interpreter control executed both commands in a session of 1,429,220 steps. Cached RTL reset at the end of the help heading, 41,129 clocks after entry to `sh_main`. The driver had read all 27 input bytes and 20 output bytes remained queued. After a second verified ROM upload the shell printed a fresh prompt, reported PID 2 absent and ran the help command again. No stale output appeared. Both boots together took 326,567,533 clocks.

### Startup with a game in DDR

The [game handoff tests](../../firmware/nuttx/README.md#game-task) paste 80 bytes immediately after simulated ROM handoff with DDR preloaded. The earlier headless image (`a486db39`) first read the UART at clock 675,767 and lost 16 bytes. Deferring the game's 59,552 initialized bytes and 241,900 BSS bytes left 10,692 bytes for early startup. Both images accepted all 656 bytes of the full shell session.

| Cached RTL image | First read | Clocks left before byte 64 | SHA-256 |
|---|---:|---:|---|
| Headless | 40,201 | 43,001 | `40e3c3d17f79269c7ae02b7f90179212d8ba4c62e89ec0a47f9158ae8e2f0f51` |
| LCD | 40,206 | 42,996 | `9aa74c2eabe838e0112eccdbbe3bcee21d33dea5eb4ac61c9555a7e811c23ba1` |

The [link test](../../tests/firmware/check_nuttx_limit.py) accepted 14,960 early bytes and rejected 14,976. In the headless game, 74 reads of a 112-byte paste occurred during the 1,179,043 clocks of game initialization. The maximum service gap across the paste was 21,091 clocks against an 81,900-clock limit. On a [separate test link](../../tests/firmware/nuttx_doom-setup.c), NSH recovered from kills before the copy, between copy and clear, and after both. Skipping initialization exposed the nonzero DDR pattern.

The first command cutoff moved relative to the status bar message. Advancing the interpreter controls by one timer sample preserved the native Quit picture. Cached RTL kept the original start and matched all 47 Quit pictures. The minimum margins to a command cutoff were 6.141 ms and 4.890 ms respectively. The following tables retain the earlier builds identified by their hashes.

### Game libc

With startup fixed at `3c83e79`, the [game configuration](../../firmware/nuttx/README.md#game-task) switched 17 string objects in NuttX libc. Eleven link into the game. The headless and LCD application objects stayed byte-identical. Each binary grew by 2,776 bytes. The initialization copy and clear took 558,327 cached RTL clocks. The driver read 74 bytes during that interval and the maximum service gap was 21,133 clocks.

| Cached RTL image | Bytes | First UART read | SHA-256 |
|---|---:|---:|---|
| Headless | 4,766,928 | 40,220 | `7ca265807123485cb4e0efbca57752ce056c5fd4ee2c70c61785a5fd4d5505cf` |
| LCD | 4,767,044 | 40,221 | `7542c488bb5113064a65b328469665712220ee5358c6a2859e0f631fee5bda36` |

The shorter delay from the status bar message to live play moved button confirmations. Starting the Quit script earlier preserved its command tics and all 47 native RTL pictures. The minimum margins were 5.980 ms on the interpreter and 6.326 ms on cached RTL.

| Fast string regression | Interpreter states | Cached RTL pictures per link | Smallest command margin |
|---|---:|---:|---:|
| Walk | 113 | 110 | 5.676 ms |
| New Game, two runs per link | 126 each | 119 each | 2.040 ms |

All states and pictures matched their native references. The [restart scripts](../../tests/firmware/nuttx_restart.py) time the Use tap against a shorter first load. The shared script confirmed both transitions inside the load with at least 4.636 ms to spare. Fitting all four raw reads inside it required separate timings for the game and recorder. The smaller confirmation margin there was 1.025 ms. The live press was only 0.17 ms after entry, so check the raw edge timing again with each image. On the interpreter, delaying the second skill selection put two samples inside the load and let the test exercise both sides of the reset.

The LCD pickup matched 104 indexed pictures on each of three links and 94 SPI pictures on both LCD links. All eight LCD cancellations passed with DDR preloaded. The idle kill required four more shell queries to land after the first transfer. The ROM upload results below refer to the earlier image.

In a separate unpaced, headless DEMO1 simulation, all 256 opening pictures matched native Doom and the TP1 counters agreed at every fence return. These 255 intervals exclude startup. Times use a nominal 65 MHz.

| Test link | Clocks | Retired | Mean ms | Worst ms | Late frame numbers |
|---|---:|---:|---:|---:|---|
| Small strings `8b4f6048` | 276,102,991 | 106,482,708 | 16.658 | 31.282 | 133 |
| Fast strings `5ecaf18c` | 249,200,847 | 87,165,898 | 15.035 | 26.987 | None |

### Game stack in scratch

After `a400fed`, the [game launch hook](../../firmware/nuttx/apps/game_stack.c) and exit check added 1,164 bytes to each game image. The stack occupies the lowest 16 KiB of scratch and contributes no bytes to the UART upload. The shell-only image kept its original hash.

| Cached RTL image | Bytes | First UART read | SHA-256 |
|---|---:|---:|---|
| Headless | 4,768,092 | 40,220 | `963d468f1e9c20255e1df3d6144b094e9af36350db7c20336d6b7f68d32bc274` |
| LCD | 4,768,208 | 40,220 | `ade4e1be934c18a6cdc38edab437ebfa3f854818fe1a975178136b76909ef703` |

The game runs below used preloaded DDR in simulation. Headless setup read 74 bytes in 600,725 clocks with a maximum service gap of 21,152 clocks. Both Quit runs matched all 47 native pictures. In one, NSH refused a second launch after picture 25. The remaining 22 pictures and the owner's stack guard were intact.

The walk matched 113 interpreter states and 110 pictures on each cached link. Moving the cached tap sequence 5.28 ms earlier kept each pulse group within one tic. Both New Game scripts matched 126 interpreter states and 119 pictures per cached link. The strict test aligned the two launches with leading spaces in the shell command, then used identical pin timing. All four Use reads fell inside the first load. The nearest edge was 0.528 ms from a boundary and the smallest confirmation margin was 1.165 ms.

Both LCD links matched 104 draws and 94 transmitted pictures on the pickup walk. The longest input gap was 708,206 clocks. All eight cancellation phases passed after moving the last request 20 ms later into the second pixel transfer. These checks cover simulated pins. The full game upload and physical panel were not retested for this change.

The unpaced DEMO1 placement trial compared two private links with identical code and heap bounds. Only two bytes in the stack location pointer differed. Both matched the first 256 native pictures and each other's TP1 work at every fence. Moving the 16 KiB stack from DDR to scratch cut the 255 intervals from 249,896,080 to 237,868,393 simulated clocks (4.81%). The links retired 87,167,380 and 87,172,543 instructions respectively. Neither missed a 35 Hz deadline at a nominal 65 MHz. These are opening intervals only.

Separate interpreter probes filled the stack before task start and scanned it at teardown. TLS and arguments took 48 bytes. The scan skipped and separately checked the next 144 guard bytes. Two fill patterns agreed on the following high-water marks.

| Workload | Bytes used out of 16,336 |
|---|---:|
| Walk, New Game, menus, startup and play cancellation | 2,084 |
| Largest of five injected errors | 2,116 |
| DEMO1 through tic 5,026 | 2,312 |

A 1 KiB local array increased the walk, menu and restart readings by 1,040 bytes. The interrupt stack used 272 of 8,192 bytes throughout. These observations establish no upper bound. The menu probe entered Options, Load and Save, then cancelled name entry. It exercised no persistent storage.

### Headless DEMO1 throughput

The [unpaced test link](../../firmware/nuttx/README.md#measure-demo1-in-simulation) uses the game objects from `771e3b4`. It changes the launch arguments and Doom clock. The 4,764,532-byte binary has SHA-256 `039df10b082753cd03f8b797706b0c48c80fb3a95f62410dd1476911e3694920`. The [bare TP1 guest and native stream](../../firmware/examples/doomgeneric/demo1-pins.json) kept their pins.

**NuttX took 1.54% more clocks over the full demo.** Both cached RTL runs matched all 5,026 native frame digests. TP1 command, pixel and write counts agreed at every fence. The 5,025 intervals run between returns from `tp_fence` in `DG_DrawFrame`, excluding startup and the first draw. Times assume a 65 MHz CPU and 25 MHz TP1.

| Full DEMO1 | Clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms | Late at 35 Hz |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare TP1 | 5,448,799,803 | 2,089,883,098 | 2.607 | 59.94 | 16.682 | 24.403 | 27.561 | 33.172 | 26 |
| NuttX | 5,532,504,994 | 2,126,511,273 | 2.602 | 59.04 | 16.938 | 24.789 | 27.822 | 33.329 | 32 |

Frame 4054 was slowest in both runs. All 26 late frames stayed late. Frames 2601, 2603, 2604, 4109, 4253 and 4257 crossed the deadline on NuttX. The bare UART markers followed the fences by 3,855 clocks throughout, with 431 more retired instructions across the measured interval.

The timer generated 8,512 interrupts between fences. Four delays exceeded the 62,400 clocks of receive headroom. The longest, 87,284 clocks at frame 444, followed a TP1 STATUS load in `arty_sprite_column`. An empty UART FIFO fills in 83,200 clocks at full rate, so sustained input could lose bytes. This run sent no serial input during play. The longest gap between button samples was 11.35 ms.

The original host checker rejected the draw sequence after simulation. The [corrected checker](../../tests/firmware/check_nuttx_demo1.py) at `bbee921` verified the saved recording, including exit status zero, an empty kernel log and return to NSH. The guest and simulator stayed unchanged.

#### Opening experiments

These shorter runs compare the first 256 native pictures and 255 timed intervals. TP1 work matched at each fence.

| Opening comparison | Stack | Copy and fill | Clocks | Retired | Mean ms | Worst ms | Late frames |
|---|---|---|---:|---:|---:|---:|---|
| Bare TP1 | Scratch | Bare | 235,021,106 | 85,733,626 | 14.179 | 25.704 | None |
| Bare, relocated stack | DDR | Bare | 246,958,333 | 85,720,666 | 14.899 | 27.075 | None |
| Bare, replaced routines | DDR | NuttX small | 276,264,693 | 106,482,862 | 16.668 | 31.413 | 133, 250 |
| Initial NuttX | DDR | NuttX small | 276,060,283 | 106,483,281 | 16.655 | 31.230 | 133 |
| Initial NuttX, code shifted 64 bytes | DDR | NuttX small | 276,074,285 | 106,483,563 | 16.656 | 31.221 | 133 |
| NuttX at `771e3b4` | Scratch | NuttX fast | 237,844,483 | 87,168,205 | 14.350 | 25.706 | None |

The middle four rows are experimental links from before the library and stack changes. The first relocation changed the stack pointer and heap limit. Padding held the remaining bare code in place when replacing the copy routines. One shift tests sensitivity to placement. The final opening took 1.20% more clocks than bare TP1. This includes code layout, compiler flags, timer service and different marker traffic.

### Game task lifetime

The [test task](../../tests/firmware/nuttx_nsh-game.c) uses the registered `doom` entry with a small payload. Adding the scratch stack hook and fault injections grew the fixture from 133,136 bytes at `a400fed` to 134,736 bytes, changing its upload time and execution path. Its SHA-256 is `b09f90a421034ef41a5f63671a7f6ef643795f78f88cbca99906d0866640bd32`. Each simulation starts at a fresh boot. Cached RTL includes the normal ROM upload.

| Target | Interpreter steps | Cached RTL clocks |
|---|---:|---:|
| `check-nuttx-nsh-game` | 17,556,119 | 194,821,900 |
| `check-nuttx-nsh-game-error` | 17,556,097 | 194,820,766 |
| `check-nuttx-nsh-game-return` | 17,569,783 | 194,833,413 |
| `check-nuttx-nsh-game-startup` | 2,545,583 | 179,752,745 |
| `check-nuttx-nsh-game-playing` | 10,996,490 | 188,204,195 |
| `check-nuttx-nsh-game-retry` | 17,141,773 | 194,803,944 |
| `check-nuttx-nsh-game-missing` | 537,388 | 177,734,167 |
| `check-nuttx-nsh-game-guard` | 17,176,437 | 194,199,555 |
| `check-nuttx-nsh-game-guard-high` | 17,176,508 | 194,199,841 |
| `check-nuttx-nsh-game-deep` | 309,007 | 177,321,798 |

The shell rejected `doom x` with status 1. A forced allocation failure on the next launch left the stack free for a successful retry. Without the stack address the task refused to run. Corrupting either end of the guard produced status 1 and a RAM log entry. A store one word below scratch stopped both simulations at the same trap report, cause 7, address `0x0ffffffc`, PC `0x20000090`.

The owner released the session once on successful return, failed return, explicit exit and both signal paths. The shell refused a concurrent launch and every subsequent launch with status 1. Both `ls /` and `dmesg` still worked. Only the failed-return case rejected an interpreter build that ignored the game's return value. The active-session test rejected three separate builds that omitted release, let the refused caller release the session or released twice. These checks cover task ownership. They do not exercise the LCD.

### TBT Home and relaunch

On 2026-12-28 the [TBT guest](../../firmware/nuttx/README.md#tbt-console) `039c4db3bab8` ran on the TFT simulator at `cc92b4f` with DDR preloaded. Four E1M1 sessions ran 50 tics each. After each session the system heap had 1,174,136 bytes free in one block. The [pin test](../../tests/firmware/check_tbt_home.py) also quit from Home, issued `doom quit` and killed a paused game in separate boots. Each relaunched with the reference opening and the same free memory.

The first restored panel frame matched the last game frame before Home (TFT digest 2,450,351,451). It completed before the next tic. The first five intervals were 1,856,856 to 1,857,249 CPU clocks at 65 MHz. In the [viewer test](../../tests/firmware/check_tbt_rejoin.py) a second viewer left abruptly while waiting at Home. The original viewer rejoined after resume and again after relaunch. Removing both pending-viewer checks in a test build caused a timeout. See [viewer recovery](arty-stream.md#tbt-viewer-recovery-2026-12-28-utc) for the stock result.

Over 35 paced E1M1 updates, entry to `console_advance` through entry to `DG_DrawFrame` took 38,534,707 clocks in total, against 38,665,015 for stock `2b60df334a79` (0.34% less in this sample). The last 35 TFT digests matched. The pause path reserves 768 bytes for the palette and allocates 64,000 bytes for a snapshot only at Home. With two visits to Home and a relaunch, instrumented guest `7c4d382f2366` used 2,832 of 16,336 usable game stack bytes and 2,848 of 8,128 launcher bytes. These are observed high-water marks.

The [native game test](../../tests/firmware/tbt_host/play.c) used a virtual clock for 1, 3 and 70 second pauses. A further 1,000 pauses kept the world still, checked state and picture digests and released the single test allocation each time. Separately, RTL stress guest `24640c0fc406` reaped 1,000 short-lived children without running the engine.

### DOOM OS launcher

On 2026-12-29 the [UAC launcher](../../firmware/nuttx/README.md#tbt-console) at `ea1f2ab` reached Home in the TFT simulator. The [standalone slot](../../tests/firmware/check_tbt_cold.py) `d397336e624f` contained cold guest `97ffd1ef88ad`. With both Ethernet clocks stopped, the first splash frame completed at CPU clock 77,642,224 (1.19 s at 65 MHz) and Home at 460,669,095 (7.09 s). These times start at simulator reset and exclude FPGA configuration. The first and last Hangar frames were 410 ms apart. The [physical panel and SPI readback](arty.md#uac-phobos-standalone-boot) were verified on an earlier revision.

The preloaded guest `e6e21ba765bf` launched from BTN0, paused, resumed and quit to Home. The [pause test](../../tests/firmware/check_tbt_home.py) read TFT digest `2450351451` both before the pause and after restoring the picture and palette. After relaunch, it matched the original E1M1 opening. The [stress image](../../tests/firmware/tbt_stress.c) `4c36d287a9a9` exercised 1,000 task exits with a simulated game. It checked task teardown and heap reuse separately from rendering.

The [preview check](../../tests/firmware/check_tbt.py) matched the same indexed pixels and palettes before and after sharing the drawing code. At `ea1f2ab` the simulator matched Home for UAC, Foundry and Classic. The [UAC reference](../../tests/firmware/tbt_uac.txt) lists expected TFT digests by frame name.

#### Console drivers

On 2026-12-29 the [device test](../../tests/firmware/check_tbt_devices.py) listed all four [console devices](../../firmware/nuttx/README.md#console-devices) in NSH on guest `3980a9a3b3a8` with SW2 high. Stress guest `a1370a892b2b` checked the file operations on both simulated SoCs. An occupied meter path left the original device and the shell available and unwound the new registrations.

The [pace test](../../tests/firmware/check_tbt_pace.py) replayed the E1M1 opening from preloaded DDR with no viewer. Work is the sum of CPU clocks from `console_advance` entry to the display bridge accepting PRESENT on updates 2 through 36. This includes frame accounting and excludes the wait for the next tic.

| Simulated TFT | Work at `c9af423` (`e6e21ba765bf`) | Work with drivers (`3980a9a3b3a8`) | Elapsed clocks for 35 tics with drivers |
|---|---:|---:|---:|
| Streaming | 38,742,584 | 38,700,866 | 64,999,945 |
| Meter fixture, Ethernet clocks stopped | 38,762,672 | 38,721,353 | 65,000,097 |

All 35 TFT digests matched in each replay. Both kept the 35 Hz cadence at 65 MHz. The meter fixture supplies synthetic XADC samples. These comparisons cover this simulated opening only.

#### Earlier Foundry run

On 2026-12-28 the Foundry launcher at `a02f83e` (guest `29fbc404ce5f`) ran four 50-tic games with preloaded DDR. The [session check](../../tests/firmware/check_tbt_sessions.py) matched the Home picture after each game and the Hangar card on the button relaunch. Free heap returned to one block of 1,174,488 bytes each time. The pause test restored TFT digest 2,450,351,451 before the next tic.

The [cold test](../../tests/firmware/check_tbt_cold.py) ran slot `62f680cf5e93` with both Ethernet clocks stopped. At 65 MHz the first splash completed at CPU clock 82,778,615 (1.27 s) and Home at 492,752,208 (7.58 s). These times start in the simulator and exclude FPGA configuration. SW3 entered recovery without reading flash. A changed IWAD word failed readback with SW2 high. A missing data header produced the recovery screen.

### Headless E1M1

The [game image](../../firmware/nuttx/README.md#game-task) includes the IWAD. Checking TP1 at exit and reporting release failures added 140 bytes (4,764,020 bytes, SHA-256 `a486db3955962bd45edec58022b11a42d8034f8bb0b51b8d16a69d74d42b42d4`). The last five cases link the same objects with [error triggers](../../tests/firmware/nuttx_doom-error.c). The new fault cases and exit path added 788 bytes to that link (4,765,100 bytes, `bf2acf3fc3fdcaa04c89d75c3e35589b5d10d681d643d382a2bec7ee5325de54`). Relinking and draining changed cached timings. Interpreter step counts for the original five sessions stayed the same.

Each `check-nuttx-doom` case boots twice on the interpreter, once per watchpoint. Counts below are per boot. `check-nuttx-doom-rtl` preloads DDR and jumps into each corresponding image on the cached headless SoC. All eight sessions produced identical terminal output across models.

| Exit | Interpreter steps | Cached RTL clocks | UART bytes |
|---|---:|---:|---:|
| Menu Quit | 221,598,614 | 243,715,559 | 1,544 |
| Killed during startup | 30,498,614 | 58,465,719 | 1,530 |
| Killed during play | 37,648,616 | 65,616,288 | 1,553 |
| Error before engine initialization | 8,400,134 | 9,077,164 | 274 |
| Error after the first command | 38,298,614 | 66,274,015 | 1,543 |
| Silent exit with spans queued | 38,298,614 | 66,924,148 | 1,517 |
| TP1 status stuck busy | 10,350,132 | 11,027,236 | 245 |
| TP1 status reports an error | 8,400,132 | 9,077,236 | 245 |

An invalid argument left the launch available. Each exit released the session once. The shell refused a second launch and ran `ls /` and `dmesg`. The error cases required a key confirmed before launch. The first command retained held movement.

The silent exit queued twelve full-width spans. TP1 completed 568 more writes during the 7,585 cached clocks from drain entry to serial cleanup. The simulator checked that setup and pixels were idle at `_exit`. Ignoring busy passed on the interpreter but failed that check on cached RTL.

The last two cases substitute a fixed status word and return success from the task. Cleanup changed both results to failure. A stuck busy bit took 1,857,296 clocks to reach serial cleanup. Halving the timeout failed the clock check. Both faults still allowed shell commands and refused another launch.

Two interpreter variants failed the startup kill despite identical terminal output. Removing the startup yield let play begin before termination. Stopping sampling only when `playing` was set left the timer hook reading pins.

The active kill on cached RTL detected a missing final input flush. The standard Quit session never missed a command deadline. The active error delays `I_StartFrame` by 1/32 second. On cached RTL the game yielded once after the first deadline and advanced without sleeping. Returning immediately when late preserved the UART bytes but failed the scheduling check.

The shell now sleeps for 50 ms after Quit as it does after termination by signal. Both models showed zero pin reads after release. Cached RTL recorded nine subsequent scheduler ticks during the timeout test and six in every other case. Before the guard, every such tick after either signal still read the pins.

All 64,000 indices in the interpreter's final graphics snapshot matched the [native walk](../../tests/software/doom_levels.c) at tic 49, just before confirming Quit. Removing the loop's `D_Display` call preserved the terminal output and step count but failed the picture check. Omitting the final confirmation prevented the shell from returning within 250 million steps.

On cached RTL, startup took more clocks, so the same timed script reached Menu at tic 29. The native reference used 28 idle tics, then three each for Menu, release, Forward, release, Fire and release. Confirmation at tic 47 exited before the next draw. The opening picture and all 46 subsequent frame digests matched (20 distinct). Delaying the inputs by one tic changed eight digests, starting at tic 29.

The RTL Quit session made 1,135,653 TP1 writes. The delay from `I_WaitVBL` to `I_Quit` spanned 97,753,537 clocks and 151 scheduler ticks. These sessions exclude ROM upload time and do not measure frame rate or LCD output.

### Live movement

The [walk](../../tests/firmware/check_nuttx_walk.py) ran on the same headless game and a test link with SHA-256 `e06d58b38ff8ae19461a64ac3f4f8b6158f80622fd0c836d789eebddb3ee11d1`. The test link buffers player state and reports it at Quit. Adding three counters grew it by 40 bytes to 4,765,608 bytes and lengthened the UART report. The original game and error image hashes above stayed unchanged.

| Simulation | First forward tic | Matching native states | Matching native picture digests | Distinct digests |
|---|---:|---:|---:|---:|
| Interpreter, test link | 33 | 113/113 | — | — |
| Cached RTL, test link | 29 | 110/110 | 110/110 | 67 |
| Cached RTL, game | 29 | — | 110/110 | 67 |

The UART trigger reached different game tics, so each reference used the confirmed pin reads from that run. A 21 ms Left press registered once. Two shorter Map pulses in one tic produced no command. Forward cleared on release under both Pause and Menu. A press during Pause took effect on resume. The player turned and fired, spending two rounds. Both cached runs made 3,291,301 TP1 writes.

### New Game

The [restart script](../../tests/firmware/nuttx_restart.py) moved, turned and fired before each of two loads. Both restored the starting position, ammunition and random index. Holding Fire through skill selection did not shoot. Releasing and pressing it again spent one round.

The interpreter matched all 121 native states in each of two runs. Debouncing the Right release finished just before the second input reset in one run and just after it in the other. Both stopped turning on the following tic. On cached RTL both links matched all 116 native pictures (64 distinct) and made 2,826,133 TP1 writes each. The test link also matched all 116 states.

Only cached RTL spent enough time inside the first load to sample a full Use press and release twice each. The next command ignored that tap. Keeping the old queue depth still produced matching pictures but reported one input loss and one discarded event. Normal runs reported zero losses, discarded events and dropped tics.

### LCD pickup

In [cached RTL simulation](../../firmware/nuttx/README.md#game-task), `check-nuttx-doom-lcd-rtl` preloaded DDR and drove the same E1M1 inputs on three links. The LCD game SHA-256 was `5aef38d7c9aa23b62b43e32aa4b604bdf09cc1644357f08b27352afd345893da` and its state-reporting link was `d9999e32bb6c1de039cee6ec10ef972044791e0964fc57d75e849b89080303d6`. The headless link was the [walk build](#live-movement).

| Link | Native states | Indexed pictures | Decoded SPI pictures | Longest button gap in clocks |
|---|---:|---:|---:|---:|
| Headless test | 104/104 | 104/104 | — | 653,715 |
| LCD test | 104/104 | 104/104 | 94/94 | 681,380 |
| LCD game | — | 104/104 | 94/94 | 694,425 |

Both test links reported zero dropped tics and zero lost or discarded inputs. The panel displayed the opening picture, skipped tics 1–10 during startup and resumed with tic 11. Both palette changes overlapped the preceding transfer. Tics 60–65 showed the bonus colors and tic 66 restored the base palette. A control that uploaded only the initial palette failed exactly those six SPI digests while all indices matched. Panel visibility on hardware remains untested.

### LCD game through the ROM loader

`check-nuttx-doom-lcd-upload-rtl` sent the same 4,764,136-byte LCD game through the production ROM over simulated UART. From the last block acknowledgement through the verification marker, reading back 1,191,034 DDR words took 38,414,679 CPU clocks. The first guest byte entered the TX FIFO at timer count 6,249,678,987. The full test through the return to NSH took 6,598,549,968 CPU clocks. All 104 indexed pictures and 94 SPI pictures matched native Doom. The longest button sampling gap was 694,484 clocks.

At `e522a51` the simulator timed out after 2,000,000 clocks even on a timer image padded to 256 KiB. Allowing 64 additional clocks per word for this marker let the same image boot after a 2,113,799-clock readback. A test ROM stalled immediately before the marker still timed out at the expected 6,194,304-clock limit.

Moving the TP1 fence after PRESENT preserved all 94 displayed pictures on this route. The checker also requires a fence inside each draw before the snapshot. It rejected that control on the opening picture.

### LCD cancellation

In cached RTL simulation, [NSH cancelled the game](../../tests/firmware/check_nuttx_lcd_kill.py) with the LCD in reset, recovering from reset, leaving sleep, clearing, sending the first or a later picture, and idle. These seven runs used the [LCD game above](#lcd-pickup). An eighth used a test link with SHA-256 `b06f25b3bfcdca0c546fb1255d7bb3ea15d2e9eef075e805a5be689ef1ddcc3f`. It yielded after staging 256 colors, before the first draw. The panel stayed in reset with its backlight off.

From entry to `cmd_kill`, serial cleanup began within 27,905 clocks. The prompt after `echo $?` arrived within 126,501 clocks. No input sampling gap exceeded 651,171 clocks. The six snapshots in flight at cancellation each finished once with the correct native picture. The longest took another 20,248,708 clocks after cleanup began. No new transfer started during the following 320 ms of observation.

### Child assertion recovery

`check-nuttx-nsh-assert` used the [diagnostic guest](../../tests/firmware/nuttx_nsh-assert.c) with SHA-256 `5e042c6129f38746909c1a08c5e78605fc6b3916326d47ba209ffad4737728ec`. Both models returned the same 968 bytes in 1,057,650 interpreter steps and 164,439,822 cached RTL clocks including upload. The child printed all 32 registers and exited with status 1. Two reads of the RAM log around a successful `echo` identified the same assertion, source line and child entry point.

### Shell stack use

`check-nuttx-nsh-stack` used the instrumented guest with SHA-256 `188be72c6922739066f348b993173d195ee348093ce9ae784b598626204143cf`. Both stacks had 8,128 usable bytes from 8,192 allocated. The [fixture](../../tests/firmware/nuttx_nsh-stack.c) scanned for the deepest changed word when the child exited and when the parent ran the reporting command. These are observations for `help -v` in this session. Untouched reservations and writes matching the fill word can escape the scan.

| Model | Shell bytes | Child bytes | Session including both help commands |
|---|---:|---:|---:|
| Interpreter | 1,232 | 1,232 | 1,476,708 steps |
| Cached RTL | 1,136 | 1,136 | 159,407,566 clocks including upload |

In the earlier probes recorded at `f0256df`, both interpreter tasks reached their deepest word during a context switch while waiting for space in the UART transmit ring. Cached RTL ran both commands without calling `nxsem_wait` from `uart_putxmitchar`. A second interpreter run with a different fill word gave the same depths. Adding a live 1 KiB array to the child increased its measured depth by 1,040 bytes and left the parent's depth unchanged.

## Semaphore handoff

Rebuild with `cmake --build --preset default --target check-nuttx-boot-handoff`. Guest SHA-256 `2d92c734febd8742360034f9f94513b7cd974956a219f4235fb5c513f443a547`.

The test requires fewer than 1,000 switch clocks with warm caches or either cache displaced alone. **Displacing both missed the goal on every sample.** The table shows minimum / median / maximum across 32 handoffs per row, excluding one timer interruption in the instruction row. The display and TP1 were idle and no other workload used DDR.

| Cache displaced before posting | Switch | Post to first retirement | Post to caller | DDR reads during switch |
|---|---:|---:|---:|---:|
| Neither | 557 / 557 / 557 | 1,178 / 1,178 / 1,179 | 1,308 / 1,308 / 1,309 | 0 |
| Data | 677 / 677 / 678 | 1,499 / 1,499 / 1,501 | 1,649 / 1,649 / 1,651 | 24 |
| Instructions | 895 / 897 / 900 | 2,000 / 2,005 / 2,008 | 2,301 / 2,306 / 2,312 | 84 |
| Both | 1,018 / 1,018 / 1,021 | 2,323 / 2,325.5 / 2,330 | 2,644 / 2,646.5 / 2,652 | 108 |

The [guest](../../tests/firmware/nuttx_boot-handoff.c) primes four handoffs to a higher-priority waiter. Before each measured post it optionally reads one word per 64-byte line over 32 KiB, runs a [jump per line](../../tests/firmware/nuttx_displace.S) over 64 KiB, or does both in that order. The path through `sem_post` can refill lines before the switch. Each DDR read transfers 16 bytes.

The [observer](../guides/simulate.md#cached-console) times the switch from issue of the trapping `rd32_switch` word to retirement of the waiter's first resumed instruction. Both post intervals start at issue of the first `sem_post` instruction. The second ends at the caller's marker immediately after `sem_wait`. The [checker](../../tests/firmware/nuttx_timing.py) retains interrupted samples in `handoffs.csv` but excludes them from the uninterrupted statistics.

## Periodic tick

Rebuild with `cmake --build --preset default --target check-nuttx-boot-idle`. Guest SHA-256 `d8cd26e3474aa084a6f8bc8ad8a748e895d388246e58244206b4bb3f7016cbb3`.

| Foreground | Ticks | Masked clocks | Enabled clocks | Extra clocks per tick | CPU share | Latency min / median / max |
|---|---:|---:|---:|---:|---:|---:|
| Small loop | 10 | 6,600,013 | 6,609,436 | 942.3 | 0.145% | 386 / 386 / 400 |
| Repeated cache sweeps | 18 | 11,679,856 | 11,730,653 | 2,822.1 | 0.434% | 788 / 788 / 796 |

The [guest](../../tests/firmware/nuttx_boot-idle.c) runs the same work twice after warming each path. Only the second run delivers timer interrupts. The difference includes refills after return. The [check](../../tests/firmware/nuttx_latency.py) subtracts handler retirements to verify equal foreground work and requires tick cost below 1% of the 650,000-clock period. Latency runs from the programmed deadline to the first accepted COUNT read in the handler.

## Button sampling

`check-nuttx-boot-controls` runs the [same pin script](../../tests/firmware/nuttx_controls.pins) on both simulators. The [guest](../../tests/firmware/nuttx_controls.c) starts with bit 8 held, masks interrupts for four scheduler periods and changes to bits 0 and 2. The four catch-up reads spanned 1,116 clocks in the interpreter and 2,373 in cached RTL. Both spans were below the 325,000-count confirmation threshold. The next periodic sample confirmed the pair together. Both releases arrived together too. A final press of bit 7 left one change queued. Flushing returned the held bit at the current time and left the queue empty. Neither run lost a change.

The shared sampling guard added 16 bytes to the controls guest. The 89,160-byte image (`74226b5e1a744109f14399e7cf37e6d4471fb4cf489a34d84fc71b70c3cc2cd7`) took 13,727,532 interpreter steps from DDR and 130,779,932 cached CPU clocks including ROM upload. These runs measure a test hook that records each sample and the resulting queue depth. Physical switch bounce and sampling gaps during play remain unmeasured.

## Live input reference

An interpreter probe built from `9cd9b44` ran NuttX 13.1.1 and the TP1 renderer with scripted input pins. Its guest SHA-256 was `bb760e9fb5c0d80a2d0b5026da97e1d37417fb9f393ebdb39fddc7b684bdaaa2`. The [native walk](../guides/simulate.md#doom) reproduces the opening frame and 600 live commands from seed 3. The [test](../../tests/software/check_doom_walk.py) pins the state and picture streams separately. It runs on the host. The probe used a local test image and measured no board performance.

All 601 states agreed before the renderer fixes. Seven pictures differed. The [composite patch](../../firmware/examples/doomgeneric/patches/demo1-composite.patch) zeroes the overhang after a short final column, fixing six pictures starting at tic 118. The [sprite patch](../../firmware/examples/doomgeneric/patches/demo1-sprites.patch) changes tic 170. It deliberately clamps a negative first sample to zero instead of wrapping to 127 as in original Doom, even when byte 127 is inside the lump. With both fixes all 601 pictures agree. The separate DEMO1 reference and guest pins are unchanged.

## Tick latency under load

Rebuild with `cmake --build --preset default --target check-nuttx-boot-load`. Guest SHA-256 `486f04a791cee7dd2761d542a3ce112ff1be30b40a2f5445a51462d564bd61e0`.

| Foreground | Ticks | Latency min / median / max | Instruction at worst deadline |
|---|---:|---:|---|
| Read one word per line over 16 KiB | 12 | 465 / 465.5 / 468 | Add |
| Write and verify one word per line over 128 KiB | 12 | 465 / 471 / 489 | Store |
| DDR and TP1, wait every eight columns | 64 | 417 / 453.5 / 495 | Load |
| Negative control, wait after all 32 columns | 64 | 423 / 589 / 3,295 | STATUS read |

The [guest](../../tests/firmware/nuttx_boot-load.c) varies when it starts 32 full-height columns relative to the next tick. Between submissions it writes and reads back five DDR words on separate lines. The checker verifies 1,600 pixel writes per eight-column batch. In the control the longest STATUS stall delayed trap entry by 2,833 clocks.

The idle and loaded tests allow up to 1,000 clocks to the first COUNT read. The control must delay trap entry by more than 1,000 clocks at STATUS. These sample maxima cover synthetic column traffic only. Walls, planes and LCD transfers remain unmeasured here.

## Tick latency during console interrupts

Run `check-nuttx-serial-deadline` on the NuttX 13.1.1 serial profile. The [guest](../../tests/firmware/nuttx_serial-deadline.c) masks one UART source to build a backlog, displaces both caches and releases the source at 32 offsets before the real tick. An interrupt wakes a blocked reader or writer. The [checker](../../tests/firmware/nuttx_serial_deadline.py) counts RX reads and TX writes together in each trap. The limit for this serial workload is 1% of the tick period, or 6,500 simulated CPU clocks from deadline to first COUNT high read.

| Driver | Worst RX | RX misses | Worst TX | TX misses |
|---|---:|---:|---:|---:|
| Unbounded at `5624be7` | 13,131 | 26 | 7,470 | 4 |
| Up to 32 bytes at `c616269`, check the timer every four | 5,327 | 0 | 4,711 | 0 |
| Same bound with unsigned `char` | 5,338 | 0 | 4,673 | 0 |

The unsigned build has guest SHA-256 `37dafc64fda45392b3c07805fe4f38bf5cce0c76b71aaaa153aa83b3979c05f8`. All three runs used a receive trigger of 16. These samples cover queued I/O. Synchronous writes inside callbacks can extend the masked interval.

## Serial throughput

`check-nuttx-serial-load` ran the driver at `c616269` with guest SHA-256 `91e25e2453025a0de77d6dcdf600dcaebee38246b5f535b3b54e3723dc9f0c66`. The interpreter and cached RTL delivered all 4,096 bytes in each active direction without errors. The figures below are RTL simulation at 500,000 baud, 8N1.

| Workload | VMIN | TX line rate | TX bytes during RX | Spare CPU |
|---|---:|---:|---:|---:|
| Single write | — | 99.92% | — | 66.03% |
| Paste | 1 | — | — | 28.21% |
| Paste | 64 | — | — | 55.53% |
| Higher-priority reader and separate writer | 1 | 92.62% | 3,769 | 0.32% |
| Higher-priority reader and separate writer | 64 | 99.78% | 4,032 | 25.08% |
| One task echoing each read | 1 | 99.85% | 4,060 | 0.39% |

TX rate uses the 4,095 intervals between payload stop bits. With separate tasks the paste starts after 64 TX bytes. Spare CPU compares progress of a low-priority loop with its tick-on calibration during RX, or during TX for the single write. **Continuous echo and the higher-priority reader at VMIN 1 leave almost no CPU for other work.** The worst tick latency was 3,307 clocks across 75 ticks.

In the earlier signed build, RX trigger 8 delivered every byte but paused TX for 5,261,051 clocks during the first duplex paste. Trigger 16 cut that gap to 21,321. Trigger 24 lost 11 of 6,000 bytes in the separate [LCD snapshot test](../../tests/firmware/arty_console_load.S). The console keeps 16.
