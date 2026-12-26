"""Replay the checked interpreter sessions on cached RTL with a preloaded image."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_doom import artifacts, sessions
from check_nuttx_nsh import PROMPT
from check_nuttx_serial import check_bursts, registers, run_script, wire_events


WATCH = (
    "doom_run",
    "doom_release",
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


def check_lifetime(case, rows, pcs, log, hz):
    calls = [(int(r["count"]), pcs[int(r["pc"])]) for r in rows if r["event"] == "retire"]

    def times(name):
        return [t for t, call in calls if call == name]

    def once(name):
        hits = times(name)
        require(len(hits) == 1, f"{case}: expected one {name}, saw {len(hits)}")
        return hits[0]

    early = case in ("startup", "early-error")
    release = once("doom_release")
    stop = once("rd32_buttons_stop")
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

    if case != "early-error":
        require(once("doom_run") < release, f"{case}: missing engine")
    else:
        require(not times("doom_run"), "Early error reached the engine")
    cause = {"quit": "I_Quit", "startup": "cmd_kill", "playing": "cmd_kill"}.get(case, "I_Error")
    require(once(cause) < release, f"{case}: wrong exit order")
    if case == "quit":
        begin, end = once("I_WaitVBL"), once("I_Quit")
        require(
            end - begin >= hz * 149 // 100 and sum(begin < t < end for t in ticks) >= 149,
            "Short Quit delay",
        )
        require(any(begin < t < end for t in times("usleep")), "Quit delay did not block")
        draws = [
            call
            for _, call in calls
            if call in ("DG_DrawFrame", "tp_fence", "console_advance", "doom_release")
        ]
        require("DG_DrawFrame" in draws, "Missing frame")
        for i, call in enumerate(draws):
            if call == "DG_DrawFrame":
                require(i + 1 < len(draws) and draws[i + 1] == "tp_fence", "Missing draw fence")


def replay(simulator, image, case, pcs, regs):
    source = artifacts(image, case)
    output = source.parent / "rtl" / source.name
    output.parent.mkdir(exist_ok=True)
    log = output.with_suffix(".log")
    expected = source.with_suffix(".uart").read_bytes()
    # The interpreter has checked the terminal marker, including its CR.
    marker = expected.rsplit(b"\n", 2)[-2].decode("ascii")
    command = [
        simulator,
        "--console",
        image,
        "--preload",
        "--pins",
        source.with_suffix(".pins"),
        "--stop-on-line",
        marker,
        "--cycles",
        "300000000",
    ]
    text = source.with_suffix(".dialog").read_text()
    print(f"Replaying {case} on cached RTL, trace in {log}", flush=True)
    with log.open("wb") as diagnostics:
        uart, rows = run_script(output, command, pcs, text, diagnostics=diagnostics)
    require(uart == expected, f"{case}: different UART output")
    bursts = [bytes.fromhex(line.split()[1]) for line in text.splitlines()]
    # At the marker's last stop bit the shell can already be writing the
    # next prompt. Only a prefix of that exact prompt may be queued.
    queued = sum(r["event"] == "tx_push" for r in rows) - len(uart)
    require(0 <= queued <= len(PROMPT), f"{case}: unexpected TX queue depth")
    _, pushes, pops, _ = wire_events(rows, b"".join(bursts), uart, PROMPT[:queued])
    check_bursts(regs, pushes, pops, bursts)
    trace = log.read_text()
    require(trace.count("DDR preloaded, upload skipped") == 1, "Expected direct DDR launch")
    check_lifetime(case, rows, pcs, trace, regs["IRQ_TIMER_HZ"])
    print(f"Verified cached RTL {case}: {trace.splitlines()[-1]}", flush=True)


if __name__ == "__main__":
    objdump, path, errors, simulator = sys.argv[1:]
    jobs = []
    with ThreadPoolExecutor(max_workers=2) as pool:
        for image, cases in sessions(path, errors):
            regs = registers(image)
            symbols = check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
            pcs = {symbols[name]: name for name in WATCH}
            for case in cases:
                jobs.append(pool.submit(replay, simulator, image, case, pcs, regs))
        for job in jobs:
            job.result()
