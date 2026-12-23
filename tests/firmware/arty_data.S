    .include "soc.inc"
    .include "report_ok.inc"

    /* The boot profile names only the loader's windows. GAME_SIZE is
       the image limit, while the physical DDR aperture spans 256 MiB. */
    .equ DDR_SIZE, 0x10000000
    .equ GRAPHICS_BASE, 0x10040000
    .equ GRAPHICS_SIZE, 0x40000
    .equ TP1_BASE, 0x40000040
    .equ TP1_STATUS, TP1_BASE + 0x1c
    .equ TP1_RESERVED, TP1_BASE + 0x3c
    .equ PERF_BASE, 0x40000080

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    /* ROM fetch lets the first load arrive during D-cache tag clear.
       The host resets during refill and changes this word on restart. */
    li    r6, GAME_BASE
    lw    r9, 0(r6)
    li    r10, 0x10203040
    bne   r9, r10, .failed

    li    r7, SRAM0_BASE
    li    r8, GRAPHICS_BASE
    li    r11, 123
    li    r12, 456
    li    r13, 789
    sw    r11, 0(r7)
    sw    r12, 4(r7)
    sb    r11, 6(r7)
    lw    r14, 4(r7)
    li    r22, 0x007b01c8
    bne   r14, r22, .failed
    sw    r13, 0(r8)
    sw    r11, 4(r6)
    /* The hit store occupies the D-cache port during its reply. */
    sb    r12, 1(r6)
    lw    r14, 0(r6)
    li    r10, 0x1020c840
    bne   r14, r10, .failed

    /* Stable PCs let the harness time the scratch and DDR pairs. */
    jal   r0, .burst
    .org 0x100
.burst:
    lw    r15, 0(r7)
    lw    r16, 4(r7)
    lw    r17, 0(r6)
    lw    r18, 4(r6)
    lw    r19, 0(r7)
    lw    r20, 0(r8)
    lw    r21, 0(r6)
    bne   r15, r11, .failed
    bne   r16, r22, .failed
    bne   r17, r10, .failed
    bne   r18, r11, .failed
    bne   r19, r11, .failed
    bne   r20, r13, .failed
    bne   r21, r10, .failed

    /* Each fault must preserve r14 and block the younger store. The
       handler skips both instructions, leaving the scratch word intact. */
    la    r20, .handler
    csrw  trap_vector, r20
    li    r14, -1
    li    r15, 0
    li    r16, 5
    li    r17, SRAM0_BASE + SRAM0_SIZE
    la    r18, .past_scratch
    lw    r19, 0(r7)
.past_scratch:
    lw    r14, 0(r17)
    sw    r0, 0(r7)
    bne   r19, r11, .failed

    li    r17, GRAPHICS_BASE + GRAPHICS_SIZE
    la    r18, .past_graphics
    lw    r19, 0(r8)
.past_graphics:
    lw    r14, 0(r17)
    sw    r0, 0(r7)
    bne   r19, r13, .failed

    li    r17, GAME_BASE + DDR_SIZE
    la    r18, .past_ddr
    lw    r19, 0(r6)
.past_ddr:
    lw    r14, 0(r17)
    sw    r0, 0(r7)
    bne   r19, r10, .failed

    li    r17, TP1_RESERVED
    la    r18, .reserved
.reserved:
    lw    r14, 0(r17)
    sw    r0, 0(r7)

    li    r16, 7
    li    r17, TP1_STATUS
    la    r18, .partial
.partial:
    sb    r0, 0(r17)
    sw    r0, 0(r7)

    li    r17, PERF_BASE
    la    r18, .perf
.perf:
    sw    r0, 0(r17)
    sw    r0, 0(r7)

    li    r20, 6
    bne   r15, r20, .failed
    li    r20, -1
    bne   r14, r20, .failed
    lw    r20, 0(r7)
    bne   r20, r11, .failed
    report_ok
.failed:
    jal   r0, .failed

.handler:
    csrr  r20, trap_cause
    bne   r20, r16, .failed
    csrr  r20, trap_value
    bne   r20, r17, .failed
    csrr  r20, trap_pc
    bne   r20, r18, .failed
    addi  r20, r20, 8
    csrw  trap_pc, r20
    addi  r15, r15, 1
    tret
