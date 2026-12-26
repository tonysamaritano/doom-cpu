"""Measure the periodic tick and interrupt latency in cached RTL."""

import csv
import re
from statistics import median
import subprocess

LATENCY_LIMIT = 1000


def windows(events, starts, stop):
    first = None
    for index, row in enumerate(events):
        if row.event != "retire":
            continue
        if row.pc in starts:
            if first is not None:
                raise ValueError("Missing end marker")
            first = index
        if row.pc == stop:
            if first is None:
                raise ValueError("Missing start marker")
            yield events[first : index + 1]
            first = None
    if first is not None:
        raise ValueError("Incomplete measurement")


def ticks(phase, rows, regs, period):
    # No rollover in this short run. The dispatcher reads PENDING and ENABLE,
    # then the tick handler samples COUNT high, low, high.
    addresses = [
        regs["IRQ_TIMER_BASE"] + regs["IRQ_TIMER_" + word]
        for word in ("PENDING", "ENABLE", "COUNT_HI", "COUNT_LO", "COUNT_HI")
    ]
    events = [e for e in rows if e.event not in ("issue", "retire")]
    samples = []
    expected = rows[0].deadline
    sequence = ["deadline", "trap"] + ["read"] * len(addresses) + ["resume"]
    for i in range(0, len(events), len(sequence)):
        group = events[i : i + len(sequence)]
        if [e.event for e in group] != sequence:
            raise ValueError("Incomplete timer interrupt")
        due, trap, *reads, resume = group
        if trap.value != 0x8000000B or trap.pc != resume.pc:
            raise ValueError("Wrong trap cause or resume PC")
        if [e.value for e in reads] != addresses:
            raise ValueError("Wrong handler read sequence")
        if any(a.count >= b.count for a, b in zip(group, group[1:])):
            raise ValueError("Out-of-order handler samples")
        if due.count != expected or any(e.deadline != expected for e in group[:-1]):
            raise ValueError("Lost or misplaced deadline")
        expected += period
        if resume.deadline != expected:
            raise ValueError("Tick drift")
        latency = reads[2].count - due.count
        if phase != "control" and latency > LATENCY_LIMIT:
            raise ValueError(f"{phase} tick took {latency} clocks to read COUNT")
        samples.append(
            dict(
                phase=phase,
                deadline=due.count,
                waiting=hex(due.pc),
                retiring=due.value,
                trap=trap.count,
                saved_pc=hex(trap.pc),
                first_count=reads[2].count,
                resume=resume.count,
                latency=latency,
                handler_retired=resume.retired - trap.retired,
            )
        )
    if expected <= rows[-1].count:
        raise ValueError("Missing final timer interrupt")
    return samples


def tick_cost(phase, events, symbols, regs, period):
    prefix = "bench_walk_" if phase == "walk" else "bench_"
    warm1, off, warm2, on = windows(events, [symbols[prefix + "begin"]], symbols[prefix + "end"])
    for window in (warm1, off, warm2):
        if any(e.event == "trap" for e in window):
            raise ValueError("Interrupt during warmup or masked work")
    samples = ticks(phase, on, regs, period)
    if len(samples) < 10:
        raise ValueError("Too few scheduler ticks")
    foreground = on[-1].retired - on[0].retired - sum(s["handler_retired"] for s in samples)
    if foreground != off[-1].retired - off[0].retired:
        raise ValueError("Unequal fixed work")
    if phase == "idle" and foreground != 275000 * 24 + 1:
        raise ValueError("Unexpected idle loop length")
    baseline = off[-1].count - off[0].count
    enabled = on[-1].count - on[0].count
    cost = (enabled - baseline) / len(samples)
    reads = on[-1].ddr_reads - on[0].ddr_reads - off[-1].ddr_reads + off[0].ddr_reads
    print(
        f"Cached RTL {phase} off={baseline} on={enabled} clocks, {cost:.1f} per tick "
        f"({100 * cost / period:.3f}%), {reads / len(samples):.1f} extra DDR reads per tick"
    )
    if not 0 < cost < period / 100:
        raise ValueError(f"{phase} tick cost outside the 1% budget")
    return samples


def loaded(events, symbols, regs, period):
    traffic = {}
    for phase in ("hot", "stream"):
        prefix = f"bench_{phase}_"
        [rows] = windows(events, [symbols[prefix + "begin"]], symbols[prefix + "end"])
        samples = ticks(phase, rows, regs, period)
        if len(samples) != 12:
            raise ValueError("Missing memory load ticks")
        traffic[phase] = rows[-1].ddr_reads - rows[0].ddr_reads
        yield phase, samples
    if traffic["stream"] <= traffic["hot"]:
        raise ValueError("Memory stream did not add DDR traffic")

    starts = {symbols["bench_paced"]: "paced", symbols["bench_control"]: "control"}
    bursts = list(windows(events, starts, symbols["bench_done"]))
    if [starts[b[0].pc] for b in bursts] != ["paced"] * 64 + ["control"] * 64:
        raise ValueError("Expected both complete TP1 sweeps")
    for phase in starts.values():
        samples = []
        offsets = []
        for rows in bursts:
            if starts[rows[0].pc] != phase:
                continue
            fences = [
                e.tp1_writes - rows[0].tp1_writes
                for e in rows
                if e.event == "retire" and e.pc == symbols["bench_fence"]
            ]
            expected = [1600, 3200, 4800, 6400] if phase == "paced" else [6400]
            if fences != expected or rows[-1].tp1_writes - rows[0].tp1_writes != 6400:
                raise ValueError("Incorrect TP1 output or fence spacing")
            offsets.append(rows[0].deadline - rows[0].count)
            [sample] = ticks(phase, rows, regs, period)
            samples.append(sample)
        # Target 480 clocks per step. Allow jitter but reject repeats and gaps.
        if offsets[-1] - offsets[0] < 29000 or any(
            not 0 < b - a < 960 for a, b in zip(offsets, offsets[1:])
        ):
            raise ValueError("Insufficient TP1 deadline coverage")
        held = [
            s
            for s in samples
            if int(s["waiting"], 16) == symbols["bench_status"] and not s["retiring"]
        ]
        if phase == "control" and not any(s["trap"] - s["deadline"] > LATENCY_LIMIT for s in held):
            raise ValueError("Unpaced control never delayed a trap behind STATUS")
        yield phase, samples


def check(name, events, symbols, objdump, image):
    header = image.with_name("soc.h").read_text()
    regs = {k: int(v) for k, v in re.findall(r"^#define (\w+) \((\d+)\)$", header, re.M)}
    period = regs["IRQ_TIMER_HZ"] // 100
    code = subprocess.check_output(
        [objdump, "-d", "--no-show-raw-insn", image.with_suffix(".elf")], text=True
    )
    instructions = {int(a, 16): op for a, op in re.findall(r"^([0-9a-f]+):\s+(.+)$", code, re.M)}
    samples = []
    if name == "boot-idle":
        groups = (
            (phase, tick_cost(phase, events, symbols, regs, period)) for phase in ("idle", "walk")
        )
    else:
        groups = loaded(events, symbols, regs, period)
    for phase, rows in groups:
        samples.extend(rows)
        worst = max(rows, key=lambda s: s["latency"])
        values = [s["latency"] for s in rows]
        print(
            f"RTL {phase} latency n={len(values)} min={min(values)} median={median(values)} max={max(values)}"
        )
        print(f"Worst at {worst['waiting']} {instructions[int(worst['waiting'], 16)]}")
    with image.with_name("ticks.csv").open("w") as output:
        writer = csv.DictWriter(output, fieldnames=samples[0])
        writer.writeheader()
        writer.writerows(samples)
