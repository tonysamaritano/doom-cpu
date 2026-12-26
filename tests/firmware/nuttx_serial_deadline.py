"""Sweep a full UART queue across the real scheduler tick in cached RTL."""

from bisect import bisect_left
from collections import defaultdict

from check_nuttx_boot import require


SAMPLES = 32
MARKERS = (
    "sweep_release",
    "sweep_done",
    "sweep_received",
    "sweep_sent",
    "uart_recvchars",
    "uart_xmitchars",
    "nxsched_switch_context",
)


def receive_gaps(regs, arrivals, reads, release=None):
    """Bound a continuous burst from first arrival and from the interrupt level."""
    period = 10 * regs["IRQ_UART_CLKS_PER_BIT"]
    depth = regs["IRQ_UART_RX_DEPTH"]
    trigger = regs["IRQ_UART_RX_TRIGGER"]
    require(all(b - a == period for a, b in zip(arrivals, arrivals[1:])), "Wrong RX rate")
    previous = arrivals[0] if release is None else release
    timeout = arrivals[-1] + 2 * period
    gap = latency = 0
    for index, read in enumerate(reads):
        require(read > previous, "Out-of-order RX service")
        gap = max(gap, read - previous)
        # After index pops the next threshold needs index + trigger
        # arrivals. A shorter tail signals after two idle characters.
        threshold = index + trigger - 1
        due = arrivals[threshold] if threshold < len(arrivals) else timeout
        latency = max(latency, read - max(previous, due))
        previous = read
    require(gap < (depth - 1) * period, "UART service gap outside receive budget")
    require(latency < (depth - trigger) * period, "UART interrupt service outside receive budget")
    return gap, latency


def check(trace, regs, symbols, burst):
    rows, pushes, pops, stops = trace
    names = {symbols[name]: name for name in MARKERS}
    high = regs["IRQ_TIMER_BASE"] + regs["IRQ_TIMER_COUNT_HI"]
    times = defaultdict(list)
    serviced = None
    for row in rows:
        event = row["event"]
        if event == "trap":
            serviced = 0
        elif event == "resume":
            serviced = None
        elif event in ("rx_pop", "tx_push"):
            require(serviced is not None, "Expected interrupt-driven UART service")
            serviced += 1
            require(serviced <= 32, "Exceeded serial service budget in one trap")
        if event == "retire":
            event = names[int(row["pc"])]
        if event == "read" and int(row["value"]) == high:
            event = "high"
        times[event].append(int(row["count"]))

    def following(event, start):
        counts = times[event]
        index = bisect_left(counts, start)
        require(index < len(counts), f"Missing {event} after {start}")
        return counts[index]

    # The initial tick establishes phase. Each release then targets a
    # distinct real deadline. Only the tick handler reads COUNT high.
    period = regs["IRQ_TIMER_HZ"] // 100
    deadlines = times["deadline"]
    require(len(deadlines) == 1 + 2 * SAMPLES, "Incorrect tick count")
    require(all(b - a == period for a, b in zip(deadlines, deadlines[1:])), "Tick drift")
    require(len(times["high"]) == 2 * len(deadlines), "Missing COUNT sample")
    releases = times["sweep_release"]
    require(len(releases) == len(times["sweep_done"]) == 2 * SAMPLES, "Missing serial trial")

    depth = regs["IRQ_UART_RX_DEPTH"]
    for receive in (True, False):
        handler = "uart_recvchars" if receive else "uart_xmitchars"
        ready = times["sweep_received" if receive else "sweep_sent"]
        require(len(ready) == SAMPLES, "Missing serial wakeup")
        delays = []
        overlaps = 0
        for i, completion in enumerate(ready):
            j = i if receive else SAMPLES + i
            start, due = releases[j], deadlines[j + 1]
            lead = due - start
            require(i * 256 < lead <= (i + 1) * 256, "Missed release phase")
            service = following(handler, start)
            switch = following("nxsched_switch_context", start)
            require(
                start < service < switch < completion < times["sweep_done"][j],
                "Expected interrupt service to wake a blocked task",
            )
            overlaps += service < due < switch
            if receive:
                # RX alone is deliberately masked until the FIFO is full.
                # Keep the normal active-reader service bound after release.
                a, b = i * depth, (i + 1) * depth
                require(
                    pushes[b - 1] < start < pops[a] and pops[b - 1] < completion,
                    "Did not release a full RX queue",
                )
                receive_gaps(regs, pushes[a:b], pops[a:b], release=start)
            else:
                first = SAMPLES + i * burst
                require(stops[first - 1] < start < stops[first], "TX escaped before release")
            delays.append(following("high", due) - due)

        print(
            f"RTL {handler} crossed {overlaps} deadlines, worst COUNT latency {max(delays)} clocks"
        )
        require(overlaps >= SAMPLES // 2, "Insufficient deadline overlap")
        require(max(delays) <= period // 100, f"{handler} delayed the tick by more than 1%")
