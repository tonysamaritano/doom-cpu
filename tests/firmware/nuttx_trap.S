    .include "soc.inc"
    .include "report_ok.inc"

    .equ FRAME, 144
    .equ PC, 128
    .equ IE, 132
    .equ TASK, SRAM0_BASE + 0x4000
    .equ EXIT_SP, __irq_top - 256

    /* Original SP, handler SP, selected SP, original interrupt mask. */
    .data
.cases:
    .long __idle_top, __irq_top, __idle_top, 1
    .long __idle_base + 64, __irq_top, __idle_top, 1
    .long SCRATCH_BASE + 512, __irq_top, TASK, 1
    .long TASK, __irq_top, __idle_top, 0
    .long __irq_top, __irq_top - FRAME, TASK, 0
    .long EXIT_SP, EXIT_SP - FRAME, EXIT_SP, 1
.current:
    .long .cases

    .text
    .globl nx_start
nx_start:
    la    r3, rd32_trap_entry
    csrw  trap_vector, r3
.next:
    la    r3, .current
    lw    r3, 0(r3)
    lw    sp, 0(r3)
    lw    r4, 12(r3)
    csrw  interrupt_enable, r4
    li    r4, -1
    sw    r4, -FRAME(sp)
    sw    r4, -8(sp)
    sw    r4, -4(sp)
    .irp n,1,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    li    r\n, 0x100 + \n
    .endr
.site:
    .long 0x00201013
    jal   r0, .failed

.resumed:
    /* Capture every restored register before using any for comparison. */
    .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    sw    r\n, (4 * \n - FRAME)(sp)
    .endr
    la    r9, .current
    lw    r10, 0(r9)
    lw    r11, 8(r10)
    bne   sp, r11, .failed
    lw    r12, 12(r10)
    xori  r12, r12, 1
    csrr  r13, interrupt_enable
    bne   r12, r13, .failed
    addi  r3, sp, -FRAME
    li    r4, 0x500
    jal   r1, .check_registers
    addi  r10, r10, 16
    sw    r10, 0(r9)
    bne   r10, r9, .next
    report_ok
.failed:
    jal   r0, .failed

    /* Check the assembly-to-C boundary before choosing a return frame. */
    .globl rd32_dispatch
rd32_dispatch:
    /* A C prologue must not overwrite a frame from deep in idle. */
    .irp n,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16
    sw    r0, (-4 * \n)(sp)
    .endr
    li    r6, 2
    bne   r4, r6, .failed
    li    r6, 0x00201013
    bne   r5, r6, .failed
    csrr  r6, interrupt_enable
    bne   r6, r0, .failed
    la    r10, .current
    lw    r10, 0(r10)
    lw    r11, 0(r10)
    addi  r6, r3, FRAME
    bne   r6, r11, .failed
    lw    r6, 4(r10)
    bne   sp, r6, .failed
    lw    r6, PC(r3)
    la    r7, .site
    bne   r6, r7, .failed
    lw    r12, 12(r10)
    lw    r6, IE(r3)
    bne   r6, r12, .failed
    lw    r6, 136(r3)
    bne   r6, r0, .failed
    lw    r6, 140(r3)
    bne   r6, r0, .failed
    addi  r13, r1, 0
    li    r4, 0x100
    jal   r1, .check_registers
    lw    r11, 8(r10)
    addi  r3, r11, -FRAME
    /* The selected SP is a saved register, independent of frame placement. */
    li    r4, TASK
    bne   r4, r11, 1f
    addi  r3, r3, -32
1:
    li    r4, 31
1:
    slli  r5, r4, 2
    add   r5, r3, r5
    addi  r6, r4, 0x500
    sw    r6, 0(r5)
    addi  r4, r4, -1
    bne   r4, r0, 1b
    sw    r11, 8(r3)
    la    r6, .resumed
    sw    r6, PC(r3)
    xori  r12, r12, 1
    sw    r12, IE(r3)
    jalr  r0, r13, 0

    /* r3 points at a frame, r4 is the sentinel base, r11 is expected SP. */
.check_registers:
    lw    r5, 0(r3)
    bne   r5, r0, .failed
    lw    r5, 8(r3)
    bne   r5, r11, .failed
    li    r5, 31
1:
    slli  r6, r5, 2
    add   r6, r3, r6
    lw    r6, 0(r6)
    add   r7, r4, r5
    bne   r6, r7, .failed
    addi  r5, r5, -1
    li    r6, 2
    bne   r5, r6, 2f
    li    r5, 1
2:
    bne   r5, r0, 1b
    ret
