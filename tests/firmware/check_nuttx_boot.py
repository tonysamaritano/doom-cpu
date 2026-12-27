"""Check the loaded image and the complete UART report, including fatal boots."""

from pathlib import Path
import re
import subprocess
import sys


def require(condition, reason):
    if not condition:
        sys.exit(reason)


def registers(image):
    header = image.with_name("soc.h").read_text()
    return {k: int(v) for k, v in re.findall(r"^#define (\w+) \((\d+)\)$", header, re.M)}


def check_image(objdump, image, base, size):
    info = subprocess.check_output(
        [objdump, "-f", "-h", "-t", image.with_suffix(".elf")], text=True
    )
    symbols = {
        name: int(value, 16)
        for value, name in re.findall(r"^([0-9a-f]+) g\s+(?:F )?\S+\s+\w+ (\w+)$", info, re.M)
    }
    entry = int(re.search(r"start address: (0x\w+)", info)[1], 16)
    require(entry == symbols["_start"] == base, "Entry does not match ROM loader")
    length = image.stat().st_size
    require(0 < length <= size and length % 4 == 0, "Invalid ROM upload size")
    sections = {
        name: tuple(int(field, 16) for field in (count, vma, lma))
        for name, count, vma, lma in re.findall(
            r"^\s*\d+ (\.\w+)\s+(\w+) (\w+) (\w+) (?:TEXT|DATA|BSS)", info, re.M
        )
    }
    expected = {".text", ".rodata", ".data", ".bss"}
    if "doom_main" in symbols:
        expected.add(".app_stack")
        require("__wrap_task_spawn" in symbols, "Missing game stack hook")
    require(set(sections) == expected, "Unexpected sections")
    if ".app_stack" in sections:
        count, base_addr, _ = sections[".app_stack"]
        require(
            base_addr == registers(image)["SCRATCH_BASE"]
            and count == 16 * 1024
            and base_addr + count <= symbols["__irq_guard"],
            "Wrong application stack layout",
        )
        require(re.search(r"\.app_stack\s+\w+\s+\w+\s+\w+ BSS", info), "Stack in load image")
    end = base
    for name in (".text", ".rodata", ".data"):
        count, vma, lma = sections[name]
        require(lma >= end and count > 0, f"Invalid {name} load range")
        if name != ".data":
            require(vma == lma, f"Displaced {name}")
        end = lma + count
    require(end == base + length, "Flat image and load extent disagree")
    count, data, load = sections[".data"]
    require(
        data == symbols["__data_start"] and load == symbols["__data_load"],
        "Startup data copy does not match the link",
    )
    count_bss, bss, _ = sections[".bss"]
    require(data + count == symbols["__data_end"] <= bss, "Data overlaps BSS")
    require(
        bss == symbols["__bss_start"] and bss + count_bss == symbols["__heap_start"],
        "BSS bounds mismatch",
    )
    return symbols


def check_uart(name, version, output, symbols):
    lines = output.decode("ascii").splitlines()
    require(len(lines) >= 2 and lines[-1] == "OK", "Missing end of report")
    depth = re.fullmatch(r"Idle=([0-9a-f]{8}) IRQ=([0-9a-f]{8}) guards intact", lines[-2])
    require(depth, "Damaged stack guard or missing depth report")
    for key, used in zip(("idle", "irq"), depth.groups(), strict=True):
        require(0 < int(used, 16) < symbols[f"__{key}_size"], f"Invalid {key} depth")

    banner = ["AppBringUp", f"NuttX {version}"]
    if name == "boot-controls":
        require("board_timerhook" in symbols, "Missing controls hook")
        require(
            lines[:-2] == [*banner, "Pins", "Down", "Flush", "Buttons verified"],
            "Wrong input report",
        )
        return
    require("board_timerhook" not in symbols, "Unexpected controls hook")
    success = {
        "boot": "Awake",
        "boot-signals": "Signals delivered",
        "boot-lifetime": "Lifetimes verified",
        "boot-preempt": "Preemption verified",
        "boot-critical": "Critical sections verified",
        "boot-game-clock": "Game clock verified",
        "boot-irq-race": "TX" * (2 * 1024),
        "boot-handoff": "Handoffs verified",
        "boot-idle": "Tick cost verified",
        "boot-load": "Load verified",
    }
    if name in success:
        require(lines[:-2] == [*banner, success[name]], "Unexpected kernel output")
        return

    # A bare OK must never count as a successful panic test.
    require(name in ("boot-panic", "boot-task-panic", "boot-fault"), "Unknown kernel test")
    require(lines[-4:-2] == ["", "PANIC"], "Missing panic marker")
    fault = name == "boot-fault"
    kernel = name == "boot-panic"
    prefix = [] if kernel else banner
    task = "AppBringUp process: Kernel" if kernel else "main process: main"
    if fault:
        pc = symbols["bad_load"]
        prefix.append(f"Trap cause=00000005 value=fffffffc PC={pc:08x}")
        source = "Unexpected trap: at file: /arch/rd32i/src/dispatch.c"
    else:
        source = "panic: at file: /tests/firmware/nuttx_boot.c"
    require(lines[: len(prefix)] == prefix, "Unexpected output before assertion")
    dump = lines[len(prefix) : -4]
    require(len(dump) == 11, "Expected version, assertion, frame and eight register rows")
    release, assertion, *context = dump
    require(
        release.startswith(f"dump_assert_info: Current Version: NuttX  {version} "),
        "Wrong kernel release",
    )
    message = re.escape(f"dump_assert_info: Assertion failed {source}")
    require(
        re.fullmatch(message + rf":[1-9]\d* task: {task} 0x[0-9a-f]+", assertion),
        "Missing assertion location or wrong task",
    )
    check_context(context, symbols, pc if fault else None)


def check_context(context, symbols, fault_pc=None):
    require(len(context) == 9, "Expected frame and eight register rows")
    header, *rows = context
    frame = re.fullmatch(r"PC=([0-9a-f]{8}) SP=([0-9a-f]{8}) IE=([0-9a-f]{8})", header)
    require(frame, "Missing panic frame")
    address, sp, mask = (int(word, 16) for word in frame.groups())
    require(mask == int(fault_pc is not None) and sp and sp % 16 == 0, "Wrong saved SP or IRQ mask")
    require(symbols["_start"] <= address < symbols["__data_load"], "PC outside guest")
    require(fault_pc is None or address == fault_pc, "Lost the faulting PC")
    registers = " ".join(rows)
    pattern = " ".join(f"r{i:02d}=([0-9a-f]{{8}})" for i in range(32))
    values = re.fullmatch(pattern, registers)
    require(
        values and int(values[1], 16) == 0 and int(values[3], 16) == sp,
        "Missing or inconsistent registers",
    )


if __name__ == "__main__":
    name, version, base, size, objdump, image, *command = sys.argv[1:]
    symbols = check_image(objdump, Path(image), int(base, 0), int(size, 0))
    if name == "boot-controls":
        i = command.index("--stop-on-line")
        command[i:i] = ["--pins", Path(__file__).with_name("nuttx_controls.pins")]
    measure = name in ("boot-handoff", "boot-idle", "boot-load") and "--console" in command
    if measure:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import nuttx_timing

        trace = nuttx_timing.observe(name, command, Path(image), symbols)
    result = subprocess.run(command, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)
    result.check_returncode()
    check_uart(name, version, result.stdout, symbols)
    if measure:
        nuttx_timing.check(name, trace, symbols, objdump, Path(image))
