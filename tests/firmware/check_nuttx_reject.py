"""Require both the exact trap report and the panic hook's frame checks."""

from pathlib import Path
import re
import subprocess
import sys


case, objdump, image, *command = sys.argv[1:]
table = subprocess.check_output([objdump, "-t", Path(image).with_suffix(".elf")], text=True)
if case in ("load", "teardown"):
    symbol, cause, value = "faulting_load", 5, 0xFFFFFFFC
else:
    symbol = "rd32_switch"
    cause = 5 if case == "cause" else 2
    value = 0x00201012 if case == "word" else 0x00201013
match = re.search(rf"^([0-9a-f]+)\s+.*\s{symbol}$", table, re.MULTILINE)
if not match:
    sys.exit(f"Missing trap site {symbol}")
pc = int(match[1], 16) + (4 if case == "site" else 0)
expected = f"Trap cause={cause:08x} value={value:08x} PC={pc:08x}\nREJECTED\n".encode()
result = subprocess.run(command, stdout=subprocess.PIPE)
sys.stdout.buffer.write(result.stdout)
result.check_returncode()
if result.stdout != expected:
    sys.exit(f"Incorrect {case} trap report. Expected {expected!r}")
