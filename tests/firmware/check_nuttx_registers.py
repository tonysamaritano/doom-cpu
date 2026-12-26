"""Check the complete diagnostic UART output for the synthetic frame."""

import subprocess
import sys

result = subprocess.run(sys.argv[1:], stdout=subprocess.PIPE)
sys.stdout.buffer.write(result.stdout)
result.check_returncode()
words = [0, *range(0x89ABCDEF, 0x89ABCDEF + 32)]
expected = [f"PC={words[32]:08x} SP={words[2]:08x} IE=00000001"]
for row in range(0, 32, 4):
    expected.append(" ".join(f"r{i:02}={words[i]:08x}" for i in range(row, row + 4)))
if result.stdout != "\n".join([*expected, "OK", ""]).encode():
    sys.exit("Incorrect register dump")
