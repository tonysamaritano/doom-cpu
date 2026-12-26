"""Check line-rate traffic, scheduler progress and 100 Hz deadlines on the console."""

from bisect import bisect_left
from collections import defaultdict
from itertools import pairwise

from check_nuttx_boot import require

SIZE = 4096
BLOCK = 64
PAYLOAD = bytes(97 + (i * 31 + (i >> 4)) % 26 for i in range(SIZE))
PHASES = (b"tx000>", b"rx001>", b"rx064>", b"dx001>", b"dx064>", b"echo1>")
# Start host input only after the guest has already sent a block in duplex.
EXCHANGES = [(p + (PAYLOAD[:BLOCK] if p.startswith(b"d") else b""), PAYLOAD) for p in PHASES[1:]]
MARKERS = (
    "probe_begin",
    "probe_base",
    "probe_progress",
    "probe_phase",
    "probe_end",
    "probe_read",
    "probe_write",
    "probe_written",
    "probe_received",
    "nxsched_switch_context",
)


def report(output):
    lines = output.split(b"\n")
    require(
        lines[-2:] == [b"OK", b""] and len(lines) == len(PHASES) + 2,
        "Incomplete serial load report",
    )
    for tag, line in zip(PHASES, lines[:-2], strict=True):
        prefix = tag + (b"" if tag.startswith(b"r") else PAYLOAD) + b" "
        require(line.startswith(prefix), f"Wrong TX payload for {tag!r}")
        fields = line[len(prefix) :]
        size, good, calls, first, short, frame, overrun, lost = map(int, fields.split())
        expected = 0 if tag.startswith(b"t") else SIZE
        require(
            size == good == expected and not (frame or overrun or lost),
            f"{tag!r} receive or error counters {fields!r}",
        )
        if expected:
            require(
                0 < first <= BLOCK and SIZE // BLOCK <= calls <= SIZE and 0 <= short <= calls,
                "Invalid read statistics",
            )
            print(f"{tag.decode()} {calls} reads, first {first} bytes, {short} short")
        else:
            require(calls == first == short == 0, "Unexpected receive during write")


def gaps(times):
    return [b - a for a, b in pairwise(times)]


def events(rows, regs, symbols):
    names = {symbols[name]: name for name in MARKERS}
    high = regs["IRQ_TIMER_BASE"] + regs["IRQ_TIMER_COUNT_HI"]
    times = defaultdict(list)
    start = None
    spans = []
    for row in rows:
        event, t = row["event"], int(row["count"])
        if event == "deadline":
            require(t == int(row["deadline"]), "Wrong timer compare")
        if event == "issue":
            continue
        if event == "retire":
            event = names[int(row["pc"])]
        if event == "read" and int(row["value"]) == high:
            event = "high"
        if event == "trap" and start is None:
            start = t
        if event == "resume":
            # A second interrupt can enter before any thread retirement.
            require(start is not None, "Unexpected resume")
            spans.append((start, t))
            start = None
        times[event].append(t)

    tick = regs["IRQ_TIMER_HZ"] // 100
    due, reads = times["deadline"], times["high"]
    require(due and all(d == tick for d in gaps(due)), "Serial tick drift")
    require(len(reads) == len(due) * 2, "Missing tick sample")
    delays = [first - target for first, target in zip(reads[::2], due, strict=True)]
    print(
        f"RTL {len(delays)} ticks, max latency {max(delays)}, >1000 clocks {sum(d > 1000 for d in delays)}"
    )
    require(min(delays) >= 0 and max(delays) <= tick // 100, "Missed serial deadline")
    return times, spans


def check(rows, regs, symbols):
    times, spans = events(rows, regs, symbols)
    frame = 10 * regs["IRQ_UART_CLKS_PER_BIT"]
    tick = regs["IRQ_TIMER_HZ"] // 100

    def window(key, start, end):
        stamps = times[key]
        return stamps[bisect_left(stamps, start) : bisect_left(stamps, end)]

    [begin], [end] = times["probe_begin"], times["probe_base"]
    require(end - begin >= 6 * tick, "Short spare CPU calibration")
    calibration = len(window("probe_progress", begin, end)) / (end - begin)
    require(calibration > 0, "Missing spare CPU calibration")

    def measure(tag, direction, start, end):
        duration = end - start
        progress = window("probe_progress", start, end)
        spare = len(progress) / duration / calibration
        stall = max(gaps([start, *progress, end]))
        switches = len(window("nxsched_switch_context", start, end))
        traps = len(window("trap", start, end))
        busy = sum(max(0, min(y, end) - max(x, start)) for x, y in spans)
        print(
            f"{tag.decode()} {direction} {duration} clocks, {switches} switches, "
            f"{traps} traps ({busy / duration:.2%}), {spare:.2%} spare, {stall} longest stall"
        )
        require(len(window("deadline", start, end)) >= duration // tick, "No tick under load")
        return spare

    for tag, a, b in zip(PHASES, times["probe_phase"], times["probe_end"], strict=True):
        tx = not tag.startswith(b"r")
        rx = not tag.startswith(b"t")
        echo = tag.startswith(b"e")
        [joined] = window("probe_received", a, b)
        print(f"{tag.decode()} {joined - a} clocks to return from application I/O before drain")
        stops = window("tx_end", a, b)
        require(len(stops) == len(tag) + (SIZE if tx else 0), "Unexpected wire length")
        if tx and not echo:
            [write] = window("probe_write", a, b)
            [written] = window("probe_written", a, b)
            require(write < written < joined and written < stops[-1], "Missing blocking write")
        if tx:
            data = stops[len(tag) :]
            spacing = gaps(data)
            require(min(spacing) >= frame, "Short TX frame")
            rate = (SIZE - 1) * frame / (data[-1] - data[0])
            stalls = sum(d > frame + 1 for d in spacing)
            print(f"TX {rate:.3%} of line rate, {stalls} gaps, max spacing {max(spacing)}")
            spare = measure(tag, "TX", data[0] - frame, data[-1])
            if not rx:
                require(rate >= 0.95 and spare >= 0.25, "Write missed line rate or spare CPU goal")
        if rx:
            # The host starts on the end of the prompt or the 64th TX character.
            start = stops[len(tag) - 1 + (BLOCK if tx and not echo else 0)]
            end = start + SIZE * frame
            arrivals = window("rx_push", a, b)
            require(
                len(arrivals) == SIZE and start < arrivals[0] < arrivals[-1] < end,
                "Input outside RX window",
            )
            require(
                len(window("rx_pop", a, b)) == SIZE and window("probe_read", a, joined),
                "Reader made no progress",
            )
            measure(tag, "RX", start, end)
            if tx:
                # Two bursts at the edges are not sustained duplex.
                concurrent = window("tx_end", start + 1, end + 1)
                longest = max(gaps([start, *concurrent, end]))
                print(f"{len(concurrent)} simultaneous TX completions, longest stall {longest}")
                require(longest < (end - start) // 4, "TX starved during RX")
