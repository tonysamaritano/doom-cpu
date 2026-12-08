# RISC-DOOM

**Version 0.1 · Design draft**

RISC-DOOM is a 32-bit load/store ISA for a C-programmable CPU targeting Doom. The base integer ISA is **RISC-DOOM-32I**, abbreviated **RD32I**. Its LLVM target name is `rd32i`. The optional M extension (RD32IM) adds integer multiplication, division, and remainder. The optional D features provide fixed-point arithmetic, flat-texture indexing and indexed byte loads.

## Architectural rules

- **Registers.** Thirty-two 32-bit integer registers, `r0`–`r31`. Reads of `r0` return zero and writes to it are discarded. Reset leaves the values of `r1`–`r31` unspecified. Arithmetic has no condition flags. Sources are read before the destination is written, including when registers overlap.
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

### Base encoding map

Family numbers below are decimal values of `[6:1]`. The seven-bit major opcode is `2 × family + 1`. For example, `add r3,r1,r2` is word `0x00208181`, stored as bytes `81 81 20 00` in ascending address order.

| Family | Operations and fixed fields | Operand payload |
|---|---|---|
| 0 | Index `8 × [31:25] + [14:12]` selects, from 0 through 9, `add sub and or xor sll srl sra slt sltu`. | Register format above. |
| 1 | `[14:12]` values 0, 2, 3, 4 select `addi andi ori xori`; 5, 6, 7 select `slli srli srai`. | Signed immediate format above. For shifts, `[31:25]=0` and `k=[24:20]`. |
| 2, 3 | `lui`, `auipc`, respectively. | `u=[31:12]`. |
| 4 | `[14:12]` values 0–4 select `lb lh lw lbu lhu` in order. | Same fields as `addi`. |
| 5 | `[14:12]` values 0–2 select `sb sh sw`. | `rs1=[19:15]`, `rs2=[24:20]`. Concatenate `[31:25]` and `[11:7]` for the signed 12-bit byte offset. |
| 6 | `[14:12]` values 0–5 select `beq bne blt bge bltu bgeu`. | Same fields as stores. The signed offset is in halfwords (−4096 to +4094 bytes). |
| 7 | `jal` | Signed halfword displacement in `[31:12]` (−1048576 to +1048574 bytes). |
| 8 | `jalr` requires `[14:12]=0`. | Same fields as `addi`. |
| 9 | `[14:12]` values 0, 1, 2 select `csrr csrw tret`. | CSR address in `[31:20]`. For `csrr`, `rs1=0`; for `csrw`, `rd=0`; for `tret`, CSR, `rs1`, and `rd` all equal zero. |

CSR addresses 0–4 select `trap_vector`, `trap_pc`, `trap_cause`, `trap_value`, and `interrupt_enable`, respectively. Unknown CSR addresses, writes to read-only CSRs, and unspecified function encodings are illegal. Families 10–47 are reserved; 48–63 are reserved for optional 32-bit extensions. All are illegal on a base-only CPU.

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

Assembler shorthands include `li` (one or two instructions), `la d, symbol` (`lui` and `addi` with an absolute symbol address), `not d, a` (`xori d, a, -1`), and `ret` (`jalr r0, r1, 0`). `la` accepts a byte addend on the symbol.

## M extension (RD32IM)

All eight instructions use the register format `op rd, rs1, rs2`, family 48 (major opcode `0x61`), and upper function field `[31:25]=0`. Both source values are read before writeback, including when `rd` aliases a source. Writing `r0` discards the result. Base-only cores trap on all eight words. For example, `mul r3,r1,r2` encodes as `0x002081e1`.

| Bits `[14:12]` | Instruction | 32-bit result |
|---|---|---|
| 0 | `mul` | Low word of the product |
| 1 | `mulh` | High word, signed × signed |
| 2 | `mulhsu` | High word, signed first operand × unsigned second operand |
| 3 | `mulhu` | High word, unsigned × unsigned |
| 4 | `div` | Signed quotient, truncated toward zero |
| 5 | `divu` | Unsigned quotient |
| 6 | `rem` | Signed remainder, with the sign of the dividend when nonzero |
| 7 | `remu` | Unsigned remainder |

Division by zero returns `0xffffffff` for a quotient and the dividend for a remainder. Signed division of `0x80000000` by `0xffffffff` returns `0x80000000` for the quotient and zero for the remainder. Both cases retire normally.

## D extension, Tier 1

Family 49 (major opcode `0x63`) uses the register format with bits 31:25 zero.
Each feature has its own enable. The RD32IMD profile enables M and all three D features. An unselected function, any other funct3 or nonzero upper function is
illegal. Families 50 and 51 are set aside for possible gather and raster
extensions respectively and have no assigned instructions.

| funct3 | Feature | Assembly | Result |
|---:|---|---|---|
| 0 | `dfix` | `d.fixmul rd, rs1, rs2` | Bits 47:16 of the full signed 32 × 32 product. The result wraps. |
| 1 | `dfix` | `d.fixdiv rd, rs1, rs2` | Guarded signed 16.16 division as defined below. |
| 2 | `dspot` | `d.spot rd, rs1` | Zero-extend the concatenation of rs1[15:10] and rs1[31:26] to 32 bits. The encoded rs2 must be zero. |
| 3 | `dlbux` | `d.lbux rd, rs1, rs2` | Zero-extend one byte loaded at (rs1 + rs2) modulo 2³². |

For `d.fixdiv`, form the mathematical unsigned magnitudes of both signed
inputs, including magnitude 2³¹ for INT_MIN. If `(|a| >> 14) >= |b|`, return
INT_MIN when the input signs differ and INT_MAX otherwise. This conservative
guard is observable even when the quotient would fit. It applies to a zero
denominator, including 0/0. Otherwise divide (a × 65536) by b, truncating
toward zero. Neither fixed-point operation raises an arithmetic exception.

The unsigned magnitude rule is deliberate. DoomGeneric's C `FixedDiv` calls
`abs(int)`, whose result is undefined for INT_MIN. The RD32IMD port uses
the ISA result for every input, so demo playback can differ from a native
build if either argument reaches INT_MIN. For example,
`d.fixdiv(0, INT_MIN)` returns 0, `d.fixdiv(INT_MIN, -1)` returns INT_MAX,
and `d.fixdiv(INT_MIN, INT_MIN)` returns 65536.

Clang provides the builtins `__builtin_rd32i_d_fixmul`,
`__builtin_rd32i_d_fixdiv`, `__builtin_rd32i_d_spot` and
`__builtin_rd32i_d_lbux` when their respective features are enabled. In the
DoomGeneric benchmark, ordinary C selects `d.fixmul` and `d.lbux`. The port
uses builtins for guarded division and the renderer's packed span index.
LLVM also recognizes the isolated shift-and-mask expression for `d.spot`;
optimization of the surrounding renderer can change that expression.

Source values precede destination writeback, including register aliases.
Writing r0 discards the result. An enabled indexed load to r0 still performs
the access with ordinary LBU permissions, memory ordering, byte lane,
MMIO side effects and precise faults. The pure register operations have no
memory or hidden architectural state.

## Reset and precise traps

The base runs in one privileged mode. Reset clears halt and `trap_active`, starts the PC at the SoC’s reset address, and initializes `trap_vector` to a known boot handler. Both addresses are four-byte aligned. Startup software initializes the stack pointer. Reset disables external interrupts.

| CSR | Firmware access | Contents |
|---|---|---|
| `trap_vector` | Read/write | Common handler entry address. Writes clear bits 1 and 0. Firmware dispatches by cause. |
| `trap_pc` | Read/write | Faulting instruction address, or next instruction to execute for an interrupt. |
| `trap_cause` | Read | Reason for trap entry. |
| `trap_value` | Read | Cause-specific detail, including the offending address for a misaligned access or data access fault. |
| `interrupt_enable` | Read/write | Bit 0 enables the external interrupt. Other bits read as zero and ignore writes. |

On a synchronous fault, earlier instructions have completed and the faulting instruction has no partial effects. Hardware records the trap state, sets `trap_active`, and jumps to `trap_vector`. A synchronous fault while active **halts the CPU until reset**, preserving the original trap registers. Maskable interrupts are deferred while active. After return, a pending interrupt is eligible only if enabled.

### External interrupt

The core samples a synchronous, level-sensitive external interrupt line. A SoC with no interrupt source ties it low. Firmware installs a handler in `trap_vector` before enabling delivery with `csrw interrupt_enable, rs`. Writing the enable takes effect at an instruction boundary. A source that is already pending can enter the handler before the following instruction executes.

On entry the core sets `trap_active`, records `trap_cause = 0x8000000b` and `trap_value = 0`, and saves the address of the next instruction to execute in `trap_pc`. For a completed taken branch or jump this is its target. Earlier register writes and memory operations are preserved. Interrupt entry itself retires no instruction. A synchronous fault in the retiring instruction takes priority. The core defers delivery while an irrevocable operation completes and while a trap handler is active.

The enable bit keeps its value across entry and return. The handler preserves any registers it uses and acknowledges the source at the peripheral. It executes `tret` with the saved `trap_pc` unchanged to resume the interrupted code. If the level is still asserted and enabled on return, the core enters the handler again before executing the resumed instruction. Clearing the enable bit inside the handler keeps delivery masked after return. See the [TX DMA interrupt contract](../architecture/spi-dma.md) for the Doom SoC source.

### Synchronous faults

| Synchronous cause | `trap_cause` | `trap_value` |
|---|---|---|
| Misaligned control-transfer target | 0 | Exact target byte address |
| Illegal instruction, including `tret` outside a trap | 2 | Offending instruction word |
| Misaligned load | 4 | Effective byte address |
| Load access fault | 5 | Effective byte address |
| Misaligned store | 6 | Effective byte address |
| Store access fault | 7 | Effective byte address |

The other synchronous cause numbers are reserved. A data adapter can report an access fault for an accepted, aligned request that failed without a side effect. [Memory interface](../architecture/memory.md#data-reads-and-writes)

A write to `trap_pc` preserves all bits. A return to a misaligned `trap_pc` faults while the handler is active and halts the core.

## Integer calling convention

| Registers | Role |
|---|---|
| `r1` | Return address. A nested call overwrites it. |
| `r2` (`sp`) | Stack pointer, restored by the callee. |
| `r3`–`r10` | First eight argument words, caller-saved. Scalar results use `r3`, with the high word of a 64-bit result in `r4`. |
| `r11`–`r19` | Caller-saved temporaries. |
| `r20`–`r31` | Callee-saved. `r31` may serve as frame pointer. |

The stack grows downward and is 16-byte aligned at call boundaries. On callee entry, the ninth argument word is at `0(sp)`, the tenth at `4(sp)`. Register arguments require no stack slots. Pointers and integers up to 32 bits consume one word. A 64-bit integer consumes two consecutive words in low-to-high order, including when its low word is in `r10` and its high word is on the stack. LLVM `byval` parameters use one word for a pointer to a private copy in the caller’s frame. LLVM `sret` uses one word for the caller’s result buffer.

Software floating-point calls pass and return IEEE 754 binary32 and binary64 bit patterns in the same locations as 32-bit and 64-bit integers. Binary64 uses two consecutive words in low-to-high order. Clang emits runtime calls for floating-point operations that require software arithmetic.

Variadic calls use these same argument locations after C’s default argument promotions, including promotion of `float` to `double`. A callee that uses `va_start` saves the remaining argument registers in order immediately below its entry `sp`. The slot for `r10` ends just before the caller’s first stack argument. If the named parameters already fill the registers, the cursor starts at the first unnamed stack argument. `va_arg` advances four bytes for a single word or eight bytes for a 64-bit value. The variadic cursor stays four-byte aligned. `va_copy` copies the cursor.

## Assembler object format

The assembler emits little-endian ELF32 relocatable objects. The fork uses the project-private machine ID `0xD032`. Same-section local branches and jumps are resolved during assembly. Unresolved references use ELF RELA entries with explicit byte addends.

| Relocation | Value | Field |
|---|---:|---|
| `R_RD32I_32` | 1 | Absolute 32-bit data word |
| `R_RD32I_BRANCH` | 2 | Signed PC-relative byte displacement divided by two, split across the branch immediate fields |
| `R_RD32I_JAL` | 3 | Signed PC-relative byte displacement divided by two, stored in the jump immediate field |
| `R_RD32I_32_PCREL` | 4 | PC-relative 32-bit data word |
| `R_RD32I_HI20` | 5 | Upper 20 bits of the absolute address plus `0x800`, written to `lui` |
| `R_RD32I_LO12` | 6 | Low 12 bits of the absolute address, written to `addi` as a signed immediate |
