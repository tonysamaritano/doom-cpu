"""Measure real kernel scheduling from cached RTL events, in CPU clocks."""

import csv
from statistics import median
from types import SimpleNamespace


def observe(name, command, image, symbols):
    pcs = [pc for label, pc in symbols.items() if label.startswith("bench_")]
    if name == "boot-handoff":
        pcs.extend((symbols["sem_post"], symbols["rd32_switch"], symbols["rd32_switch"] + 4))
    trace = image.with_suffix(".events.csv")
    trace.write_text("")
    index = command.index("--stop-on-line")
    command[index:index] = ["--events", trace, ",".join(f"{pc:x}" for pc in pcs)]
    return trace


def check(name, trace, symbols, objdump, image):
    if name == "boot-handoff":
        handoffs(trace, symbols)
    else:
        import nuttx_latency

        nuttx_latency.check(name, list(read_events(trace)), symbols, objdump, image)


def read_events(trace):
    with trace.open() as source:
        for row in csv.DictReader(source):
            yield SimpleNamespace(**{k: v if k == "event" else int(v) for k, v in row.items()})


def issued_before(events, pc, end):
    # A wrong-path issue may disappear. Match only the last issue before
    # the corresponding retirement or exception, never one in the handler.
    for row in reversed(events[:end]):
        if row.event == "issue" and row.pc == pc:
            return row
    raise ValueError(f"No matching issue at {pc:#x}")


def handoff(events, symbols):
    post_pc = symbols["sem_post"]
    switch_pc = symbols["rd32_switch"]
    [post_index] = [i for i, e in enumerate(events) if e.event == "retire" and e.pc == post_pc]
    [trap_index] = [i for i, e in enumerate(events) if e.event == "trap" and e.value == 2]
    traps = [e.value for e in events if e.event == "trap"]
    if any(cause not in (2, 0x8000000B) for cause in traps):
        raise ValueError("Unexpected fault during handoff")
    resume = next(e for e in events[trap_index + 1 :] if e.event == "resume")
    post = issued_before(events, post_pc, post_index)
    switch = issued_before(events, switch_pc, trap_index)
    trap = events[trap_index]
    received = events[-1]
    if trap.pc != switch_pc or resume.pc != switch_pc + 4:
        raise ValueError("Expected a voluntary handoff to the waiter's saved PC")
    [retire] = [e for e in events if e.event == "retire" and e.pc == resume.pc]
    if trap.count - switch.count != 4 or resume.count != retire.count:
        raise ValueError("Unexpected trap or resume edge")
    if (
        not post.count
        < events[post_index].count
        < switch.count
        < trap.count
        < resume.count
        < received.count
    ):
        raise ValueError("Handoff events out of order")
    return {
        "irqs": len(traps) - 1,
        "post": post.count,
        "switch": switch.count,
        "trap": trap.count,
        "resume": resume.count,
        "received": received.count,
        "switch_clocks": resume.count - switch.count,
        "post_clocks": resume.count - post.count,
        "caller_clocks": received.count - post.count,
        "reads": resume.ddr_reads - switch.ddr_reads,
    }


def handoffs(trace, symbols):
    phases = {
        symbols[f"bench_{phase}"]: phase for phase in ("warm", "data", "instructions", "both")
    }
    samples = []
    window = []
    for event in read_events(trace):
        if event.event == "retire" and event.pc in phases:
            if window:
                raise ValueError("Missing semaphore wakeup")
            window.append(event)
        elif window:
            window.append(event)
            if event.event == "retire" and event.pc == symbols["bench_received"]:
                samples.append({"phase": phases[window[0].pc], **handoff(window, symbols)})
                window = []
    if window or [s["phase"] for s in samples] != [p for p in phases.values() for _ in range(32)]:
        raise ValueError("Expected 32 handoffs per cache condition")
    with trace.with_name("handoffs.csv").open("w") as output:
        writer = csv.DictWriter(output, fieldnames=samples[0])
        writer.writeheader()
        writer.writerows(samples)
    reads = {}
    for phase in phases.values():
        rows = [s for s in samples if s["phase"] == phase]
        clean = [s for s in rows if not s["irqs"]]
        if not clean:
            raise ValueError(f"No uninterrupted {phase} handoff")
        reads[phase] = median(s["reads"] for s in clean)
        worst = max(s["switch_clocks"] for s in clean)
        goal = "met" if worst < 1000 else "missed"
        print(
            f"Cached RTL {phase} switch goal <1000 clocks {goal}, {len(rows) - len(clean)} interrupted"
        )
        for key in ("switch_clocks", "post_clocks", "caller_clocks", "reads"):
            values = [s[key] for s in clean]
            print(
                f"  {key} n={len(values)} min={min(values)} median={median(values)} max={max(values)}"
            )
        # Only displacement of both caches still misses the switch budget.
        if phase != "both" and worst >= 1000:
            raise ValueError(f"{phase} switch took {worst} clocks, expected fewer than 1000")
    # Check that both sweeps actually evicted lines used in the switch.
    for phase in ("data", "instructions"):
        if not reads["warm"] < reads[phase] < reads["both"]:
            raise ValueError(f"No distinct {phase} displacement in DDR traffic")
