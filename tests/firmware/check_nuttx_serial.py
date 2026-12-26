"""Follow a byte from ROM handoff through the serial upper half and terminal echo."""

import csv
from pathlib import Path
import re
import subprocess
import sys


sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require


def check(image, symbols, command):
    rtl = "--console" in command
    script = image.with_suffix(".dialog")
    trace = image.with_suffix(".events.csv")
    # The first line exceeds the hardware FIFO. The second starts only
    # after the application checks the first and issues a prompt.
    # Distinct printable bytes expose swaps and repeats across the FIFO wrap.
    early = bytes(range(ord("!"), ord("!") + 79)) + b"\r"
    reply = b"ping\r"
    sent = early + reply
    prompt = b"rd> "
    script.write_text(f"- {early.hex()}\n{prompt.hex()} {reply.hex()}\n")
    options = ["--dialog", script]
    if rtl:
        options.extend(["--events", trace, f"{symbols['_start']:x}"])
    index = command.index("--stop-on-line")
    command[index:index] = options
    result = subprocess.run(command, stdout=subprocess.PIPE)
    print(repr(result.stdout), flush=True)
    result.check_returncode()
    expected = early + b"\n" + prompt + b"ping\r\npong\r\nOK\n"
    require(result.stdout == expected, "Unexpected serial console output")
    if rtl:
        with trace.open() as source:
            rows = list(csv.DictReader(source))

        def counts(event):
            entries = [row for row in rows if row["event"] == event]
            values = bytes(int(row["value"]) for row in entries)
            require(values == sent, f"Incorrect {event} sequence")
            return [int(row["count"]) for row in entries]

        pushes, pops = counts("rx_push"), counts("rx_pop")
        require(all(a < b for a, b in zip(pushes, pops)), "Read before byte arrived")
        header = image.with_name("soc.h").read_text()
        regs = {k: int(v) for k, v in re.findall(r"^#define (\w+) \((\d+)\)$", header, re.M)}
        period = 10 * regs["IRQ_UART_CLKS_PER_BIT"]
        budget = (regs["IRQ_UART_RX_DEPTH"] - 1) * period
        for start, end in ((0, len(early)), (len(early), len(sent))):
            arrivals = pushes[start:end]
            require(all(b - a == period for a, b in zip(arrivals, arrivals[1:])), "Wrong RX rate")
            service = [pushes[start], *pops[start:end]]
            gaps = [b - a for a, b in zip(service, service[1:])]
            require(min(gaps) > 0, "Out-of-order RX service")
            gap = max(gaps)
            print(f"RTL {end - start} bytes, maximum service gap {gap} clocks")
            require(gap < budget, "UART service gap outside receive budget")


if __name__ == "__main__":
    name, version, base, size, objdump, path, *command = sys.argv[1:]
    image = Path(path)
    symbols = check_image(objdump, image, int(base, 0), int(size, 0))
    if name == "serial-registration":
        output = subprocess.check_output(command)
        require(output == b"Console registration failed\n", "Missing registration failure")
    else:
        check(image, symbols, command)
