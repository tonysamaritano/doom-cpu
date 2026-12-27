"""Cancel live NuttX Doom from NSH at observed LCD phases on cached RTL."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import require
from check_nuttx_doom import artifacts
from check_nuttx_doom_rtl import check_lifetime, check_serial
from check_nuttx_lcd import check_palette, check_sampling, match_draws, run, transfers, watch
from check_nuttx_nsh import EOL, PROMPT
from check_nuttx_serial import registers, script_text
from check_doom_walk import render_console


# Sleep times position the request. Only the observed pin and MMIO events
# establish whether the kill and cleanup both fell inside the intended phase.
DELAYS_MS = {
    "before": 0,
    "reset": 0,
    "recovery": 100,
    "sleep-out": 200,
    "clear": 260,
    "first": 290,
    "idle": 300,
    "later": 330,
}


def dialog(base, phase):
    delay = DELAYS_MS[phase]
    case = "playing" if delay else "startup"
    source = artifacts(base, case)
    script = source.with_suffix(".dialog").read_text()
    expected = source.with_suffix(".uart").read_bytes()
    # Observe the panel for longer than a first transfer after NSH has
    # already reported success. This sleep must not mask a slow exit.
    changes = [(b"usleep 50000", b"usleep 330000")]
    if delay:
        changes.append((b"usleep 100000", f"usleep {delay * 1000}".encode()))
    for old, new in changes:
        script = script.replace(old.hex(), new.hex())
        expected = expected.replace(old, new)
    if phase == "idle":
        # Use serial round trips to position the kill between transfers.
        queries = 7
        kill = script_text([(PROMPT, b"kill -9 2\r")])
        status = script_text([(PROMPT, b"echo $?\r")])
        script = script.replace(kill, status * queries + kill)
        reply = b"echo $?" + EOL + b"0" + EOL + PROMPT
        expected = expected.replace(b"kill -9 2", reply * queries + b"kill -9 2")
    return case, script, expected


def check_handoff(rows, calls, uart, hz):
    (kill,) = [t for t, name in calls if name == "cmd_kill"]
    (release,) = [t for t, name in calls if name == "doom_release"]
    handoff = next(t for t, name in calls if name == "rd32_serial_release" and t > release)
    exited = next(t for t, name in calls if name == "_exit" and t > handoff)

    # The prompt for kill alone can precede the child's exit. Require the
    # complete response to the next command on the wire within one game tic.
    status = b"kill -9 2" + EOL + PROMPT + b"echo $?" + EOL + b"0" + EOL + PROMPT
    sent = [int(r["count"]) for r in rows if r["event"] == "tx_end"]
    prompt = sent[uart.index(status) + len(status) - 1]
    require(kill < release < handoff < exited < prompt, "Wrong kill or task exit order")
    require(prompt - kill < hz // 35, "Shell waited during LCD cleanup")
    require(sent[-1] - handoff >= hz * 320 // 1000, "Short observation after release")
    return kill, handoff, prompt


def check_phase(phase, rows, calls, kill, handoff, completed):
    def events(name):
        return [int(r["count"]) for r in rows if r["event"] == name]

    if phase == "before":
        (hook,) = [t for t, c in calls if c == "__wrap_DG_DrawFrame"]
        require(
            any(hook < t < kill and c == "sched_yield" for t, c in calls), "Missed startup yield"
        )
        require(not any(c == "DG_DrawFrame" for _, c in calls), "Entered first draw")
        # The simulated panel checks CS, SCLK and backlight while held in reset.
        require(not completed and not events("frame"), "LCD active before the first draw")
        return

    require(len(completed) == (2 if phase == "later" else 1), f"{phase}: wrong transfer count")
    start, end, idle, _ = completed[-1]
    if phase == "idle":
        require(idle < kill, "Kill missed the idle window")
        return

    require(start < kill < handoff < end, f"{phase}: no transfer in flight at handoff")
    low, high = {
        "reset": (start, events("lcd_reset_n")[0]),
        "recovery": (events("lcd_reset_n")[0], events("lcd_select")[0]),
        "sleep-out": (events("lcd_sleep_out")[0], events("lcd_on")[0]),
        "clear": (events("lcd_clear")[0], events("lcd_pixels")[0]),
        "first": (events("lcd_pixels")[0], end),
        "later": (events("lcd_pixels")[-1], end),
    }[phase]
    require(low < kill < handoff < high, f"Missed {phase} window")


def check_pictures(phase, rows, calls, kill, completed, reference, panels):
    palette = [(int(r["count"]), int(r["value"])) for r in rows if r["event"] == "palette"]
    first = next(t for t, c in calls if c in ("DG_DrawFrame", "__wrap_DG_DrawFrame"))
    check_palette(palette, panels[0][0], first, 0)
    if phase == "before":
        return
    count = 1 + sum(c == "console_advance" for _, c in calls)
    frames = [r for r in rows if r["event"] == "frame"]
    returns = [t for t, c in calls if c == "draw_return"]
    require(len(returns) == count <= len(reference), "Missing or extra draw at cancellation")
    require(
        [int(r["count"]) for r in frames] == returns and returns[-1] < kill, "Wrong draw markers"
    )
    require([int(r["value"]) for r in frames] == [d for _, d in reference[:count]], "Wrong indices")
    shown = match_draws(calls, panels[:count], completed)
    require(0 in shown, "Missing opening picture")


def main(objdump, headless, lcd, instrumented, simulator, native, wad):
    base, game = Path(headless), Path(lcd)
    regs = registers(game)
    hz = regs["IRQ_TIMER_HZ"]
    out = game.parent / "kill"
    # Every case is a prefix of the same second of play, with no buttons held.
    reference, panels = render_console(native, wad, str(hz), [0] * 35, lcd=True)

    def replay(phase):
        early = phase == "before"
        image = Path(instrumented) if early else game
        extra = ("__wrap_DG_DrawFrame",) if early else ()
        pcs, marker = watch(objdump, image, regs, extra=extra)
        case, script, expected = dialog(base, phase)
        uart, rows, trace = run(
            out / phase, image, simulator, pcs, None if early else marker, script, "initial 0\n"
        )
        require(uart == expected, f"{phase}: different shell transcript")
        check_serial(rows, regs, script, uart)
        gap = check_sampling(trace, hz)
        calls = check_lifetime(case, rows, pcs, trace, hz)
        kill, handoff, prompt = check_handoff(rows, calls, uart, hz)
        completed = transfers(rows, hz)
        check_phase(phase, rows, calls, kill, handoff, completed)
        check_pictures(phase, rows, calls, kill, completed, reference, panels)
        print(
            f"Verified {phase} at {kill}, handoff +{handoff - kill}, status prompt +{prompt - kill}, "
            f"{len(completed)} displayed, longest input gap {gap} clocks",
            flush=True,
        )

    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(replay, DELAYS_MS))


if __name__ == "__main__":
    main(*sys.argv[1:])
