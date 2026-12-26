"""Check menu Quit, signals and engine errors in the TP1 game from NSH."""

from hashlib import sha256
from pathlib import Path
import re
from struct import Struct
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_nsh import EOL, PROMPT, greeting, terminal_marker
from check_nuttx_serial import registers, run_script, script_text


READY = b"ST_Init: Init status bar." + EOL
QUIT_LEVELS = (1 << 7, 0, 1 << 2, 0, 1, 0, 1, 0)
HOLD_TICS = 3
FAULT_PINS = {"early-error": 128, "error": 4, "queued": 2, "timeout": 1, "tp1-error": 256}
NO_ENGINE = ("early-error", "timeout", "tp1-error")
# Last native frame before confirming Quit. The 49 masks for doom-level-test
# --walk are 32 idle, 2 Menu, 4 idle, 2 Forward, 3 idle, 4 Fire, 2 idle.
QUIT_PICTURE = "2c61637b7e610e8791239371added5d3bb122b015c0be873a7468fea59961c4e"


def check_picture(snapshot, regs):
    # RDSNAP1 stores PC and 32 registers before the SRAM window.
    header = Struct("<8s132xII")
    data = snapshot.read_bytes()
    require(len(data) == header.size + regs["GRAPHICS_SIZE"], "Wrong graphics snapshot size")
    require(
        header.unpack_from(data) == (b"RDSNAP1\0", regs["GRAPHICS_BASE"], regs["GRAPHICS_SIZE"]),
        "Expected a snapshot of graphics SRAM",
    )
    frame = data[header.size : header.size + 320 * 200]
    digest = sha256(frame).hexdigest()
    require(digest == QUIT_PICTURE, f"Wrong Quit picture {digest}")


def check_game(image, objdump, wad, regs):
    base = regs["ROM0_BASE"]
    symbols = check_image(objdump, image, base, regs["ROM0_SIZE"])
    require(symbols["doom_framebuffer"] == regs["GRAPHICS_BASE"], "Wrong framebuffer address")
    start = symbols["__doom_wad_start"] - base
    end = symbols["__doom_wad_end"] - base
    data = image.read_bytes()
    require(0 < start < end <= len(data) and data[start:end] == wad.read_bytes(), "Wrong IWAD")
    for name in ("doom_run", "doom_release", "board_timerhook", "tp_fence", "I_Quit"):
        require(name in symbols, f"Missing game symbol {name}")
    require("system" not in symbols, "Desktop error dialogs must not invoke a shell")


def flag_address(image, objdump, name):
    table = subprocess.check_output([objdump, "-t", image.with_suffix(".elf")], text=True)
    matches = re.findall(rf"^([0-9a-f]+) l\s+O \.bss\s+00000001 {name}$", table, re.M)
    require(len(matches) == 1, f"Cannot locate {name}")
    return matches[0]


def flag_writes(trace, expected, name, case):
    # Require the startup clear even for an early kill. An empty trace
    # cannot demonstrate that the task stopped before sampling started.
    writes = re.findall(
        r"^WATCH frame=\d+ step=(\d+) .* width=(\d+) value=0x([0-9a-f]+)$", trace, re.M
    )
    stores = [(int(width), int(value, 16)) for _, width, value in writes]
    require(stores == expected, f"Unexpected {name} during {case}: {stores}")
    return [int(step) for step, _, _ in writes]


def check_sampling(trace, case, hz, play):
    _, stop = flag_writes(trace, [(4, 0), (1, 1)], "sampling stop", case)
    reads = [int(t) for t in re.findall(r"^pins read (\d+)", trace, re.M)]
    require(reads and reads[-1] < stop, f"Unexpected pin sampling during {case}")
    if play:
        start, finish = play
        require(start < reads[-1] < stop < finish, f"Wrong sampling order during {case}")
    # The shell sleeps for 50 ms. Leave time for four more 100 Hz ticks.
    end = int(trace.splitlines()[-1].split()[0])
    require(end - stop >= 4 * hz // 100, f"Short post-release trace during {case}")


def level_edges(hz, rtl, levels):
    # The faster libc changes the delay from READY to play. Preserve the
    # original command tics on each model, away from their cutoffs.
    start_ms = 950 if rtl else 960
    start = 1 + start_ms * hz // 1000
    for i, mask in enumerate(levels):
        if not i or mask != levels[i - 1]:
            yield start + i * HOLD_TICS * hz // 35, mask


def menu_script(hz, *, rtl):
    # Escape, Up (wrap to Quit), select, confirm. Both actions use Fire.
    edges = [f"{t} {mask}" for t, mask in level_edges(hz, rtl, QUIT_LEVELS)]
    return "\n".join(["initial 0", "after " + READY.hex(), *edges]) + "\n"


def confirmed_inputs(reads, hz):
    held = 0
    for (first, before), (now, mask) in zip(reads, reads[1:]):
        if mask == before and mask != held:
            require(now - first >= hz // 200, "Closely spaced timer callbacks")
            yield now, mask
            held = mask


def check_cutoff(margin, hz, label):
    report = f"{label} cutoff margin {margin * 1000 / (35 * hz):.3f} ms"
    require(margin * 1000 >= 2 * 35 * hz, report + " below 2 ms")
    print(report)


def input_tics(changes, epoch, hz, label):
    # Reads precede their hardware timestamps by several instructions.
    cutoffs = [divmod((t - epoch) * 35, hz) for t, _ in changes]
    check_cutoff(min(min(p, hz - p) for _, p in cutoffs), hz, label)
    return [tic for tic, _ in cutoffs]


def check_quit_phase(trace, epoch, hz, first):
    reads = [
        (int(t), int(m)) for t, m in re.findall(r"^pins read \d+ (\d+) (\d+)", trace, re.MULTILINE)
    ]
    changes = list(confirmed_inputs(reads, hz))
    require(tuple(m for _, m in changes) == QUIT_LEVELS, "Wrong confirmed Quit levels")
    expected = [first + i * HOLD_TICS for i in range(len(QUIT_LEVELS))]
    require(input_tics(changes, epoch, hz, "Quit") == expected, "Wrong Quit confirmation tics")


def sessions(path, errors):
    for image, cases in (
        (Path(path), ("quit", "startup", "playing")),
        (Path(errors), tuple(FAULT_PINS)),
    ):
        yield image, cases


def artifacts(image, case):
    return image if case == "quit" else image.with_stem(f"{image.stem}-{case}")


def session(image, version, command, regs, playing, stopped, case):
    marker = terminal_marker(command)
    menu = case == "quit"
    early = case in NO_ENGINE
    output = artifacts(image, case)
    pins = output.with_suffix(".pins")
    held = FAULT_PINS.get(case, 0)
    pins.write_text(menu_script(regs["IRQ_TIMER_HZ"], rtl=False) if menu else f"initial {held}\n")
    options = ["--pins", pins]
    snapshot = output.with_suffix(".snapshot")
    turns = []

    def send(line, *replies, wait=PROMPT):
        turns.append((wait, line + b"\r"))
        return wait + EOL.join([line, *replies]) + EOL

    before = greeting(version.encode())
    if menu:
        before += send(b"doom x", b"Usage: doom") + send(b"echo $?", b"1") + send(b"doom")
        after = READY + send(b"echo $?", b"0")
    elif held:
        before += send(b"usleep 50000") + send(b"doom")
        if case in ("early-error", "error"):
            phase = b"startup" if early else b"play"
            after = b"Test error during " + phase + EOL * 2
        else:
            after = b"" if early else READY
        after += send(b"echo $?", b"1")
    else:
        before += send(b"doom &", b"doom [2:100]") + PROMPT
        if case == "playing":
            after = send(b"usleep 100000", wait=READY) + send(b"kill -9 2")
        else:
            after = send(b"kill -9 2", wait=READY)
        after += send(b"echo $?", b"0")
    after += send(b"usleep 50000")
    after += send(b"doom", b"Reboot to run Doom again") + send(b"echo $?", b"1")
    after += send(b"ls /", b"/:", b" dev/") + send(b"dmesg") + send(b"echo " + marker, marker)

    def watch(address, log, extra=()):
        args = [*command, image]
        index = args.index("--stop-on-line")
        args[index:index] = [*options, "--watch", address + ":1", *extra]
        print(f"Checking {case} with interpreter trace in {log}", flush=True)
        with log.open("wb") as diagnostics:
            uart, _ = run_script(output, args, {}, script_text(turns), diagnostics=diagnostics)
        return uart, log.read_text()

    uart, trace = watch(
        playing, output.with_suffix(".log"), ["--snapshot", snapshot] if menu else []
    )
    require(uart.startswith(before), f"Unexpected NSH launch during {case}")
    require(uart.endswith(after), f"Exit, refusal or shell recovery failed during {case}")
    startup = uart[len(before) : -len(after)]
    if early:
        require(not startup, f"Unexpected engine initialization during {case}")
    else:
        require(startup.count(b"zone memory:") == 1, "Expected one engine initialization")
        require(startup.count(b" adding doom1.wad" + EOL) == 1, "Expected one IWAD load")
        require(
            b"startskill 2  deathmatch: 0  startmap: 1  startepisode: 1" + EOL in startup,
            "Expected single-player E1M1",
        )
    expected = [(4, 0)]
    if not early and case != "startup":
        expected += [(1, 1), (1, 0)]
    _, *play = flag_writes(trace, expected, "input lifetime", case)
    if menu:
        check_quit_phase(trace, play[0], regs["IRQ_TIMER_HZ"], 31)
        check_picture(snapshot, regs)
    # One watchpoint per boot. Replay the identical script to observe the
    # producer independently of the engine's shorter input lifetime.
    replay, sampling = watch(stopped, output.with_suffix(".sampling.log"))
    require(
        uart == replay and trace.splitlines()[-1] == sampling.splitlines()[-1], "Replay diverged"
    )
    check_sampling(sampling, case, regs["IRQ_TIMER_HZ"], play)
    output.with_suffix(".uart").write_bytes(uart)
    print(f"Verified E1M1 {case} and NSH recovery in {trace.splitlines()[-1]}")


if __name__ == "__main__":
    version, objdump, path, wad, errors, *command = sys.argv[1:]
    for image, cases in sessions(path, errors):
        regs = registers(image)
        check_game(image, objdump, Path(wad), regs)
        playing = flag_address(image, objdump, "playing")
        stopped = flag_address(image, objdump, "sampling_stopped")
        for case in cases:
            session(image, version, command.copy(), regs, playing, stopped, case)
