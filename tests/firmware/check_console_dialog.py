"""Check both UART directions concurrently, including binary and repeated prompts."""

import csv
from pathlib import Path
import re
import subprocess
import sys


def check(engine, simulator, image):
    script = image.with_suffix(f".{engine}.dialog")
    options = ["--dialog", script, "--stop-on-line", "OK"]
    if engine == "functional":
        command = [
            simulator,
            "--profile",
            "rd32imd-console",
            *options,
            "--max-steps",
            "1200000",
            image,
        ]
    else:
        command = [simulator, "--console", image, *options, "--cycles", "3000000"]

    def run(text, error=None, events=(), marker="OK", transcript=None):
        script.write_text(text)
        args = command.copy()
        start = args.index("--stop-on-line")
        args[start + 1] = marker
        args[start:start] = events
        result = subprocess.run(args, capture_output=True, timeout=15)
        if error:
            if not result.returncode or error not in result.stderr:
                raise ValueError(f"Expected {error!r}, got {result.stderr!r}")
        elif result.returncode or result.stdout != (expected if transcript is None else transcript):
            raise ValueError(f"Incorrect duplex transcript {result.stdout!r}, {result.stderr!r}")
        return result.stderr

    prompt = b">> "
    up = bytes(range(256))
    down = up[::-1]
    expected = b"U" + prompt + up + prompt + down + b"\nOK\n"
    first = f"- 55\n{prompt.hex()} {up.hex()}\n"
    both = first + f"{prompt.hex()} {down.hex()}\n"
    # Each bad frame must cause exactly one retry and leave no data behind.
    run(
        f"- ff bad-stop\n21 55\n{prompt.hex()} 00 bad-stop\n"
        f"21 {up.hex()}\n{prompt.hex()} {down.hex()}\n",
        transcript=b"!U" + prompt + b"!" + up + prompt + down + b"\nOK\n",
    )
    for invalid in ("55 bad", "00ff bad-stop", "ff bad-stop ", " bad-stop", "reset"):
        run(f"- {invalid}\n", b"Invalid UART dialog")
    for invalid in ("reset bad-stop", "reset ", "reset 55"):
        run(f"55 {invalid}\n", b"Invalid UART dialog")
    # Each marker must ignore the other line ending, even when it comes first.
    for marker, reply in (("OK\r", b"\nOK\nOK\r\n"), ("OK", b"\nOK\r\nOK\n")):
        run(
            f"- 55\n{prompt.hex()} {reply.hex()}\n",
            marker=marker,
            transcript=b"U" + prompt + reply,
        )
    for marker in ("\r", "O\rK", "OK\r\r", "OK\n"):
        run(both, b"Usage", marker=marker)
    run(first + "00 41\n", b"Overlapping UART burst")
    run(both + "1122 55\n", b"Incomplete UART dialog")
    run(both + "4f4b0a 55\n", b"Incomplete UART dialog")
    run(both + "00 1\n", b"Invalid UART dialog")
    run(both + "- 55\n", b"Invalid UART dialog")
    run(
        "- 55\nffff 42\n",
        b"UART marker timed out" if engine == "functional" else b"Console cycle limit reached",
    )
    baseline = run(both)
    # Reset after the echoed U. The prompt should still be in the TX FIFO.
    reboot = "- 55\n55 reset\n" + both
    if engine == "functional":
        run(reboot, b"Invalid UART dialog")
        return

    trace = script.with_suffix(".csv")
    entry = re.search(r"#define ROM0_BASE \((\d+)\)", image.with_name("soc.h").read_text())
    events = ["--events", trace, f"{int(entry[1]):x}"]
    run(first + "00 reset\n", b"Overlapping UART burst")
    restarted = b"U" + expected
    plain = run(reboot, transcript=restarted)
    if run(reboot, events=events, transcript=restarted) != plain:
        raise ValueError("Tracing changed reset timing")
    with trace.open() as source:
        rows = list(csv.DictReader(source))
    resets = [i for i, r in enumerate(rows) if r["event"] == "reset"]
    if len(resets) != 1:
        raise ValueError("Expected one console reset")
    if int(rows[resets[0]]["value"]) != len(prompt):
        raise ValueError("Expected a queued prompt at reset")
    before, after = rows[: resets[0]], rows[resets[0] + 1 :]
    for epoch, output in ((before, b"U"), (after, expected[:-1])):
        if bytes(int(r["value"]) for r in epoch if r["event"] == "tx_end") != output:
            raise ValueError("Incorrect TX stop bits around reset")
        if not any(r["event"] == "retire" for r in epoch):
            raise ValueError("Guest did not restart")
    model = subprocess.check_output([simulator, "--model"], text=True)
    params = dict(re.findall(r"(\w+)=(\d+)", model))
    baud = int(params["UART0_BAUD"])
    bit = (int(params["CLOCK_HZ"]) + baud // 2) // baud
    period = 10 * bit
    # The same echo can hide two unread bytes at the end of a burst.
    consumed = b"U" + up + down
    for extra in (b"xy", b""):
        timing = run(both.rstrip() + extra.hex() + "\n", events=events)
        if not extra and timing != baseline:
            raise ValueError("Tracing changed execution")
        with trace.open() as source:
            rows = list(csv.DictReader(source))
        pushes = [r for r in rows if r["event"] == "rx_push"]
        pops = [r for r in rows if r["event"] == "rx_pop"]
        writes = [r for r in rows if r["event"] == "tx_push"]
        ends = [r for r in rows if r["event"] == "tx_end"]
        if bytes(int(r["value"]) for r in writes) != expected:
            raise ValueError("Incorrect TX queue writes")
        # The runner stops at the midpoint of the marker's final stop bit.
        if bytes(int(r["value"]) for r in ends) != expected[:-1]:
            raise ValueError("Incorrect completed TX frames")
        if bytes(int(r["value"]) for r in pushes) != consumed + extra:
            raise ValueError("Incorrect RX arrivals")
        if bytes(int(r["value"]) for r in pops) != consumed:
            raise ValueError("Incorrect RX reads")
        for push, pop in zip(pushes, pops):
            if int(push["count"]) >= int(pop["count"]):
                raise ValueError("Read before arrival")
        # Host start coincides with the end of each prompt. The receiver
        # synchronizes for two clocks and samples the middle of the stop bit.
        prompts = [len(prompt), len(prompt) * 2 + len(up)]
        for index, burst in zip(prompts, (pushes[1:257], pushes[257:]), strict=True):
            times = [int(r["count"]) for r in burst]
            if times[0] - int(ends[index]["count"]) != 2 + 9 * bit + bit // 2:
                raise ValueError("Wrong TX stop boundary")
            if any(b - a != period for a, b in zip(times, times[1:])):
                raise ValueError("Host did not send at line rate")


if __name__ == "__main__":
    check(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
