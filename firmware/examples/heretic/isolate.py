"""Keep trace symbols unambiguous when the two engines share a flat address space."""

from pathlib import Path
import subprocess
import sys

tools, source, output = map(Path, sys.argv[1:])
table = subprocess.check_output([tools / "llvm-objdump", "-t", source], text=True)
names = {
    fields[-1]
    for line in table.splitlines()
    if len(fields := line.split()) == 6
    and fields[2] in ("F", "O")
    and fields[3] != "*UND*"
    and fields[-1] != "heretic_run"
}
mapping = source.with_suffix(".symbols")
mapping.write_text("".join(f"{name} heretic_{name}\n" for name in sorted(names)))
subprocess.run(
    [
        tools / "llvm-objcopy",
        "-G",
        "heretic_run",
        f"--redefine-syms={mapping}",
        source,
        output,
    ],
    check=True,
)
