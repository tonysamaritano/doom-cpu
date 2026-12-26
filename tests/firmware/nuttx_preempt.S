    /* Exercise the real voluntary switch between samples of the wake flag. */
    .macro callee op
    \op r1, 0(sp)
    .irp n,20,21,22,23,24,25,26,27,28,29,30,31
    \op r\n, (4 * (\n - 17))(sp)
    .endr
    .endm

    .macro sentinels check
    .irp n,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    .if \check
    li    r3, 257 * \n
    bne   r\n, r3, .Lfail
    .else
    li    r\n, 257 * \n
    .endif
    .endr
    .endm

    .text
    .globl hold_registers, spin_start, spin_end
hold_registers:
    addi  sp, sp, -64
    callee sw
    sw    sp, 4(sp)
    sentinels 0
spin_start:
    la    r1, activity
    lw    r3, 0(r1)
    addi  r3, r3, 1
    sw    r3, 0(r1)
    lw    r3, 4(r1)
    bne   r3, r0, spin_end
    jal   r1, rd32_switch
    jal   r0, spin_start
spin_end:
    lw    r3, 4(sp)
    bne   sp, r3, .Lfail
    sentinels 1
    li    r3, 0
    jal   r0, .Lout
.Lfail:
    li    r3, 1
.Lout:
    callee lw
    addi  sp, sp, 64
    ret
