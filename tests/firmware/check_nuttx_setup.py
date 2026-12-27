"""Cancel a game on both sides of initialization and measure live RX during setup."""

from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_doom import artifacts, READY
from check_nuttx_doom_rtl import check_lifetime, check_serial, WATCH
from check_nuttx_nsh import EOL, PROMPT, greeting
from check_nuttx_serial import registers, run_script, script_text
from nuttx_serial_deadline import receive_gaps


def run(simulator, image, out, names, mode, text, marker, cycles):
    pins = out.with_suffix(".pins")
    pins.write_text(f"initial {mode}\n")
    args = [
        simulator,
        "--console",
        image,
        "--preload",
        "--pins",
        pins,
        "--stop-on-line",
        marker.decode() + "\r",
        "--cycles",
        str(cycles),
    ]
    trace = out.with_suffix(".log")
    with trace.open("wb") as diagnostics:
        uart, rows = run_script(out, args, names, text, diagnostics=diagnostics)
    out.with_suffix(".uart").write_bytes(uart)
    log = trace.read_text()
    require("DDR preloaded, upload skipped" in log, "Missing DDR preload")
    return uart, rows, log


def cancellation(simulator, image, out, symbols, version, regs, mode, phase):
    turns = [(PROMPT, b"usleep 50000\r"), (PROMPT, b"doom &\r")]
    expected = greeting(version) + PROMPT + b"usleep 50000" + EOL + PROMPT
    expected += b"doom &" + EOL + b"doom [2:100]" + EOL + PROMPT + phase + EOL
    skip = mode == 4
    marker = PROMPT + phase if skip else b"ShellBack"
    if not skip:
        turns.append((phase + EOL, b"kill -9 2\r"))
        expected += b"kill -9 2" + EOL
        for command, reply in [
            (b"echo $?", b"0"),
            (b"usleep 50000", b""),
            (b"doom", b"Reboot to run Doom again"),
            (b"echo $?", b"1"),
            (b"echo " + marker, marker),
        ]:
            turns.append((PROMPT, command + b"\r"))
            expected += PROMPT + command + EOL + (reply + EOL if reply else b"")

    setup = "__wrap_doom_prepare_memory"
    start = "__wrap_doom_run"
    names = {
        symbols[n]: n
        for n in (
            "doom_stack_start",
            "doom_stack_intact",
            setup,
            "doom_prepare_memory",
            start,
            "doom_run",
            "doom_release",
            "cmd_kill",
            "rd32_buttons_stop",
            "console_drain_tp1",
            "nxsched_process_timer",
            "rd32_serial_release",
        )
    }
    text = script_text(turns)
    uart, rows, log = run(simulator, image, out, names, mode, text, marker, 22000000)
    require(uart == expected, f"Wrong transcript for {phase!r}")
    check_serial(rows, regs, text, uart)
    calls = [(int(r["count"]), names[int(r["pc"])]) for r in rows if r["event"] == "retire"]
    observed = [n for _, n in calls if n not in ("nxsched_process_timer", "rd32_serial_release")]
    sequence = ["doom_stack_start", setup]
    if mode in (2, 3):
        sequence.append("doom_prepare_memory")
    if mode in (3, 4):
        sequence.append(start)
    if not skip:
        sequence.append("cmd_kill")
        if mode == 3:
            sequence.append("doom_release")
        sequence.append("rd32_buttons_stop")
        if mode == 3:
            sequence.append("console_drain_tp1")
        sequence.append("doom_stack_intact")
    require(observed == sequence, f"{phase!r}: unexpected calls {observed}")
    if not skip:
        stop = next(t for t, n in calls if n == "rd32_buttons_stop")
        samples = [int(t) for t in re.findall(r"^pins read \d+ (\d+) ", log, re.MULTILINE)]
        require(samples and samples[-1] < stop, "Button producer still active")
        require(
            sum(t > stop and n == "nxsched_process_timer" for t, n in calls) >= 4,
            "Short trace after kill",
        )
        require(
            any(t > stop and n == "rd32_serial_release" for t, n in calls), "Missing serial handoff"
        )
    print(f"Verified {phase.decode()}", flush=True)


def live_rx(simulator, image, out, symbols, regs):
    # Send the kill while the real guest copies globals. The shell acts on
    # it only when the game yields. Compare with the ordinary startup kill.
    base = artifacts(image, "startup")
    text = base.with_suffix(".dialog").read_text()
    expected = base.with_suffix(".uart").read_bytes()
    kill, status = b"kill -9 2", b"echo $?"
    # The first line spans the shell-to-game handoff. The second must
    # arrive and drain entirely inside the unmodified setup routine.
    lines = [cmd.ljust(55) + b"\r" for cmd in (kill, status)]
    wait = b"doom [2:100]" + EOL + PROMPT
    original = script_text([(READY, kill + b"\r"), (PROMPT, status + b"\r")])
    text = text.replace(original, script_text([(wait, b"".join(lines))]))
    for cmd, line in zip((kill, status), lines):
        expected = expected.replace(cmd + EOL, line + b"\n", 1)
    names = {symbols[n]: n for n in (*WATCH, "doom_prepare_memory")}
    uart, rows, log = run(simulator, image, out, names, 0, text, b"ShellBack", 80000000)
    require(uart == expected, "Setup traffic changed the shell transcript")
    check_serial(rows, regs, text, uart)
    calls = check_lifetime("startup", rows, names, log, regs["IRQ_TIMER_HZ"])
    begin, end = [t for t, name in calls if name in ("doom_prepare_memory", "doom_run")]

    def samples(event):
        return [int(r["count"]) for r in rows if r["event"] == event and int(r["count"]) < end]

    arrivals, reads = samples("rx_push"), samples("rx_pop")
    count = sum(map(len, lines))
    require(len(arrivals) == len(reads) == len(b"doom &\r") + count, "Incomplete setup burst")
    require(begin < arrivals[-len(lines[1])], "Second line reached the game before setup")
    gap, _ = receive_gaps(regs, arrivals[-count:], reads[-count:])
    print(
        f"Read {sum(t > begin for t in reads)} bytes during {end - begin} setup clocks, maximum burst gap {gap}"
    )


if __name__ == "__main__":
    version, objdump, path, test, simulator = sys.argv[1:]
    game = Path(path)
    output = game.parent / "setup"
    output.mkdir(exist_ok=True)
    regs = registers(game)

    def table(image):
        return check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])

    phases = (b"Before setup", b"Before clear", b"After setup", b"Uninitialized game")
    symbols = table(Path(test))
    for mode, phase in enumerate(phases, 1):
        cancellation(
            simulator,
            Path(test),
            output / f"kill{mode}",
            symbols,
            version.encode(),
            regs,
            mode,
            phase,
        )
    live_rx(simulator, game, output / "serial", table(game), regs)
