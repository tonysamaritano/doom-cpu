"""Compare live input on the NuttX game and a state-reporting link with native Doom."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_doom import HOLD_TICS, QUIT_LEVELS, READY
from check_nuttx_doom_rtl import WATCH, completed_frames, draw_return
from check_nuttx_serial import registers, run_script
from check_doom_walk import render_walk
import nuttx_restart


FORWARD, FIRE, PAUSE, LEFT, MENU, MAP = 4, 1, 8, 32, 128, 256
SHOOT = FORWARD | FIRE
# Release Forward under Pause and Menu, then press it while paused.
LEVELS = (
    FORWARD,
    SHOOT,
    FORWARD | PAUSE,
    0,
    PAUSE,
    0,
    FORWARD | LEFT,
    SHOOT,
    SHOOT,
    SHOOT,
    0,
    FORWARD,
    FORWARD | MENU,
    0,
    MENU,
    0,
    PAUSE,
    0,
    FORWARD,
    FORWARD | PAUSE,
    0,
    *QUIT_LEVELS,
)
# One press longer than two timer periods but shorter than a Doom tic.
# Seven tics later, leave more than a timer period between the Map pulses.
TAPS_US = ((0, LEFT), (21000, 0), (200000, MAP), (209800, 0), (220000, MAP), (221000, 0))


def schedule(hz, rtl):
    # The first input cutoff relative to ST_Init differs across models.
    # Place each group within a tic and use the same script on both RTL links.
    start = 524000 if rtl else 530280
    edges = [((start + us) * hz // 1_000_000, mask) for us, mask in TAPS_US]
    edges.extend(
        (1 + hz + i * HOLD_TICS * hz // 35, mask)
        for i, mask in enumerate(LEVELS)
        if not i or mask != LEVELS[i - 1]
    )
    return edges


def commands(log, epoch, hz, timeline, case, calls):
    # Pin changes are scheduled against the UART. The interpreter, cached
    # game and instrumented game reach the first input cutoff at different times.
    edges = [(int(t), int(m)) for t, m in re.findall(r"^pins edge (\d+) (\d+)", log, re.M)]
    reads = [(int(t), int(m)) for t, m in re.findall(r"^pins read \d+ (\d+) (\d+)", log, re.M)]
    require(len(edges) > 1 and edges[0] == (0, 0) and reads, "Missing pin trace")
    start = edges[1][0] - timeline[0][0]
    require(edges[1:] == [(start + t, m) for t, m in timeline], "Incorrect pin sequence")
    if case:
        return nuttx_restart.commands(case, epoch, hz, reads, edges, calls, log)
    for group in (edges[1:3], edges[3:7]):
        require(len({(t - epoch) * 35 // hz for t, _ in group}) == 1, "Tap crossed a tic")
    require(any(mask == MAP for _, mask in reads), "No raw bounce sampled")

    # This script separates stable levels by at least two samples. Advance
    # only at the second read, independent of the guest's reported buttons.
    held = 0
    changes = []
    for (first, before), (now, mask) in zip(reads, reads[1:]):
        if mask != before or mask == held:
            continue
        require(now - first >= hz // 200, "Closely spaced timer callbacks")
        # Reads precede their hardware timestamps by several instructions.
        # Reject a phase too near a game cutoff for a reliable comparison.
        tic, phase = divmod((now - epoch) * 35, hz)
        require(tic >= 0 and min(phase, hz - phase) > hz // 100, "Ambiguous pin cutoff")
        changes.append((tic, mask))
        held = mask
    expected = [LEFT, 0, *(m for _, m in timeline[len(TAPS_US) :])]
    require([m for _, m in changes] == expected, "Missing or extra confirmed input")
    # The last Fire confirms Quit inside TryRunTics. Neither that command
    # nor its release produces a picture.
    masks = []
    held = 0
    for tic, mask in changes[:-1]:
        require(tic > len(masks), "Multiple transitions at one cutoff")
        masks.extend([held] * (tic - len(masks)))
        held = mask
    return masks, {}


def report(uart, original):
    before, ready, rest = uart.partition(READY)
    header, _, lines = rest.partition(b"\r\n")
    match = re.fullmatch(rb"Walk (\d+) (\d+) (\d+) (\d+) (\d+)", header)
    require(ready and match, "Missing walk report")
    epoch, count, losses, discarded, dropped = map(int, match.groups())
    require(
        losses == discarded == dropped == 0,
        f"Input losses {losses}, discarded {discarded}, dropped tics {dropped}",
    )
    fields = []
    for _ in range(count):
        line, _, lines = lines.partition(b"\r\n")
        require(line.startswith(b"T "), "Missing walk state")
        fields.append(line[2:].decode("ascii"))

    # The test link reserves storage for the captured frames below the heap.
    def terminal(data):
        return re.sub(rb"zone memory: 0x[0-9a-f]+,", b"zone memory:,", data, count=1)

    require(terminal(before + ready + lines) == terminal(original), "Different shell transcript")
    return epoch, fields


def coverage(native):
    rows = [tuple(map(int, row.split())) for row, _ in native]
    require(len({v for _, v in native}) >= 40, "Walk rendered too few distinct pictures")
    for i in (7, 8, 10, 14):
        require(len({r[i] for r in rows}) > 1, "No change in position, angle or random index")
    require(rows[-1][12] < rows[0][12], "No ammunition used")
    # Check the first command on return from each pause or menu.
    resumed = [b[3] for a, b in zip(rows, rows[1:]) if any(a[15:17]) and not any(b[15:17])]
    require(len(resumed) == 3 and resumed[:2] == [0, 0] and resumed[2] > 0, "Stale movement")


def run(image, mode, command, objdump, game, native, wad, case=None):
    out = game.parent / "walk" / mode
    if case:
        out = game.parent / "restart" / (case if mode == "interpreter" else mode)
    out.parent.mkdir(exist_ok=True)
    regs = registers(game)
    hz = regs["IRQ_TIMER_HZ"]
    pins = out.with_suffix(".pins")
    rtl = mode != "interpreter"
    timeline = nuttx_restart.schedule(hz, case) if case else schedule(hz, rtl)
    edges = [f"{t} {m}" for t, m in timeline]
    pins.write_text("\n".join(["initial 0", "after " + READY.hex(), *edges]) + "\n")
    log = out.with_suffix(".log")
    pcs = {}
    calls = []
    marker = None
    if rtl:
        sym = check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
        pcs = {sym[name]: name for name in (*WATCH, "TryRunTics", "console_pop")}
        if case:
            pcs[sym["G_DoLoadLevel"]] = "G_DoLoadLevel"
        marker = draw_return(objdump, image)
        pcs[marker] = "draw_return"
        args = [
            *command,
            "--console",
            image,
            "--preload",
            "--pins",
            pins,
            "--stop-on-line",
            "ShellBack\r",
            "--cycles",
            "450000000",
        ]
    else:
        args = [
            *command,
            "--max-steps",
            "450000000",
            "--pins",
            pins,
            "--stop-on-line",
            "ShellBack\r",
            image,
        ]
        if case:
            index = args.index("--stop-on-line")
            args[index:index] = ["--watch", nuttx_restart.clock_watch(objdump, image)]
    print(f"Running {mode} {case or 'walk'}. Trace in {log}", flush=True)
    with log.open("wb") as diagnostics:
        uart, rows = run_script(
            out,
            args,
            pcs,
            game.with_suffix(".dialog").read_text(),
            diagnostics=diagnostics,
            frame_pc=marker,
        )
    out.with_suffix(".uart").write_bytes(uart)
    trace = log.read_text()
    original = game.with_suffix(".uart").read_bytes()
    if rtl:
        calls = [(int(r["count"]), pcs[int(r["pc"])]) for r in rows if r["event"] == "retire"]
        flush = next(t for t, call in calls if call == "rd32_buttons_flush")
    if image == game:
        require(uart == original, "Different game transcript")
        epoch = flush
    else:
        epoch, fields = report(uart, original)
        if rtl:
            require(0 < epoch - flush < hz // 10_000, "Unexpected input epoch")
    masks, loads = commands(trace, epoch, hz, timeline, case, calls)
    reference = render_walk(native, wad, str(hz), masks, loads=loads)
    if case:
        nuttx_restart.coverage(reference, loads)
    else:
        coverage(reference)
    if image != game:
        require(len(fields) == len(reference), "Wrong state count")
        for tic, (state, _) in enumerate(reference):
            require(fields[tic] == state, f"Game state differs at tic {tic}")
    if rtl:
        pictures = completed_frames(rows, calls, pcs, masks, loads=loads)
        require(len(pictures) == len(reference), "Wrong picture count")
        for tic, (_, digest) in enumerate(reference):
            require(pictures[tic] == digest, f"Picture differs at tic {tic}")
    print(
        f"Verified {mode} {case or 'walk'}, {len(reference)} frames. {trace.splitlines()[-1]}",
        flush=True,
    )


if __name__ == "__main__":
    objdump, path, instrumented, native, wad, *command = sys.argv[1:]
    game = Path(path)
    args = command, objdump, game, native, wad
    if "--profile" in command:
        for case in (None, "during", "across"):
            run(Path(instrumented), "interpreter", *args, case)
    else:
        with ThreadPoolExecutor(max_workers=2) as pool:
            for case in ("cached", None):
                job = pool.submit(run, Path(instrumented), "instrumented", *args, case)
                run(game, "game", *args, case)
                job.result()
