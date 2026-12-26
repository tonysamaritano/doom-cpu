"""Require a reported CPU halt. A timeout or unrelated failure must fail."""

import re
import subprocess
import sys


command = sys.argv[1:]
result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
print(result.stdout, end="")
if "--console" in command:
    expected = "CPU halted"
else:
    expected = r"Nested fault; trap PC=0x[0-9a-f]{8} cause=5 value=0xfffffffc"
if result.returncode != 1 or not re.search(expected, result.stdout):
    sys.exit("Expected a halt on the early boot fault")
