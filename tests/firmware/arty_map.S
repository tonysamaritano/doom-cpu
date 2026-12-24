    .include "soc.inc"

    /* Probe the physical ABI independently of the RTL decoder. The loader
       sees only the image allocation, scratch RAM, boot ROM and UART. */
    .equ GFX, 0x10040000
    .equ TP1, 0x40000040
    .equ PERF, 0x40000080
    .equ LCD, 0x400000a0

    .macro seed word
    li    r6, \word
    sw    r6, 0(r6)
    .endm

    .macro check word
    li    r6, \word
    lw    r9, 0(r6)
    bne   r9, r6, .failed
    .endm

    /* Each bad access must trap before a younger store reaches scratch.
       Falling through, clobbering the load destination or changing the
       sentinel all fail independently. */
    .macro fault op, address, cause
    li    r14, -1
    li    r16, \cause
    li    r17, \address
    la    r18, .access\@
.access\@:
    \op   r14, 0(r17)
    sw    r0, 0(r7)
    jal   r0, .failed
    lw    r20, 0(r7)
    bne   r20, r7, .failed
    li    r20, -1
    bne   r14, r20, .failed
    .endm

    .macro hole address
    fault lw, \address, 5
    fault sw, \address, 7
    .endm

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    /* Headless starts here at zero. The LCD simulator starts a copy in
       DDR. Both jump to ROM word one, with the original PC + 4 in r31. */
    jalr  r31, r0, 4
    li    r7, SRAM0_BASE
    la    r20, .handler
    csrw  trap_vector, r20

    /* The first instruction and last word must survive ignored stores. */
    li    r5, ROM0_BASE + ROM0_SIZE - 4
    sw    r0, 0(r0)
    sw    r0, 0(r5)
    lw    r8, 0(r0)
    lw    r9, 0(r5)
    la    r10, .first
    lw    r10, 0(r10)
    beq   r8, r0, .failed
    bne   r8, r10, .failed
    li    r10, 0x51abc234
    bne   r9, r10, .failed

    /* Keep the DDR instruction word unchanged. Write all the boundary
       addresses before reading any back so aliases cannot pass. */
    li    r5, GAME_BASE
    sw    r8, 0(r5)
    .irp probe,seed,check
    \probe SRAM0_BASE             /* Younger stores target this sentinel. */
    \probe 0x1000fffc
    \probe GFX
    \probe 0x1007fffc
    \probe 0x207ffffc             /* Last word of the game image allocation. */
    \probe 0x20800000
    \probe 0x21fffffc
    \probe 0x22000000             /* First and last words of the data allocation. */
    \probe 0x227ffffc
    \probe 0x22800000
    \probe 0x2ffffffc             /* Last physical DDR word. */
    .endr
    lw    r9, 0(r5)
    bne   r9, r8, .failed

    /* Test both ends of every gap in the 32-bit address space. */
    hole  0x00004000
    hole  0x0ffffffc
    hole  0x10010000
    hole  0x1003fffc
    hole  0x10080000
    hole  0x1ffffffc
    hole  0x30000000
    hole  0x3ffffffc
    hole  0x40000008
    hole  0x4000003c
    hole  0x400000b0
    hole  0xfffffffc

    /* UART DATA is empty and STATUS reports TX space. */
    li    r5, UART0_BASE
    lw    r6, 0(r5)
    bne   r6, r0, .failed
    lw    r6, 4(r5)
    li    r9, 1
    bne   r6, r9, .failed
    sw    r0, 4(r5)

    /* DEST is write-only. Flush its posted write through STATUS, then
       check the final defined register and the reserved last word. */
    li    r6, TP1
    sw    r7, 0(r6)
    lw    r8, 0x1c(r6)
    bne   r8, r0, .failed
    sw    r9, 0x38(r6)
    fault lw, TP1, 5
    fault sb, TP1, 7
    hole  0x4000007c

    /* Word zero snapshots the counters. Only DDR retirement starts them. */
    li    r6, PERF
    lw    r10, 0(r6)
    lw    r12, 4(r6)
    lw    r11, 0x1c(r6)
    lw    r13, 4(r6)
    bne   r12, r13, .failed
    fault sw, PERF, 7
    fault sw, 0x4000009c, 7
    li    r6, 4
    bne   r31, r6, .lcd
    bne   r10, r0, .failed
    bne   r11, r0, .failed
    hole  LCD
    hole  0x400000a4
    hole  0x400000a8
    hole  0x400000ac
    li    r6, 'H'
    jal   r0, .report

.lcd:
    beq   r10, r0, .failed
    beq   r11, r0, .failed
    beq   r12, r0, .failed
    li    r6, PERF
    lw    r13, 0(r6)
    bgeu  r10, r13, .failed
    lw    r13, 4(r6)
    bgeu  r12, r13, .failed
    li    r6, LCD
    lw    r8, 0(r6)
    bne   r8, r9, .failed
    lw    r8, 12(r6)
    bne   r8, r0, .failed
    sw    r0, 0(r6)
    sw    r9, 4(r6)
    fault sw, LCD, 7              /* Reserved configuration bits. */
    fault sb, LCD, 7
    fault lw, 0x400000a4, 5       /* Palette is write-only. */
    fault sw, 0x400000a4, 7      /* Palette index exceeds eight bits. */
    fault sw, 0x400000a8, 7      /* PRESENT is read-only. */
    fault sw, 0x400000ac, 7
    li    r6, 'L'
    jal   r0, .report

.handler:
    csrr  r20, trap_cause
    bne   r20, r16, .failed
    csrr  r20, trap_value
    bne   r20, r17, .failed
    csrr  r20, trap_pc
    bne   r20, r18, .failed
    addi  r20, r20, 12
    csrw  trap_pc, r20
    tret

.failed:
    li    r6, '!'
.report:
    li    r5, UART0_BASE
    sw    r6, 0(r5)
.stop:
    jal   r0, .stop
.first:
    jalr  r31, r0, 4
    .org ROM0_SIZE - 4
    .long 0x51abc234
