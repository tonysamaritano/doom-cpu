"""Compile ABI checks and kernel fixtures with the NuttX port's flags."""

import json
from pathlib import Path
import shlex
import subprocess
import sys


work = Path(sys.argv[1])
build = Path((work / "build.txt").read_text())
database = json.loads((build / "compile_commands.json").read_text())
source = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).with_name("nuttx_abi.c")
entry = next(
    item for item in database if "/arch/rd32i/src/" in item["file"] and item["file"].endswith(".c")
)
args = shlex.split(entry["command"])
args[args.index(entry["file"])] = str(source)
args.append(f"-fmacro-prefix-map={source.parent}=/tests/firmware")
args.extend(f"-I{directory}" for directory in sys.argv[4:])
obj = build / f"{source.stem}.o"
args[args.index("-o") + 1] = str(obj)
subprocess.run(
    [*args, "-Werror", "-Wformat=2", "-Wformat-signedness"],
    cwd=entry["directory"],
    check=True,
)
if len(sys.argv) > 2:
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "firmware/nuttx"))
    from stage import write_if_changed

    write_if_changed(Path(sys.argv[3]), obj.read_bytes())
else:
    print("Verified the NuttX RD32I integer ABI and format strings")
