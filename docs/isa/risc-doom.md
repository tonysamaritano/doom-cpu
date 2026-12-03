# RISC-DOOM

**Version 0.1 · Design draft**

RISC-DOOM is a 32-bit load/store ISA for a C-programmable CPU targeting Doom. Integer multiply and divide are planned as the first optional extension. Doom-specific math is a candidate for a later extension.

## Architectural rules

- **Registers.** Thirty-two 32-bit integer registers, `r0`–`r31`. Reads of `r0` return zero and writes to it are discarded. Arithmetic has no condition flags. Sources are read before the destination is written, including when registers overlap.
- **Instructions.** Base instructions occupy four bytes, are four-byte aligned, and have bit 0 set. Bit 0 clear traps as illegal in the base and is reserved for a future 16-bit extension. Instructions and data are little-endian.
- **Extensions.** The encoding map must reserve space for optional extensions. Enabling an extension preserves the behavior of every base instruction. An unassigned encoding or an instruction from a disabled extension raises a precise illegal-instruction fault before producing any instruction effects.
- **Memory.** Addresses identify bytes. Halfword accesses require two-byte alignment and word accesses require four-byte alignment. Misaligned accesses trap before transferring data. Peripherals use memory-mapped loads and stores.
- **Execution.** Integer results and address calculations wrap modulo 2³². `PC` denotes the current instruction’s byte address. Sequential execution advances to `PC + 4`. A taken control transfer to a misaligned address traps before writing a link register or changing the PC to the target.

## Instruction encoding

In every base instruction, bit `[0]` is the length tag (`1`) and bits `[6:1]` select one of 64 opcode families. Together they form the seven-bit major opcode `[6:0]`. Formats with an explicit destination register encode `rd` in `[11:7]`.

| Bits | Register arithmetic | Arithmetic with a signed 12-bit immediate |
|---|---|---|
| `[31:25]` | Upper function field | `imm[11:5]` |
| `[24:20]` | `rs2` | `imm[4:0]` |
| `[19:15]` | `rs1` | `rs1` |
| `[14:12]` | Sub-operation | Sub-operation |
| `[11:7]` | `rd` | `rd` |
| `[6:1]` | Opcode family | Opcode family |
| `[0]` | `1` | `1` |

For instructions such as `addi`, the immediate occupies the contiguous field `[31:20]`, with the sign in bit 31.

## Base instructions

`d` is the destination register. `a` and `b` are source registers. `i` is a sign-extended 12-bit immediate, `u` a 20-bit upper immediate, and `k` a 5-bit shift count. For direct branches and jumps, `target = PC + 2 × signed displacement`.

| Group | Mnemonic | Operands | Effect |
|---|---|---|---|
| Arithmetic | `add`, `sub` | `d, a, b` | Write the sum or difference to `d`. |
| | `addi` | `d, a, i` | Write `a + i`. |
| Bitwise | `and`, `or`, `xor` | `d, a, b` | Bitwise AND, OR, or XOR. |
| | `andi`, `ori`, `xori` | `d, a, i` | Same operations with the sign-extended immediate. |
| Shift | `sll`, `srl`, `sra` | `d, a, b` | Shift left, logical right, or arithmetic right by the low five bits of `b`. |
| | `slli`, `srli`, `srai` | `d, a, k` | Same shifts by `k`. Arithmetic right shift fills with the sign bit. |
| Compare | `slt`, `sltu` | `d, a, b` | Write 1 if `a < b`, otherwise 0. Signed and unsigned, respectively. |
| Constant/address | `lui`, `auipc` | `d, u` | Write `u << 12` or `PC + (u << 12)`, respectively. |
| Load | `lb`, `lh` | `d, i(a)` | Read a byte or halfword at `a + i` and sign-extend to 32 bits. |
| | `lbu`, `lhu` | `d, i(a)` | Read a byte or halfword and zero-extend. |
| | `lw` | `d, i(a)` | Read a 32-bit word. |
| Store | `sb`, `sh`, `sw` | `b, i(a)` | Store the low 8, 16, or 32 bits of `b` at `a + i`. |
| Branch | `beq`, `bne` | `a, b, target` | Branch on equality or inequality. |
| | `blt`, `bge` | `a, b, target` | Branch on signed less-than or greater-than-or-equal. |
| | `bltu`, `bgeu` | `a, b, target` | Same comparisons, unsigned. |
| Jump | `jal` | `d, target` | Save `PC + 4` in `d` and jump to `target`. |
| | `jalr` | `d, a, i` | Save `PC + 4` in `d` and jump to the exact byte address `a + i`. |
| Control | `csrr`, `csrw` | `d, csr` / `csr, a` | Read a control/status register into `d`, or write `a` to a writable CSR. |
| | `tret` (provisional name) | — | On successful trap return, resume at `trap_pc` and clear `trap_active`. |

Assembler shorthands include `li` (one or two instructions), `not d, a` (`xori d, a, -1`), and `ret` (`jalr r0, r1, 0`).

## Reset and precise traps

The base runs in one privileged mode. Reset clears halt and `trap_active`, starts the PC at the SoC’s reset address, and initializes `trap_vector` to a known boot handler. Both addresses are four-byte aligned. Startup software initializes the stack pointer. Hardware interrupts, if supported, start disabled.

| CSR | Firmware access | Contents |
|---|---|---|
| `trap_vector` | Read/write | Common handler entry address. Firmware dispatches by cause. |
| `trap_pc` | Read/write | Faulting instruction address, or next instruction to execute for an interrupt. |
| `trap_cause` | Read | Reason for trap entry. |
| `trap_value` | Read | Cause-specific detail, including the offending address for a misaligned access. |

On a synchronous fault, earlier instructions have completed and the faulting instruction has no partial effects. Hardware records the trap state, sets `trap_active`, and jumps to `trap_vector`. A synchronous fault while active **halts the CPU until reset**, preserving the original trap registers. Maskable interrupts are deferred while active. After return, a pending interrupt is eligible only if enabled.

## Integer calling convention

| Registers | Role |
|---|---|
| `r1` | Return address. A nested call overwrites it. |
| `r2` (`sp`) | Stack pointer, restored by the callee. |
| `r3`–`r10` | First eight 32-bit integer or pointer arguments, caller-saved. `r3` also holds the scalar return value. |
| `r11`–`r19` | Caller-saved temporaries. |
| `r20`–`r31` | Callee-saved. `r31` may serve as frame pointer. |

The stack grows downward and is 16-byte aligned at call boundaries. On callee entry, the ninth 32-bit argument is at `0(sp)`, the tenth at `4(sp)`. Register arguments require no stack slots.

**Open for the encoding pass:** numeric opcode and function assignments, reserved encodings, remaining format layouts (including immediate shifts), branch and jump ranges, numeric CSR and cause assignments, and illegal CSR access and trap-return behavior.
