"""Resolve the guest indexed benchmark frame markers from a linked ELF."""

import subprocess


STACK_BYTES = 64 * 1024
SYMBOLS = ("benchmark_frame_ready", "benchmark_complete", "benchmark_failed", "doom_framebuffer")
STACK_SYMBOLS = ("__stack_top", "__llvm_libc_heap_limit")


def symbol_addresses(objdump, elf):
    table = subprocess.check_output([objdump, "--syms", elf], text=True)
    required = set(SYMBOLS + STACK_SYMBOLS)
    addresses = {}
    for line in table.splitlines():
        fields = line.split()
        if fields and fields[-1] in required:
            addresses[fields[-1]] = int(fields[0], 16)
    missing = required - addresses.keys()
    if missing:
        raise ValueError(f"Missing symbols in {elf}: {', '.join(sorted(missing))}")

    reserved = addresses["__stack_top"] - addresses["__llvm_libc_heap_limit"]
    if reserved != STACK_BYTES:
        raise ValueError(f"{elf} reserves {reserved:,} stack bytes above the libc heap, "
                         f"expected {STACK_BYTES:,}")
    return [str(addresses[name]) for name in SYMBOLS]
