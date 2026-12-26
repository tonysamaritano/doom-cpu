"""Follow a byte from ROM handoff through the serial upper half and terminal echo."""

import csv
from pathlib import Path
import re
import subprocess
import sys


sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
import nuttx_serial_deadline as sweep
import nuttx_serial_load as load


def registers(image):
    header = image.with_name("soc.h").read_text()
    return {k: int(v) for k, v in re.findall(r"^#define (\w+) \((\d+)\)$", header, re.M)}


def script_text(exchanges):
    return "".join(f"{p.hex() or '-'} {b.hex()}\n" for p, b in exchanges)


def exchange(image, command, pcs, exchanges, expected, queued=b""):
    script = script_text(exchanges)
    sent = b"".join(b for _, b in exchanges)
    return check_wire(image, command, pcs, script, sent, expected, queued)


def run_script(image, command, pcs, text, *, diagnostics=None, frame_pc=None, collect=list):
    rtl = "--console" in command
    script = image.with_suffix(".dialog")
    trace = image.with_suffix(".events.csv")
    script.write_text(text)
    options = ["--dialog", script]
    if rtl:
        options.extend(["--events", trace, ",".join(f"{pc:x}" for pc in pcs)])
    if frame_pc is not None:
        require(rtl and frame_pc in pcs, "A frame marker needs a watched RTL address")
        options.extend(["--frame-pc", f"{frame_pc:x}"])
    index = command.index("--stop-on-line")
    command[index:index] = options
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=diagnostics)
    print(
        repr(result.stdout) if len(result.stdout) < 256 else f"{len(result.stdout)} bytes",
        flush=True,
    )
    result.check_returncode()
    if not rtl:
        return result.stdout, None
    with trace.open() as source:
        return result.stdout, collect(csv.DictReader(source))


def wire_events(rows, accepted, output, queued, *, reset=False):
    def counts(event, data):
        entries = [row for row in rows if row["event"] == event]
        values = bytes(int(row["value"]) for row in entries)
        require(values == data, f"Incorrect {event} sequence")
        return [int(row["count"]) for row in entries]

    counts("tx_push", output + queued)
    pushes, pops = counts("rx_push", accepted), counts("rx_pop", accepted)
    require(all(a < b for a, b in zip(pushes, pops)), "Read before byte arrived")
    # A reset waits for the full stop bit. The final marker stops midway.
    return rows, pushes, pops, counts("tx_end", output if reset else output[:-1])


def check_wire(image, command, pcs, text, accepted, expected, queued=b""):
    output, rows = run_script(image, command, pcs, text)
    if callable(expected):
        expected(output)
    else:
        require(output == expected, "Unexpected serial console output")
    if rows is not None:
        return wire_events(rows, accepted, output, queued)


def dialog(image, command, pcs, exchanges, expected, queued=b""):
    trace = exchange(image, command, pcs, exchanges, expected, queued)
    if trace is None:
        return
    rows, pushes, pops, ends = trace
    regs = registers(image)
    check_bursts(regs, pushes, pops, [burst for _, burst in exchanges])
    return rows, ends, 10 * regs["IRQ_UART_CLKS_PER_BIT"]


def check_bursts(regs, pushes, pops, bursts):
    start = 0
    for burst in bursts:
        end = start + len(burst)
        gap, latency = sweep.receive_gaps(regs, pushes[start:end], pops[start:end])
        print(
            f"RTL {len(burst)} bytes, maximum service gap {gap}, interrupt to read {latency} clocks"
        )
        start = end
    require(start == len(pushes) == len(pops), "Wrong receive burst lengths")


def check_deadline(image, symbols, command):
    regs = registers(image)
    pcs = [symbols[name] for name in sweep.MARKERS]
    exchanges = [(b">", bytes(range(regs["IRQ_UART_RX_DEPTH"])))] * sweep.SAMPLES
    burst = bytes(ord("a") + i % 26 for i in range(256))
    expected = b">" * sweep.SAMPLES + burst * sweep.SAMPLES + b"\nOK\n"
    trace = exchange(image, command, pcs, exchanges, expected)
    if trace is not None:
        sweep.check(trace, regs, symbols, len(burst))


def check(image, symbols, command):
    # Distinct printable bytes expose swaps and repeats across the FIFO wrap.
    early = bytes(range(ord("!"), ord("!") + 79)) + b"\r"
    prompt = b"rd> "
    expected = early + b"\n" + prompt + b"ping\r\npong\r\nOK\n"
    dialog(image, command, [symbols["_start"]], [(b"", early), (prompt, b"ping\r")], expected)


def marker_times(rows, pcs):
    retired = [r for r in rows if r["event"] == "retire"]
    require([int(r["pc"]) for r in retired] == pcs, "Missing or repeated serial marker")
    return [int(r["count"]) for r in retired]


def check_errors(image, symbols, command):
    regs = registers(image)
    full = bytes(i & 255 for i in range(regs["IRQ_UART_RX_DEPTH"]))
    pcs = [symbols[key] for key in ("fifo_release", "reader_wait", "reader_done")]
    script = (
        f"{b'frame'.hex()} ff bad-stop\n{b'next'.hex()} a5\n"
        f"{b'fill'.hex()} {full.hex()}ee\n{b'next'.hex()} 5a\n"
        f"{b'wait'.hex()} 00 bad-stop\n{b'wake'.hex()} 7e\n"
    )
    accepted = b"\xa5" + full + b"\x5a\x7e"
    expected = b"framenextfillnextwaitwake\nOK\n"
    trace = check_wire(image, command, pcs, script, accepted, expected)
    if trace is None:
        return
    rows, pushes, pops, ends = trace
    release, wait, done = marker_times(rows, pcs)
    period = 10 * regs["IRQ_UART_CLKS_PER_BIT"]
    last = len(full)
    require(pushes[last] + period < release < pops[1], "FIFO drained before overflow")
    require(
        pops[-2] < wait < ends[expected.index(b"wait")] < pushes[-1] < pops[-1] < done,
        "Read did not span the framing error and recovery",
    )
    # Only the deliberate overrun runs with RX masked. Start its service
    # budget at release, as in the scheduler backlog test.
    sweep.receive_gaps(regs, pushes[:1], pops[:1])
    gap, _ = sweep.receive_gaps(regs, pushes[1 : last + 1], pops[1 : last + 1], release)
    for i in range(last + 1, len(pushes)):
        sweep.receive_gaps(regs, [pushes[i]], [pops[i]])
    print(f"RTL retained {len(full)} bytes through overflow, maximum service gap {gap}")


def check_refill(rows, symbols, start, stop):
    # Require a real refill inside the last tcdrain, before the last
    # stop bit. A transfer completed entirely by write would miss this.
    draining = interrupt = False
    for row in rows:
        if not start < int(row["count"]) < stop:
            continue
        if row["event"] == "trap":
            interrupt = int(row["value"]) == 0x8000000B
        elif row["event"] == "resume":
            interrupt = False
        elif row["event"] == "retire":
            pc = int(row["pc"])
            if pc == symbols["tcdrain"]:
                draining = True
            elif draining and interrupt and pc == symbols["uart_xmitchars"]:
                return
    sys.exit("No interrupt refill during tcdrain")


def check_driver(image, symbols, command):
    depth = registers(image)["IRQ_UART_TX_DEPTH"]
    burst = bytes(ord("!") + i for i in range(2 * depth)) + b"\n"
    full = burst[: depth + 1]
    expected = b"?g\r\nbatchABC" + full + b"DE\n" + burst + b"heldIRQ\nOK\n"
    markers = ("empty_one", "empty_pair", "empty_full", "drained", "drained_refill")
    pcs = [symbols[name] for name in markers]
    functions = [symbols["tcdrain"], symbols["uart_xmitchars"]]
    held = bytes(range(32))
    exchanges = [(b"?", b"g\r"), (b"batch", bytes(range(64))), (b"held", held)]
    trace = dialog(image, command, pcs + functions, exchanges, expected)
    if trace is None:
        return
    rows, ends, period = trace
    # A shorter batch would let a broken polling loop escape this test.
    reads = [i for i, row in enumerate(rows) if row["event"] == "rx_pop"]
    writes = [i for i, row in enumerate(rows) if row["event"] == "tx_push"]
    report = expected.index(b"IRQ\n")
    require(
        reads[-1] < writes[report]
        and not any(
            r["event"] in ("trap", "resume") for r in rows[reads[-len(held)] : writes[report + 3]]
        ),
        "Expected the entire held burst and polled report in the same interrupt",
    )
    times = marker_times([r for r in rows if int(r["pc"]) not in functions], pcs)
    pair = expected.index(b"BC")
    final = pair + 1 + len(full)
    for i in [pair, *range(pair + 2, final)]:
        require(ends[i + 1] - ends[i] == period + 1, "Expected back-to-back frames")
    last_stop = expected.index(b"\nheld")
    check_refill(rows, symbols, times[-2], ends[last_stop])
    stops = (pair - 1, pair + 1, final, last_stop - len(burst), last_stop)
    for name, time, last in zip(markers, times, stops, strict=True):
        delay = time - ends[last]
        print(f"RTL {name} marker {delay} clocks after stop")
        require(delay >= 0, f"{name} before final stop bit")
        if name.startswith("empty_"):
            require(delay < 2 * period, "Excessive lower-half drain delay")
        else:
            # The upper half polls with a 1 ms sleep. On a 100 Hz kernel
            # that can span two tick boundaries depending on the phase.
            ticks = sum(
                r["event"] == "deadline" and ends[last] < int(r["count"]) <= time for r in rows
            )
            require(ticks <= 2, "Excessive tcdrain wakeup delay")


def check_ring(image, symbols, command):
    full = bytes(range(255))
    over = bytes(range(255, 0, -1)) + bytes(range(17))
    exchanges = [(b"fill", full), (b"more", over), (b"next", b"\xa5")]
    pcs = [symbols[name] for name in ("log_begin", "log_end", "ring_reader")]
    trace = dialog(image, command, pcs, exchanges, b"fillmorenext\nOK\n")
    if trace is None:
        return
    rows, _, _ = trace
    begin, end, first, second = marker_times(rows, pcs + [pcs[-1]])
    pops = [int(r["count"]) for r in rows if r["event"] == "rx_pop"]
    require(pops[len(full) - 1] < first < pops[len(full)], "First read outside hold window")
    require(pops[-2] < second < pops[-1], "Second read outside hold window")
    active = sum(begin < t < end for t in pops)
    require(active > 0 and pops[0] < begin < pops[len(full) - 1], "No RX during log write")
    print(f"RTL 300-character log took {end - begin} clocks with {active} RX reads")


if __name__ == "__main__":
    name, version, base, size, objdump, path, *command = sys.argv[1:]
    image = Path(path)
    symbols = check_image(objdump, image, int(base, 0), int(size, 0))
    if name == "serial-registration":
        output = subprocess.check_output(command)
        require(output == b"Console registration failed\n", "Missing registration failure")
    elif name == "serial-driver":
        check_driver(image, symbols, command)
    elif name == "serial-errors":
        check_errors(image, symbols, command)
    elif name == "serial-deadline":
        check_deadline(image, symbols, command)
    elif name == "serial-load":
        pcs = [symbols[key] for key in load.MARKERS]
        trace = dialog(image, command, pcs, load.EXCHANGES, load.report)
        if trace is not None:
            load.check(trace[0], registers(image), symbols)
    elif name == "serial-ring":
        check_ring(image, symbols, command)
    else:
        if name == "serial-large":
            require(
                symbols["__heap_start"] - symbols["__bss_start"] >= 16 * 1024, "Missing extra BSS"
            )
        check(image, symbols, command)
