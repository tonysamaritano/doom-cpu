"""Check raw pin timing against the accepted reads and the guest's UART echo."""

import csv
import re
import subprocess
import sys
from pathlib import Path

PROMPT = b"PLAY\r\n"


def observations(log, initial, sections):
    rows = [line.split() for line in log.splitlines() if line.startswith(b"pins ")]

    def records(kind):
        return [tuple(map(int, row[2:])) for row in rows if row[1] == kind]

    epochs = [t for (t,) in records(b"epoch")]
    origins = [t for t, _ in records(b"origin")]
    if records(b"origin") != list(zip(origins, range(1, len(sections) + 1), strict=True)):
        raise ValueError("Wrong section order")
    edges = [(0, initial)]
    for origin, changes in zip(origins, sections, strict=True):
        if origin < edges[-1][0]:
            raise ValueError("Early prompt")
        edges.extend((origin + offset, mask) for offset, mask in changes)
    if edges != records(b"edge"):
        raise ValueError("Missing or mistimed drive edge")
    reads = records(b"read")
    for clock, count, word in reads:
        if clock - count != max(epoch for epoch in epochs if epoch <= clock):
            raise ValueError("Read clock differs from the hardware timer")
        # Acceptance is on the next rising edge. Two stages cross after reset.
        expected = 0 if count < 2 else next(mask for t, mask in reversed(edges) if t < clock)
        if word != expected:
            raise ValueError(f"Read at COUNT {count} returned {word}, expected {expected}")
    return epochs, origins, reads


def check(engine, simulator, image):
    base = image.with_suffix(f".{engine}.pins")
    dialog, events = Path(f"{base}.dialog"), Path(f"{base}.csv")
    regs = dict(re.findall(r"#define (\w+) \((\d+)\)", image.with_name("soc.h").read_text()))
    bit = int(regs["IRQ_UART_CLKS_PER_BIT"])
    fill = b"x" * (int(regs["IRQ_UART_TX_DEPTH"]) + 3)
    functional = engine == "functional"
    if functional:
        command = [simulator, "--profile", "rd32imd-console"]
        limit = ["--max-steps", "600000", image]
    else:
        command = [simulator, "--console", image]
        limit = ["--cycles", "3000000"]

    def run(text, extra=(), error=None):
        options = []
        if text is not None:
            base.write_text(text)
            options = ["--pins", base]
        args = [*command, *options, *extra, "--stop-on-line", "OK", *limit]
        result = subprocess.run(args, check=False, capture_output=True, timeout=12)
        if error:
            if result.returncode != 1 or error not in result.stderr:
                raise ValueError(f"Expected {error!r}, got {result.stderr!r}")
        elif result.returncode:
            raise ValueError(result.stderr)
        return result

    def replay(initial, sections, reboot=False):
        text = f"initial {initial}\n"
        for changes in sections:
            text += f"after {PROMPT.hex()}\n"
            text += "".join(f"{offset} {mask}\n" for offset, mask in changes)
        extra = []
        if reboot:
            dialog.write_text(f"{PROMPT.hex()} reset\n")
            extra = ["--dialog", dialog, "--events", events, f"{int(regs['ROM0_BASE']):x}"]
        result = run(text, extra)
        epochs, origins, reads = observations(result.stderr, initial, sections)
        if len(reads) != 25 + reboot or len(epochs) != 1 + reboot:
            raise ValueError("Missing accepted read or reset")
        words = [word for _, _, word in reads]
        echo = iter(word.to_bytes(2, "little") for word in words)
        expected = next(echo) + PROMPT if reboot else b""
        expected += next(echo)
        for _ in range(2):
            expected += PROMPT + fill + b"".join(next(echo) for _ in range(12))
        if result.stdout != expected + b"\nOK\n":
            raise ValueError("Guest echo differs from the bus")
        return epochs, origins, reads

    plain = run(None)
    released = run("initial 0\n")
    timing = [row for row in released.stderr.splitlines() if not row.startswith(b"pins ")]
    if released.stdout != plain.stdout or timing != plain.stderr.splitlines():
        raise ValueError("Tracing released pins changed the guest or runner timing")
    shared = [[(1, 5), (2, 0), (33, 11), (720, 19), (15000, 12)], [(1, 4), (800, 10), (15000, 9)]]
    _, origins, reads = replay(256, shared)
    if [word for _, _, word in reads] != [256] + [19] * 5 + [12] * 7 + [10] * 5 + [9] * 7:
        raise ValueError("Unexpected shared samples across blocking stores")
    if functional:
        # The next instruction stores the first byte. Each byte takes a
        # shifter load and ten bit periods. The FIFO never empties here.
        start = reads[0][0] + 1
        period = 1 + 10 * bit
        first = start + (2 + len(PROMPT)) * period
        second = first + (len(fill) + 24 + len(PROMPT)) * period
        if origins != [first, second]:
            raise ValueError("Prompt origin differs from serial device time")

    # Probe this runner's own sample edges. Walk the nine bits exactly on
    # the first nine samples, then deliberately miss by one in each direction.
    sections = []
    for index, origin in enumerate(origins):
        changes = []
        for i in range(12):
            clock = reads[1 + 12 * index + i][0]
            edge = clock - origin - 1 + (0 if i < 9 else (-1 if i == 9 else 1))
            changes.extend([(edge, 1 << (i % 9)), (edge + 1, 0)])
        sections.append(changes)
    _, again, pulses = replay(0, sections)
    if again != origins or [t for t, _, _ in pulses] != [t for t, _, _ in reads]:
        raise ValueError("Input levels changed sampling times")
    if [v for _, _, v in pulses] != [0] + ([1 << i for i in range(9)] + [0] * 3) * 2:
        raise ValueError("One-clock pulse missed or leaked")

    run("initial 512\n", error=b"Pin mask out of range")
    run("initial 0\nafter 504c41590a\n1 5\n", error=b"Incomplete pin script")
    run("initial 0\nafter 4f4b0a\n1 5\n", error=b"Incomplete pin script")
    run("initial 0\nafter 50\n18446744073709551615 1\n", error=b"Pin script edge overflow")
    if functional:
        return

    # Start a section, cross reset and keep driving during the fresh upload.
    half = bit - bit // 2
    epochs, origins, reads = replay(17, [[(1, 256), (half + 1, 267), (bit, 420)], [(1, 32)]], True)
    if [word for _, _, word in reads] != [17, 420] + [32] * 24:
        raise ValueError("Reset lost scheduled changes or rearmed a past match")
    with events.open() as source:
        rows = list(csv.DictReader(source))
    reset = [r for r in rows if r["event"] == "reset"]
    if len(reset) != 1 or int(reset[0]["value"]) != int(regs["IRQ_UART_TX_DEPTH"]):
        raise ValueError("Expected one reset with a full TX queue")
    stops = [int(r["count"]) for r in rows if r["event"] == "tx_end"]
    size = 2 + len(PROMPT)
    for epoch, origin, stop in zip(
        epochs, origins, [stops[size - 1], stops[2 * size - 1]], strict=True
    ):
        if origin != epoch + stop - half:
            raise ValueError("Prompt origin differs from the observed stop bit")
    run("initial 0\nafter 424f4f540a\n1 5\n", ["--dialog", dialog], b"Incomplete pin script")


if __name__ == "__main__":
    check(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
