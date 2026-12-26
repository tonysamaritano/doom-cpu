"""Run live E1M1 on cached RTL and compare simulated SPI pictures with native Doom."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_console_panel import panel_digest
from check_nuttx_boot import check_image, require
from check_nuttx_doom import HOLD_TICS, QUIT_LEVELS, READY, check_game
from check_nuttx_doom_rtl import (
    WATCH,
    check_lifetime,
    check_serial,
    completed_frames,
    draw_return,
)
from check_nuttx_serial import registers, run_script
from check_nuttx_walk import report
from check_doom_walk import pickup, render_console


def route(hz):
    # Start after ST_Init. The first confirmed press belongs to tic 1.
    masks = pickup() + [m for m in QUIT_LEVELS for _ in range(HOLD_TICS)]
    edges = ["initial 0", "after " + READY.hex()]
    for i, mask in enumerate(masks):
        if not i or masks[i - 1] != mask:
            edges.append(f"{hz * 153 // 1000 + i * hz // 35} {mask}")
    # Confirmation exits before the draw. Its release has no tic either.
    return "\n".join(edges) + "\n", masks[: -2 * HOLD_TICS]


def watch(objdump, image, regs, *, extra=()):
    sym = check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
    pcs = {sym[name]: name for name in (*WATCH, "TryRunTics", "console_pop", *extra)}
    marker = draw_return(objdump, image)
    pcs[marker] = "draw_return"
    return pcs, marker


def collect_events(rows, pcs):
    # A walk can yield half a million times. Retain the first yield between
    # watched calls for the scheduling checks. The CSV keeps every event.
    events = []
    previous = None
    for row in rows:
        if row["event"] == "issue":
            continue
        if row["event"] == "retire":
            name = pcs[int(row["pc"])]
            if name == previous == "sched_yield":
                continue
            previous = name
        events.append(row)
    return events


def check_upload(trace, rows, size, wire_clocks):
    require("DDR preloaded" not in trace, "ROM upload was bypassed")
    scans = re.findall(r"^DDR readback (\d+) words in (\d+) clocks$", trace, re.M)
    require(len(scans) == 1, "Expected one complete ROM readback")
    words, elapsed = map(int, scans[0])
    require(4 * words == size and elapsed > 2_000_000, "Did not exercise a long readback")
    first = next(int(r["count"]) for r in rows if r["event"] == "tx_push")
    require(first > wire_clocks + elapsed, "Guest spoke before the upload could finish")
    print(f"ROM read back {words} words in {elapsed} clocks", flush=True)


def run(out, image, simulator, pcs, marker, script, pins, *, upload=False):
    out.parent.mkdir(exist_ok=True)
    path = out.with_suffix(".pins")
    path.write_text(pins)
    limit = 450_000_000
    if upload:
        size = image.stat().st_size
        wire_clocks = size * 10 * registers(image)["IRQ_UART_CLKS_PER_BIT"]
        # Budget separately for the payload, block ACKs and DDR readback.
        limit += wire_clocks + wire_clocks // 4
    command = [simulator, "--console", image]
    if not upload:
        command.append("--preload")
    command += [
        "--pins",
        path,
        "--stop-on-line",
        "ShellBack\r",
        "--cycles",
        str(limit),
    ]
    log = out.with_suffix(".log")
    print(f"Running {image.name}, trace in {log}", flush=True)
    with log.open("wb") as diagnostics:
        uart, rows = run_script(
            out,
            command,
            pcs,
            script,
            diagnostics=diagnostics,
            frame_pc=marker,
            collect=lambda rows: collect_events(rows, pcs),
        )
    out.with_suffix(".uart").write_bytes(uart)
    trace = log.read_text()
    if upload:
        check_upload(trace, rows, size, wire_clocks)
    else:
        require(trace.count("DDR preloaded, upload skipped") == 1, "Expected direct DDR launch")
    return uart, rows, trace


def transfers(rows, hz):
    """Pair each accepted snapshot with its SPI transaction and FRAMES update."""
    relevant = {"display_config", "present_busy", "present", "display_idle"}
    events = [
        (r["event"], int(r["count"]), int(r["value"]))
        for r in rows
        if r["event"] in relevant or r["event"].startswith("lcd_")
    ]
    completed = []
    position = 0
    while position < len(events):
        index = len(completed)
        sequence = ["display_config", "present"]
        if not index:
            sequence += ["lcd_reset_n", "lcd_select", "lcd_sleep_out", "lcd_on", "lcd_clear"]
        else:
            sequence += ["lcd_select"]
        sequence += ["lcd_pixels", "lcd_half_period", "lcd_end", "display_idle"]
        group = events[position : position + len(sequence)]
        require([name for name, _, _ in group] == sequence, f"Bad transfer {index}: {group}")
        _, start, before = group[1]
        _, end, rgb = group[-2]
        _, idle, after = group[-1]
        require(group[0][2] == 8 and group[-3][2] == 1, "Expected fast classic scanout")
        require((before, after) == (index, index + 1), "Wrong LCD frame counter")
        require(start < end < idle <= start + hz * 320 // 1000, "LCD did not finish in time")
        completed.append((start, end, idle, rgb))
        position += len(group)
    return completed


def match_draws(calls, panels, completed):
    # A return marks the completed draw, which can be skipped during startup.
    # Presentations, including their palettes, belong to the draw in progress.
    draws = [t for t, name in calls if name == "DG_DrawFrame"]
    returns = [t for t, name in calls if name == "draw_return"]
    fences = [t for t, name in calls if name == "tp_fence"]
    require(len(draws) == len(returns) == len(panels), "Missing draws")
    shown = {}
    idle = 0
    for tic, (begin, finish) in enumerate(zip(draws, returns)):
        i = len(shown)
        if i < len(completed) and completed[i][0] < finish:
            start, end, idle, rgb = completed[i]
            require(begin < start, "PRESENT outside a draw")
            # A snapshot can look correct even when TP1 was never fenced.
            # A renderer fence before this draw does not order the snapshot.
            require(
                any(begin < t < start for t in fences), f"PRESENT before TP1 fence at tic {tic}"
            )
            require(rgb == panels[tic][1], f"Wrong SPI raster at tic {tic}")
            shown[tic] = (start, end)
        else:
            require(begin < idle, f"Skipped tic {tic} with the LCD idle")
    require(len(shown) == len(completed), "Unexpected presentation after play")
    return shown


def check_palette(bank, expected, deadline, tic):
    require([v >> 16 for _, v in bank] == list(range(256)), "Incomplete palette")
    colors = panel_digest(v & 0xFFFF for _, v in bank)
    require(colors == expected, f"Wrong colors at tic {tic}")
    require(bank[-1][0] < deadline, "Late palette change")


def check_panel(rows, calls, panels, hz):
    shown = match_draws(calls, panels, transfers(rows, hz))
    draws = [t for t, name in calls if name == "DG_DrawFrame"]
    require(0 in shown and 1 not in shown, "Expected startup to overlap play")
    require(any(60 <= tic <= 65 for tic in shown), "No bonus picture displayed")
    require(any(tic > 66 for tic in shown), "No picture after bonus expired")

    changes = [i for i, (p, _) in enumerate(panels) if i == 0 or p != panels[i - 1][0]]
    require(changes == [0, 60, 66], "Missing health bonus or palette restore")
    writes = [(int(r["count"]), int(r["value"])) for r in rows if r["event"] == "palette"]
    require(len(writes) == 256 * len(changes), "Unexpected palette write count")
    for i, tic in enumerate(changes):
        bank = writes[i * 256 : (i + 1) * 256]
        check_palette(bank, panels[tic][0], draws[tic], tic)
        if tic:
            # The prior pixels must still use the palette sampled at PRESENT.
            require(tic - 1 in shown, f"Missing transfer before palette change at tic {tic}")
            start, end = shown[tic - 1]
            require(start < bank[0][0] < bank[-1][0] < end, "No in-flight palette update")
    return len(shown)


def check_sampling(trace, hz):
    reads = [int(t) for t in re.findall(r"^pins read (\d+)", trace, re.M)]
    require(len(reads) >= 2, "Missing control samples")
    gap = max(b - a for a, b in zip(reads, reads[1:]))
    require(gap * 1000 <= 11 * hz, f"Button sampling stalled for {gap} clocks")
    return gap


def check_play(image, base, game, pcs, masks, reference, panels, uart, rows, trace):
    regs = registers(image)
    hz = regs["IRQ_TIMER_HZ"]
    original = base.with_suffix(".uart").read_bytes()
    script = base.with_suffix(".dialog").read_text()
    check_serial(rows, regs, script, uart)
    gap = check_sampling(trace, hz)
    calls = check_lifetime("quit", rows, pcs, trace, hz)
    if image == game:
        require(uart == original, "Different shell transcript")
    else:
        _, states = report(uart, original)
        require(states == [state for state, _ in reference], "Wrong pickup game states")
    pictures = completed_frames(rows, calls, pcs, masks)
    require(pictures == [digest for _, digest in reference], "Wrong pickup indices")
    shown = check_panel(rows, calls, panels, hz) if "LCD_BASE" in regs else 0
    print(
        f"{image.name}: {len(pictures)} draws, {shown} displayed, max button gap {gap} clocks. "
        f"{trace.splitlines()[-1]}",
        flush=True,
    )


def main(objdump, headless, lcd, lcd_simulator, native, wad, mode, *comparison):
    upload = mode == "--upload"
    require(
        (upload and not comparison) or (mode == "--preload" and len(comparison) == 2),
        "Expected --upload or --preload WALK_IMAGE HEADLESS_SIM",
    )
    base, game = Path(headless), Path(lcd)
    regs = registers(game)
    require(registers(base).items() <= regs.items() and "LCD_BASE" in regs, "Wrong LCD map")
    check_game(game, objdump, Path(wad), regs)
    hz = regs["IRQ_TIMER_HZ"]
    pins, masks = route(hz)
    reference, panels = render_console(native, wad, str(hz), masks, lcd=True)
    script = base.with_suffix(".dialog").read_text()
    out = game.parent / ("upload" if upload else "pickup")

    def replay(image, model):
        pcs, marker = watch(objdump, image, registers(image))
        result = run(out / image.stem, image, model, pcs, marker, script, pins, upload=upload)
        check_play(image, base, game, pcs, masks, reference, panels, *result)

    if upload:
        replay(game, lcd_simulator)
        return

    instrumented, simulator = comparison
    images = (base.with_stem(base.stem + "-walk"), Path(instrumented), game)
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(replay, images, (simulator, lcd_simulator, lcd_simulator)))


if __name__ == "__main__":
    main(*sys.argv[1:])
