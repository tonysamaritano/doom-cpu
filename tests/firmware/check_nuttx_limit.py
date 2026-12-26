"""Link a minimal kernel at and just above the actual game startup limit."""

from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_serial import registers


def check(tools, script, image):
    regs = registers(image)
    symbols = check_image(tools / "llvm-objdump", image, regs["ROM0_BASE"], regs["ROM0_SIZE"])
    budget = (regs["IRQ_UART_RX_DEPTH"] - 1) * 10 * regs["IRQ_UART_CLKS_PER_BIT"]
    require(symbols["__handoff_clocks"] == budget, "Wrong startup budget")
    painted = (symbols["__idle_top"] - symbols["__irq_guard"]) // 4
    # The linker rounds the end of BSS to the heap's 16-byte alignment.
    limit = (budget - 4000 - 7 * painted) // (15 * 4) * 16
    flags = [
        f"--defsym={name}={symbols[name]}"
        for name in ("__idle_size", "__irq_size", "__frame_size", "__handoff_clocks")
    ]
    for size in (limit, limit + 16):
        # No deferred inputs. Dropping a suffix must not bypass the guard.
        source = f".globl _start\n.text\n_start: .long 0\n.bss\n.space {size}\n"
        obj = image.parent / f"limit-{size}.o"
        subprocess.run(
            [tools / "llvm-mc", "--triple=rd32i", "--filetype=obj", "-o", obj],
            input=source,
            text=True,
            check=True,
        )
        result = subprocess.run(
            [
                tools / "lld",
                "-flavor",
                "gnu",
                "-L",
                image.parent,
                *flags,
                "-T",
                script,
                obj,
                "-o",
                obj.with_suffix(".elf"),
            ],
            capture_output=True,
            text=True,
        )
        if size == limit:
            result.check_returncode()
        else:
            require(
                result.returncode and "startup exceeds the board handoff limit" in result.stderr,
                "Missing startup size rejection",
            )
    print(f"Accepted {limit} early bytes, rejected {limit + 16}")


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
