"""Launch the real TP1 game from NSH and quit through the input pins."""

from hashlib import sha256
from pathlib import Path
from struct import Struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_nsh import EOL, PROMPT, greeting, terminal_marker
from check_nuttx_serial import dialog, registers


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


def quit_game(image, version, command, regs):
    marker = terminal_marker(command)
    hz = regs["IRQ_TIMER_HZ"]
    # Allow one second for the initial draw after the status bar starts.
    # Hold each press and release for three Doom tics. Escape, Up (wrap
    # to Quit), select, confirm. Both actions use the Fire button.
    levels = [1 << 7, 0, 1 << 2, 0, 1, 0, 1, 0]
    pins = image.with_suffix(".pins")
    edges = [f"{1 + hz + i * 3 * hz // 35} {mask}" for i, mask in enumerate(levels)]
    pins.write_text("\n".join(["initial 0", "after " + READY.hex(), *edges]) + "\n")
    index = command.index("--stop-on-line")
    snapshot = image.with_suffix(".snapshot")
    command[index:index] = ["--pins", pins, "--snapshot", snapshot]

    turns = []

    def send(line, *replies):
        turns.append((PROMPT, line + b"\r"))
        return PROMPT + EOL.join([line, *replies]) + EOL

    before = greeting(version.encode()) + send(b"doom x", b"Usage: doom")
    before += send(b"echo $?", b"1") + send(b"doom")
    after = READY + send(b"echo $?", b"0")
    after += send(b"doom", b"Reboot to run Doom again") + send(b"echo $?", b"1")
    after += send(b"ls /", b"/:", b" dev/") + send(b"dmesg") + send(b"echo " + marker, marker)

    def check(output):
        require(output.startswith(before), "Bad arguments consumed the only launch")
        require(output.endswith(after), "Quit, refusal or shell recovery failed")
        startup = output[len(before) : -len(after)]
        require(startup.count(b"zone memory:") == 1, "Expected one engine initialization")
        require(startup.count(b" adding doom1.wad" + EOL) == 1, "Expected one IWAD load")
        require(
            b"startskill 2  deathmatch: 0  startmap: 1  startepisode: 1" + EOL in startup,
            "Expected single-player E1M1",
        )

    dialog(image, command, {}, turns, check, queued=PROMPT)
    check_picture(snapshot, regs)
    print("Verified E1M1 startup, Quit picture and NSH recovery")


if __name__ == "__main__":
    version, objdump, path, wad, *command = sys.argv[1:]
    image = Path(path)
    regs = registers(image)
    check_game(image, objdump, Path(wad), regs)
    quit_game(image, version, command, regs)
