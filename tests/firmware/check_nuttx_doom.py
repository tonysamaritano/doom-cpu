"""Exercise menu Quit and signal termination of the real TP1 game from NSH."""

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


def playing_address(image, objdump):
    table = subprocess.check_output([objdump, "-t", image.with_suffix(".elf")], text=True)
    matches = re.findall(r"^([0-9a-f]+) l\s+O \.bss\s+00000001 playing$", table, re.M)
    require(len(matches) == 1, "Cannot locate the game's input flag")
    return matches[0]


def check_phase(trace, case):
    # Require the startup clear even for an early kill. An empty trace
    # cannot demonstrate that the task stopped before sampling started.
    writes = re.findall(r"^WATCH frame=.* width=(\d+) value=0x([0-9a-f]+)$", trace, re.M)
    stores = [(int(width), int(value, 16)) for width, value in writes]
    expected = [(4, 0)]
    if case != "startup":
        expected += [(1, 1), (1, 0)]
    require(stores == expected, f"Unexpected input lifetime during {case}: {stores}")


def menu_script(hz):
    # Allow one second for the initial draw after the status bar starts.
    # Hold each press and release for three Doom tics. Escape, Up (wrap
    # to Quit), select, confirm. Both actions use the Fire button.
    levels = [1 << 7, 0, 1 << 2, 0, 1, 0, 1, 0]
    edges = [f"{1 + hz + i * 3 * hz // 35} {mask}" for i, mask in enumerate(levels)]
    return "\n".join(["initial 0", "after " + READY.hex(), *edges]) + "\n"


def session(image, version, command, regs, playing, case):
    marker = terminal_marker(command)
    menu = case == "quit"
    output = image if menu else image.with_stem(f"{image.stem}-{case}")
    pins = output.with_suffix(".pins")
    pins.write_text(menu_script(regs["IRQ_TIMER_HZ"]) if menu else "initial 0\n")
    options = ["--pins", pins, "--watch", playing + ":1"]
    snapshot = output.with_suffix(".snapshot")
    if menu:
        options += ["--snapshot", snapshot]
    index = command.index("--stop-on-line")
    command[index:index] = options
    turns = []

    def send(line, *replies, wait=PROMPT):
        turns.append((wait, line + b"\r"))
        return wait + EOL.join([line, *replies]) + EOL

    before = greeting(version.encode())
    if menu:
        before += send(b"doom x", b"Usage: doom") + send(b"echo $?", b"1") + send(b"doom")
        after = READY + send(b"echo $?", b"0")
    else:
        before += send(b"doom &", b"doom [2:100]") + PROMPT
        if case == "playing":
            after = send(b"usleep 100000", wait=READY) + send(b"kill -9 2")
        else:
            after = send(b"kill -9 2", wait=READY)
        after += send(b"echo $?", b"0") + send(b"usleep 50000")
    after += send(b"doom", b"Reboot to run Doom again") + send(b"echo $?", b"1")
    after += send(b"ls /", b"/:", b" dev/") + send(b"dmesg") + send(b"echo " + marker, marker)

    log = output.with_suffix(".log")
    print(f"Checking {case} with interpreter trace in {log}", flush=True)
    with log.open("wb") as diagnostics:
        uart, _ = run_script(output, command, {}, script_text(turns), diagnostics=diagnostics)
    require(uart.startswith(before), f"Unexpected NSH launch during {case}")
    require(uart.endswith(after), f"Exit, refusal or shell recovery failed during {case}")
    startup = uart[len(before) : -len(after)]
    require(startup.count(b"zone memory:") == 1, "Expected one engine initialization")
    require(startup.count(b" adding doom1.wad" + EOL) == 1, "Expected one IWAD load")
    require(
        b"startskill 2  deathmatch: 0  startmap: 1  startepisode: 1" + EOL in startup,
        "Expected single-player E1M1",
    )
    if menu:
        check_picture(snapshot, regs)
    trace = log.read_text()
    check_phase(trace, case)
    print(f"Verified E1M1 {case} and NSH recovery in {trace.splitlines()[-1]}")


if __name__ == "__main__":
    version, objdump, path, wad, *command = sys.argv[1:]
    image = Path(path)
    regs = registers(image)
    check_game(image, objdump, Path(wad), regs)
    playing = playing_address(image, objdump)
    for case in ("quit", "startup", "playing"):
        session(image, version, command.copy(), regs, playing, case)
