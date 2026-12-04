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

The selected LLVM libc entry points include `errno`, `printf`, `stdout`, `memcpy`, `memset` and `strlen`. Overlapping moves that require `memmove`, floating-point helpers and general hosted C facilities are outside this runtime surface.

Run `cmake --build --preset default --target check-firmware` to compile, link and run the arithmetic cases along with the rest of the firmware suite. The arithmetic images use variable operands and check unsigned wraparound, signed division and remainder, 64-bit operands and shifts at the word boundary on the simulated SoC.

## Known compiler limitation

The pinned RD32I backend fails to select a stack load for this `_Bool` return at `-O0`. The same source compiles at `-O2`. The arithmetic fixture uses `int` for its check results.

```c
/* bool.c */
_Bool is_nonzero(int value)
{
    if (value)
        return 1;
    return 0;
}
```

```sh
build/toolchain/llvm/bin/clang --target=rd32i-unknown-none-elf -ffreestanding -O0 -c bool.c
```
