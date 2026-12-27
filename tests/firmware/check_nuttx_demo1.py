"""Validate and measure NuttX DEMO1 at TP1 fence returns in cached RTL."""

import csv
import json
from pathlib import Path
import re
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim/arty_game"))
from benchmark_receipt import file_digest
from check_nuttx_boot import check_image, registers, require
from check_nuttx_doom import READY
from check_nuttx_doom_rtl import check_serial, draw_code, renderer_fence
from check_nuttx_nsh import EOL, PROMPT, greeting
from check_nuttx_serial import run_script, script_text
import frame_times
import tp1_profile as tp


def fence_marker(objdump, image):
    code = draw_code(objdump, image)
    hits = re.findall(r"^([0-9a-f]+):\s+jal\s+r1, [^\n]+<tp_fence>$", code, re.M)
    require(len(hits) == 1, "Expected one TP1 fence in DG_DrawFrame")
    return int(hits[0], 16) + 4


def check_ticks(rows, trace, hz, held):
    # Each complete 100 Hz period during play must have one input read.
    # The last period can end early at the frame stop or task exit.
    period = hz // 100
    deadlines = [int(r["count"]) for r in rows if r["event"] == "deadline"]
    last = max(int(r["count"]) for r in rows if r["event"] == "frame")
    samples = [int(t) for t in re.findall(rf"^pins read \d+ (\d+) {held}$", trace, re.M)]
    require(deadlines and len(samples) >= 2, "Missing timer or button trace")
    require(trace.count("pins read ") == len(samples), "Unexpected input levels")
    require(
        deadlines == list(range(deadlines[0], deadlines[-1] + 1, period)), "Timer deadline skipped"
    )
    require(deadlines[-1] + period > last, "Timer stopped before final draw")
    require(len(deadlines) - len(samples) in (0, 1), "Wrong input read count")
    for due, sample in zip(deadlines, samples):
        require(due <= sample < due + period, f"Missed input deadline at {due}")
    gaps = [b - a for a, b in zip(samples, samples[1:])]
    print(
        f"{len(samples)} button reads, longest gap {max(gaps)} clocks, "
        f"{sum(g * 1000 > 11 * hz for g in gaps)} gaps above 11 ms"
    )


def check_frames(rows, metrics, marker, origin, expected, regs):
    hz = regs["IRQ_TIMER_HZ"]
    frames = [r for r in rows if r["event"] == "frame"]
    require(len(frames) == len(expected), f"Unexpected number of pictures {len(frames)}")
    samples = []
    intervals = []
    with metrics.open() as source:
        data = csv.reader(source, strict=True)
        require(next(data, None) == list(tp.Metrics._fields), "Unexpected TP1 profile header")
        for n, (r, fields, digest) in enumerate(zip(frames, data, expected, strict=True), 1):
            require(int(r["value"]) == digest, f"Native digest mismatch at frame {n}")
            m = tp.Metrics(*map(int, fields))
            require(
                int(r["pc"]) == marker
                and (m.frame, m.cpu, m.retired) == (n, int(r["count"]) + origin, int(r["retired"])),
                f"Fence and profile disagree at frame {n}",
            )
            if samples:
                delta = tp.difference(samples[-1], m)
                tp.check_interval(n, delta)
                require(
                    delta.retired > 0 and not (delta.present_wait or delta.present_copy),
                    "Bad interval",
                )
                for span in (delta, tp.difference(samples[0], m)):
                    require(abs(span.gfx * 13 - span.cpu * 5) <= 13, f"Graphics clock drift at {n}")
                intervals.append(frame_times.Interval(n, delta.cpu, delta.retired, delta.cpu))
            samples.append(m)
    first, last = (int(r["count"]) for r in (frames[0], frames[-1]))
    traps = [r for r in rows if r["event"] == "trap" and first < int(r["count"]) <= last]
    require(
        traps and all(int(r["value"]) == 0x8000000B for r in traps),
        "Expected only timer interrupts during replay",
    )
    print(f"Verified {len(frames)} native digests, {len(traps)} interrupts between fences")
    delays = [int(r["count"]) - int(r["deadline"]) for r in traps]
    require(min(delays) >= 0, "Unexpected interrupt before timer deadline")
    room = (
        (regs["IRQ_UART_RX_DEPTH"] - regs["IRQ_UART_RX_TRIGGER"])
        * 10
        * regs["IRQ_UART_CLKS_PER_BIT"]
    )
    print(
        f"Worst timer deadline to trap {max(delays)} clocks, "
        f"{sum(d > room for d in delays)} above RX headroom of {room}"
    )
    frame_times.summarize(intervals, hz, "TP1 fence returns", cpu_boundary="TP1 fence returns")
    tp.summarize(tp.difference(samples[0], samples[-1]))
    print("Late frames", [i.frame for i in intervals if i.clocks * 35 > hz])
    return intervals


def capture(simulator, image, out, pcs, marker, dialog, stop, short, held):
    out.parent.mkdir(exist_ok=True)
    levels = out.with_suffix(".pins")
    levels.write_text(f"initial {held}\n")
    metrics = out.with_suffix(".profile.csv")
    command = [
        simulator,
        "--console",
        image,
        "--preload",
        "--pins",
        levels,
        *stop,
        "--cycles",
        "500000000" if short else "9000000000",
        "--profile-pc",
        f"{marker:x}",
        metrics,
    ]
    if "IRQ_ETHERNET_RX" in registers(image):
        command[1:1] = ["--wire", out.with_suffix(".mii")]
    log = out.with_suffix(".log")
    sha = file_digest(image)
    print(
        f"Cached RTL simulation, {out.name} DEMO1, guest {sha}, fence {marker:x}, log {log}",
        flush=True,
    )
    with log.open("wb") as stream:
        uart, rows = run_script(out, command, pcs, dialog, diagnostics=stream, frame_pc=marker)
    out.with_suffix(".uart").write_bytes(uart)
    require(file_digest(image) == sha, "Game image changed during simulation")
    return uart, rows


def run(version, objdump, binary, simulator, hashes, pins, length, held):
    image = Path(binary)
    regs = registers(image)
    hz = regs["IRQ_TIMER_HZ"]
    short = length == "short"
    require(
        length in ("short", "full") and hz == 65_000_000,
        "Unexpected replay configuration",
    )
    reference = Path(hashes)
    require(
        file_digest(reference) == json.loads(Path(pins).read_text())["native"]["hashes.bin"],
        "Changed native stream",
    )
    expected = struct.unpack("<5026I", reference.read_bytes())
    symbols = check_image(objdump, image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
    marker = fence_marker(objdump, image)
    startup = ["doom_stack_start", "__wrap_doom_run"]
    draw = ["DG_DrawFrame", "tp_fence", "marker"]
    finish = ["doom_release", "doom_stack_intact"]
    pcs = {symbols[name]: name for name in [*startup, *draw[:-1], *finish, "I_Error"]}
    pcs[marker] = "marker"

    out = image.parent / "demo1" / (length + "-idle" if held else length)
    commands = [b"doom"]
    if short:
        expected = expected[:256]
        stop = ["--stop-after-frames", str(len(expected))]
    else:
        commands += [b"echo $?", b"dmesg", b"echo ShellBack"]
        stop = ["--stop-on-line", "ShellBack\r"]
    dialog = script_text([(PROMPT, cmd + b"\r") for cmd in commands])
    uart, rows = capture(simulator, image, out, pcs, marker, dialog, stop, short, held)
    metrics = out.with_suffix(".profile.csv")
    log = out.with_suffix(".log")
    check_serial(rows, regs, dialog, uart, complete_tx=short)
    if "ETHERNET_BASE" in regs:
        daemon = re.match(rb"telnetd \[\d+:\d+\]\r\n", uart)
        require(daemon, "Missing Ethernet daemon")
        uart = uart[daemon.end() :]
    require(
        uart.startswith(greeting(version.encode()) + PROMPT + b"doom" + EOL), "Missing NSH launch"
    )
    tail = READY
    if not short:
        tail += PROMPT + b"echo $?" + EOL + b"0" + EOL + PROMPT + b"dmesg" + EOL
        tail += PROMPT + b"echo ShellBack" + EOL + b"ShellBack" + EOL
    require(uart.endswith(tail), "Wrong DEMO1 status or shell response")
    calls = []
    for r in rows:
        if r["event"] == "retire":
            call = pcs[int(r["pc"])]
            if not renderer_fence(call, calls):
                calls.append(call)
    require(
        calls == startup + draw * len(expected) + ([] if short else finish),
        "Unexpected game lifetime or draw sequence",
    )
    trace = log.read_text()
    require(trace.count("DDR preloaded, upload skipped") == 1, "Expected preloaded DDR")
    (origin,) = re.findall(r"^pins epoch (\d+)$", trace, re.M)
    intervals = check_frames(rows, metrics, marker, int(origin), expected, regs)
    check_ticks(rows, trace, hz, held)
    if "IRQ_ETHERNET_RX" in regs:
        import stream_wire

        # A short run stops exactly at the last fence, before PRESENT.
        stream_wire.verify(
            out.with_suffix(".mii"),
            reference.with_name("palettes.bin"),
            json.loads(Path(pins).read_text())["native"]["palettes.bin"],
            expected[:1] if held else expected[:-1] if short else expected,
        )

    return intervals


def compare(idle, active, hz):
    pairs = list(zip(idle, active, strict=True))
    require(all(a.frame == b.frame for a, b in pairs), "Mismatched frames")
    ticks = sum(b.clocks - a.clocks for a, b in pairs)
    retired = sum(b.retired - a.retired for a, b in pairs)
    late = [a.frame for a, b in pairs if a.clocks * 35 <= hz < b.clocks * 35]
    print(
        f"Simulated video delta over {len(pairs)} intervals: {ticks:+,} clocks, "
        f"{retired:+,} retired ({ticks / len(pairs):+.2f} clocks and "
        f"{retired / len(pairs):+.2f} instructions per frame)"
    )
    print("Newly late frames", late)


def main(version, objdump, binary, simulator, hashes, pins, length):
    args = version, objdump, binary, simulator, hashes, pins, length
    regs = registers(Path(binary))
    if "IRQ_ETHERNET_RX" not in regs:
        run(*args, 0)
        return

    # Both runs use the same link, simulated SoC and ROM. Only the
    # debounced test switch differs after the common warm-up frame.
    def identity():
        return tuple(file_digest(Path(path)) for path in (binary, simulator, "boot.mem"))

    original = identity()
    idle = run(*args, 1)
    require(identity() == original, "Replay inputs changed after idle run")
    active = run(*args, 0)
    require(identity() == original, "Replay inputs changed after video run")
    compare(idle, active, regs["IRQ_TIMER_HZ"])


if __name__ == "__main__":
    main(*sys.argv[1:])
