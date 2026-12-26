"""Compile the ABI checks with the same compiler and flags as the NuttX port."""

import json
from pathlib import Path
import shlex
import subprocess
import sys


work = Path(sys.argv[1])
build = Path((work / "build.txt").read_text())
database = json.loads((build / "compile_commands.json").read_text())
source = Path(__file__).with_name("nuttx_abi.c")
entry = next(
    item for item in database if "/arch/rd32i/src/" in item["file"] and item["file"].endswith(".c")
)
args = shlex.split(entry["command"])
args[args.index(entry["file"])] = str(source)
args[args.index("-o") + 1] = str(build / "nuttx_abi.o")
subprocess.run(
    [*args, "-Werror", "-Wformat=2", "-Wformat-signedness"], cwd=entry["directory"], check=True
)
print("Verified the NuttX RD32I integer ABI and format strings")
