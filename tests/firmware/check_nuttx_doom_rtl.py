"""Replay the checked interpreter sessions on cached RTL with a preloaded image."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "software"))
from check_doom_walk import render_walk
from check_nuttx_boot import check_image, require
from check_nuttx_doom import (
    HOLD_TICS,
    NO_ENGINE,
    QUIT_LEVELS,
    READY,
    artifacts,
    check_quit_phase,
    menu_script,
    sessions,
)
from check_nuttx_nsh import EOL, PROMPT
from check_nuttx_serial import check_bursts, registers, run_script, script_text, wire_events


WATCH = (
    "doom_stack_start",
    "doom_run",
    "doom_release",
    "doom_stack_intact",
    "console_drain_tp1",
    "rd32_serial_release",
    "_exit",
    "rd32_buttons_stop",
    "rd32_buttons_flush",
    "console_buttons_start",
    "console_buttons_finish",
    "nxsched_process_timer",
    "cmd_kill",
    "I_Error",
    "I_WaitVBL",
    "I_Quit",
    "sched_yield",
    "usleep",
    "console_advance",
    "DG_DrawFrame",
    "tp_fence",
)


# In the cached image the first confirmed input arrives between cutoffs
# 28 and 29. Confirming Quit exits inside TryRunTics without another draw.
IDLE_TICS = 28
QUIT_MASKS = [0] * IDLE_TICS + [m for m in QUIT_LEVELS[:-2] for _ in range(HOLD_TICS)]


def draw_code(objdump, image):
    return subprocess.check_output(
        [
            objdump,
            "-d",
            "--disassemble-symbols=DG_DrawFrame",
            "--no-show-raw-insn",
            image.with_suffix(".elf"),
        ],
        text=True,
    )


def draw_return(objdump, image):
    code = draw_code(objdump, image)
    hits = re.findall(r"^([0-9a-f]+):\s+jalr\s+r0, r1, (?:0x)?0$", code, re.M)
    require(len(hits) == 1, "Expected one return from DG_DrawFrame")
    return int(hits[0], 16)


def quit_reference(native, wad, hz):
    def render(masks):
        return [digest for _, digest in render_walk(native, wad, str(hz), masks)]

    # Delay the inputs by a tic without changing the number of pictures.
    return render(QUIT_MASKS), render([0, *QUIT_MASKS[:-1]])


def renderer_fence(call, observed):
    # The renderer also fences outside DG_DrawFrame. Keep repeated
    # fences inside a draw visible so the sequence check rejects them.
    return call == "tp_fence" and (not observed or observed[-1] not in ("DG_DrawFrame", "tp_fence"))


def completed_frames(rows, calls, pcs, masks, *, loads=None):
    loads = loads or {}
    draw = ["DG_DrawFrame", "tp_fence", "draw_return"]
    expected = [*draw, "console_buttons_start"]
    previous = 0
    for tic, mask in enumerate([*masks, QUIT_LEVELS[-2]], 1):
        expected.append("console_advance")
        if previous != mask:
            expected.append("console_pop")
        previous = loads.get(tic, mask)
        expected.append("TryRunTics")
        if tic <= len(masks):
            expected.extend(draw)
    expected.extend(("I_WaitVBL", "I_Quit", "doom_release"))
    watched = set(expected)
    actual = []
    for _, call in calls:
        if renderer_fence(call, actual):
            continue
        # The engine runs TryRunTics before it starts reading buttons.
        if call == "TryRunTics" and not actual:
            continue
        if call in watched:
            actual.append(call)
    require(actual == expected, "Input phase moved or wrong command or draw fence order")

    frames = [row for row in rows if row["event"] == "frame"]
    markers = [(int(r["count"]), pcs[int(r["pc"])]) for r in frames]
    require(markers == [c for c in calls if c[1] == "draw_return"], "Wrong Quit markers")
    return [int(row["value"]) for row in frames]


def check_quit_frames(rows, calls, pcs, reference):
    pictures = completed_frames(rows, calls, pcs, QUIT_MASKS)
    native, delayed = reference
    require(len(pictures) == len(native) == len(delayed) == 47, "Wrong Quit frame count")

    def mismatch(digests):
        return next((i for i, (a, b) in enumerate(zip(pictures, digests)) if a != b), None)

    first = mismatch(native)
    require(first is None, f"Wrong Quit picture at tic {first}")
    require(mismatch(delayed) == IDLE_TICS + 1, "Missed one-tic delay at Menu")
    print(f"Matched {len(pictures)} native Quit pictures. Rejected delayed Menu.", flush=True)


def check_lifetime(case, rows, pcs, log, hz):
    calls = [(int(r["count"]), pcs[int(r["pc"])]) for r in rows if r["event"] == "retire"]

    def times(name):
        return [t for t, call in calls if call == name]

    def once(name):
        hits = times(name)
        require(len(hits) == 1, f"{case}: expected one {name}, saw {len(hits)}")
        return hits[0]

    early = case == "startup" or case in NO_ENGINE
    release = once("doom_release")
    stop = once("rd32_buttons_stop")
    drain = once("console_drain_tp1")
    handoff = next((t for t in times("rd32_serial_release") if t > release), 0)
    require(once("doom_stack_start") < release, f"{case}: missing stack setup")
    require(stop < drain < once("doom_stack_intact") < handoff, f"{case}: wrong drain order")
    require(
        not any(release < t < handoff for t in times("sched_yield") + times("usleep")),
        f"{case}: scheduled during release",
    )
    if case == "timeout":
        require(hz // 35 <= handoff - drain < hz // 30, "Wrong timeout for a stuck TP1")
    else:
        require(handoff - drain < hz // 35, f"{case}: unexpected graphics timeout")
    ticks = times("nxsched_process_timer")
    # Compare the sampled device COUNT, not the host cycle including reset.
    reads = [int(t) for t in re.findall(r"^pins read \d+ (\d+) ", log, re.M)]
    require(reads and reads[-1] < release < stop, f"{case}: pin sampling after release")
    require(sum(t > stop for t in ticks) >= 4, f"{case}: insufficient ticks after release")
    if early:
        require(
            not times("console_buttons_start") and not times("console_buttons_finish"),
            f"{case}: entered play during startup cancellation",
        )
    else:
        start = once("console_buttons_start")
        finish = once("console_buttons_finish")
        require(
            start < reads[-1] < release and stop < finish, f"{case}: wrong input ownership order"
        )
        require(
            sum(t > finish for t in times("rd32_buttons_flush")) == 1,
            f"{case}: missing final input flush",
        )
        previous = start
        advances = times("console_advance")
        require(advances, f"{case}: never ran the game loop")
        if case == "error":
            # The error link deliberately overruns the first 35 Hz deadline.
            first = once("console_advance")
            yields = [t for t in times("sched_yield") if start < t < first]
            require(
                len(yields) == 1 and (yields[0] - start) * 35 >= hz,
                "Expected one yield for the overdue first command",
            )
            require(not any(start < t < first for t in times("usleep")), "Slept while overdue")
        waits = iter(t for t, call in calls if call in ("sched_yield", "usleep"))
        for advance in advances:
            wait = next((t for t in waits if t > previous), None)
            require(
                wait is not None and wait < advance, f"{case}: no scheduling point before command"
            )
            previous = advance

    if case not in NO_ENGINE:
        require(once("doom_run") < release, f"{case}: missing engine")
    else:
        require(not times("doom_run"), "Early error reached the engine")
    if case in ("timeout", "tp1-error", "queued"):
        require(not times("I_Error"), f"{case}: unexpected error handler")
    else:
        cause = {"quit": "I_Quit", "startup": "cmd_kill", "playing": "cmd_kill"}.get(
            case, "I_Error"
        )
        require(once(cause) < release, f"{case}: wrong exit order")
    if case == "queued":
        # The marker makes the simulator check live TP1 activity. A separate
        # count catches a missing workload or a drain that discards jobs.
        draws = times("__wrap_R_DrawMasked")
        require(len(draws) == 3 and draws[-1] < release, "Missing silent exit during drawing")
        writes = {int(r["count"]): int(r["tp1_writes"]) for r in rows if r["event"] == "retire"}
        frames = [int(r["count"]) for r in rows if r["event"] == "frame"]
        require(frames and frames == times("_exit") and handoff < frames[0], "Wrong exit marker")
        require(writes[drain] < writes[handoff], "TP1 already idle at drain")
        require(writes[handoff] - writes[draws[-1]] >= 12 * 320 // 4, "Missing span writes")
        require(writes[handoff] == writes[frames[0]], "TP1 writes after release")
    if case == "quit":
        begin, end = once("I_WaitVBL"), once("I_Quit")
        require(
            end - begin >= hz * 149 // 100 and sum(begin < t < end for t in ticks) >= 149,
            "Short Quit delay",
        )
        require(any(begin < t < end for t in times("usleep")), "Quit delay did not block")
    return calls


def check_serial(rows, regs, text, uart, *, complete_tx=False):
    bursts = [bytes.fromhex(line.split()[1]) for line in text.splitlines()]
    # At the marker's last stop bit the shell can already be writing the
    # next prompt. Only a prefix of that exact prompt may be queued.
    queued = sum(r["event"] == "tx_push" for r in rows) - len(uart)
    require(0 <= queued <= len(PROMPT), "Unexpected TX queue depth")
    _, pushes, pops, _ = wire_events(
        rows, b"".join(bursts), uart, PROMPT[:queued], complete_tx=complete_tx
    )
    check_bursts(regs, pushes, pops, bursts)


def duplicate_launch(image):
    # Reuse the checked background startup. Ask for a second game during
    # play, then leave the owner time to finish the normal Quit sequence.
    startup = artifacts(image, "playing").with_suffix(".uart").read_bytes()
    expected = startup.split(READY)[0] + READY
    turns = [(PROMPT, b"doom &\r")]
    for line, reply in (
        (b"usleep 700000", None),
        (b"doom", b"Reboot to run Doom again"),
        (b"echo $?", b"1"),
        (b"sleep 3", None),
        (b"dmesg", None),
        (b"echo ShellBack", b"ShellBack"),
    ):
        first = len(turns) == 1
        turns.append((READY if first else PROMPT, line + b"\r"))
        expected += (b"" if first else PROMPT) + line + EOL
        if reply:
            expected += reply + EOL
    return script_text(turns), expected


def replay(simulator, image, case, pcs, regs, reference, *, duplicate=False):
    source = artifacts(image, case)
    output = source.parent / "rtl" / source.name
    output.parent.mkdir(exist_ok=True)
    if duplicate:
        output = output.with_stem("duplicate")
        text, expected = duplicate_launch(image)
    else:
        text = source.with_suffix(".dialog").read_text()
        expected = source.with_suffix(".uart").read_bytes()
    log = output.with_suffix(".log")
    # Keep the shell's CR in the terminal marker.
    marker = expected.rsplit(b"\n", 2)[-2].decode("ascii")
    pins = source.with_suffix(".pins")
    if case == "quit":
        pins = output.with_suffix(".pins")
        pins.write_text(menu_script(regs["IRQ_TIMER_HZ"], rtl=True))
    command = [
        simulator,
        "--console",
        image,
        "--preload",
        "--pins",
        pins,
        "--stop-on-line",
        marker,
        "--cycles",
        "300000000",
    ]
    marker_name = {"queued": "_exit", "quit": "draw_return"}.get(case)
    marker_pc = next(pc for pc, name in pcs.items() if name == marker_name) if marker_name else None
    print(f"Replaying {case} on cached RTL, trace in {log}", flush=True)
    with log.open("wb") as diagnostics:
        uart, rows = run_script(
            output, command, pcs, text, diagnostics=diagnostics, frame_pc=marker_pc
        )
    require(uart == expected, f"{case}: different UART output")
    check_serial(rows, regs, text, uart)
    trace = log.read_text()
    require(trace.count("DDR preloaded, upload skipped") == 1, "Expected direct DDR launch")
    calls = check_lifetime(case, rows, pcs, trace, regs["IRQ_TIMER_HZ"])
    if duplicate:
        first, second = [t for t, name in calls if name == "doom_main"]
        refused, finished = [t for t, name in calls if name == "_exit"]
        draws = [t for t, name in calls if name == "draw_return"]
        require(
            first < draws[0] < second < refused < draws[-1] < finished,
            "Expected pictures before and after the duplicate launch",
        )
    if case == "quit":
        epoch = next(t for t, name in calls if name == "rd32_buttons_flush")
        check_quit_phase(trace, epoch, regs["IRQ_TIMER_HZ"], IDLE_TICS)
        check_quit_frames(rows, calls, pcs, reference)
    print(f"Verified cached RTL {case}: {trace.splitlines()[-1]}", flush=True)


if __name__ == "__main__":
    objdump, path, errors, simulator, native, wad = sys.argv[1:]
    jobs = []
    with ThreadPoolExecutor(max_workers=2) as pool:
        for image, cases in sessions(path, errors):
            regs = registers(image)
            symbols = check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
            for case in cases:
                pcs = {symbols[name]: name for name in WATCH}
                reference = None
                if case == "queued":
                    pcs[symbols["__wrap_R_DrawMasked"]] = "__wrap_R_DrawMasked"
                if case == "quit":
                    for name in ("TryRunTics", "console_pop", "doom_main"):
                        pcs[symbols[name]] = name
                    pcs[draw_return(objdump, image)] = "draw_return"
                    reference = quit_reference(native, wad, regs["IRQ_TIMER_HZ"])
                jobs.append(pool.submit(replay, simulator, image, case, pcs, regs, reference))
                if case == "quit":
                    jobs.append(
                        pool.submit(
                            replay, simulator, image, case, pcs, regs, reference, duplicate=True
                        )
                    )
        for job in jobs:
            job.result()
