# RD32I freestanding runtime

Compile with the pinned fork's Clang using `--target=rd32i-unknown-none-elf -ffreestanding`. For a C firmware image, link the startup and application objects, then `libc.a` and `libclang_rt.builtins.a` in that order. The firmware image manifest selects this link order with `LIBRARIES libc builtins`.

The default architecture is RD32I. Its software arithmetic helpers are listed below. Select `-march=rd32im` in Clang or `-mattr=+m` in llc and llvm-mc to enable the M instructions. Both profiles use the same triple and calling convention. An M image can link the base libc and builtins archives.

| Integer operation | RD32I runtime support |
|---|---|
| 32-bit multiplication, signed and unsigned | `__mulsi3` |
| 32-bit signed and unsigned division and remainder | `__divsi3`, `__udivsi3`, `__modsi3`, `__umodsi3` |
| 64-bit multiplication, signed and unsigned | `__muldi3` |
| 64-bit signed and unsigned division and remainder | `__divdi3`, `__udivdi3`, `__moddi3`, `__umoddi3` |
| 64-bit left, logical right and arithmetic right shifts | `__ashldi3`, `__lshrdi3`, `__ashrdi3`. The compiler can also inline these shifts. |

The builtins archive uses the pinned compiler-rt sources. Its RD32I assembly provides the 32-bit multiplication primitive. C's rules for signed overflow, division by zero and shift counts still apply.

The builtins archive also supplies the floating-point helpers used by Doom. It includes binary32 addition, multiplication and division, conversions between binary32 and signed 32-bit integers, conversions between binary32 and binary64, and binary64 comparisons. Operations that need additional helpers, such as binary64 addition, are outside the current runtime surface. The ISA defines how both formats pass through calls, and the soft-float ABI tests exercise that contract at `-O0` and `-O2`. [Builtins inventory](../../cmake/RD32IBuiltins.cmake#L18) · [Calling convention](../isa/risc-doom.md#integer-calling-convention) · [ABI tests](../../tests/firmware/soft_float/calls.c)

The fork supplies the baseline LLVM libc entry points. The [firmware configuration](../../cmake/toolchains/rd32i-libc/entrypoints.txt) also enables the string, formatting and allocation routines used by Doom. With the default ROM script, LLVM libc allocates between the aligned end of BSS and the reserved stack. An image with a custom layout supplies the same two linker symbols, `_end` and `__llvm_libc_heap_limit`. Overlapping moves that require `memmove` and general hosted C facilities are outside this runtime surface.

Run `cmake --build --preset default --target check-firmware` to compile, link and run the arithmetic cases along with the rest of the firmware suite. The arithmetic images use variable operands and check unsigned wraparound, signed division and remainder, 64-bit operands and shifts at the word boundary on the simulated SoC.
