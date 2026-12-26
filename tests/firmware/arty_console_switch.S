    .include "soc.inc"
    .include "report_ok.inc"

    /* Alternate two DDR stacks at one voluntary switch site. On odd
       offsets the timer preempts the interrupted task as well. */
    .equ SWITCH, 0x00201013
    .equ OFFSET_BITS, 10
    .equ OFFSETS, (1 << OFFSET_BITS)
    .equ A_TOP, SRAM0_BASE + 0x4000
    .equ B_TOP, SRAM0_BASE + 0x8000
    .equ FRAME, 144
    .equ SAVED_PC, 128
    .equ SAVED_IE, 132
    /* Shared words follow the two saved stack pointers. */
    .equ CURRENT, 8
    .equ IRQS, 12
    .equ AT_SITE, 16
    .equ AFTER_SITE, 20
    .equ A_CALLS, 24
    .equ OFFSET, 28
    .equ LAST_PC, 32

    .macro sentinels action, tag
    .irp n,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27
    .ifc \action,load
    li    r\n, \tag + 257 * \n
    .else
    li    r28, \tag + 257 * \n
    .ifc \action,store
    sw    r28, (4 * \n)(r2)
    .else
    bne   r\n, r28, .failed
    .endif
    .endif
    .endr
    .endm

    .macro check_task top, tag
    sentinels check, \tag
    li    r28, \top
    bne   r2, r28, .failed
    csrr  r28, interrupt_enable
    li    r29, 1
    bne   r28, r29, .failed
    .endm

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    la    r3, .handler
    csrw  trap_vector, r3
    li    r4, SRAM0_BASE
    .irp word,CURRENT,IRQS,AT_SITE,AFTER_SITE,A_CALLS
    sw    r0, \word(r4)
    .endr

    /* Prepare B for its first return from A's trap. */
    li    r2, B_TOP - FRAME
    sw    r2, 4(r4)
    sentinels store, 0x59590000
    li    r6, B_TOP
    sw    r6, 8(r2)
    la    r6, .task_b
    sw    r6, SAVED_PC(r2)
    li    r6, 1
    sw    r6, SAVED_IE(r2)
    li    r5, IRQ_TIMER_BASE
    sw    r6, IRQ_TIMER_ENABLE(r5)

    li    r2, A_TOP
    sentinels load, 0xa6a60000
    li    r31, 0
.sweep:
    csrw  interrupt_enable, r0
    li    r28, SRAM0_BASE
    sw    r31, OFFSET(r28)
    li    r29, IRQ_TIMER_BASE
    lw    r30, IRQ_TIMER_COUNT_LO(r29)
    addi  r30, r30, 1
    andi  r28, r31, (OFFSETS - 1)
    add   r30, r30, r28
    sw    r30, IRQ_TIMER_COMPARE_LO(r29)
    sw    r0, IRQ_TIMER_COMPARE_HI(r29)
    /* Replay the same deadlines inside a critical section. Task B still
       runs enabled. A must regain its own mask before it can leave. */
    srli  r28, r31, OFFSET_BITS
    xori  r28, r28, 1
    csrw  interrupt_enable, r28
    jal   r1, .switch
    csrr  r28, interrupt_enable
    srli  r29, r31, OFFSET_BITS
    xori  r29, r29, 1
    bne   r28, r29, .failed
    li    r28, 1
    csrw  interrupt_enable, r28
    check_task A_TOP, 0xa6a60000

    /* Exactly one timer delivery and one voluntary A request per offset. */
    li    r28, SRAM0_BASE
    addi  r29, r31, 1
.wait:
    lw    r30, IRQS(r28)
    bltu  r30, r29, .wait
    bne   r30, r29, .failed
    lw    r30, A_CALLS(r28)
    bne   r30, r29, .failed
    addi  r31, r31, 1
    andi  r29, r31, (OFFSETS - 1)
    bne   r29, r0, .sweep
    csrw  interrupt_enable, r0
    lw    r30, AT_SITE(r28)
    beq   r30, r0, .failed
    lw    r30, AFTER_SITE(r28)
    beq   r30, r0, .failed
    /* Each pass must reach A's wait loop after both switches. */
    lw    r30, LAST_PC(r28)
    la    r29, .wait
    beq   r30, r29, .pass_done
    addi  r29, r29, 4
    bne   r30, r29, .failed
.pass_done:
    li    r29, OFFSETS
    beq   r31, r29, .sweep
    report_ok
.stop:
    jal   r0, .stop
.failed:
    csrw  interrupt_enable, r0
    li    r5, UART0_BASE
    li    r3, 'F'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .stop

.task_b:
    check_task B_TOP, 0x59590000
    jal   r1, .switch
    jal   r0, .task_b
.switch:
    .long SWITCH
    jalr  r0, r1, 0

    .macro registers op
    .irp n,1,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    \op   r\n, (4 * \n)(r2)
    .endr
    .endm

    .macro increment word
    lw    r7, \word(r9)
    addi  r7, r7, 1
    sw    r7, \word(r9)
    .endm

.handler:
    addi  r2, r2, -FRAME
    registers sw
    addi  r3, r2, FRAME
    sw    r3, 8(r2)
    csrr  r3, trap_pc
    csrr  r4, trap_cause
    csrr  r5, interrupt_enable
    sw    r5, SAVED_IE(r2)
    li    r9, SRAM0_BASE
    lw    r10, CURRENT(r9)
    la    r8, .switch

    /* An interrupt at the switch instruction must resume at that word. */
    li    r6, 0x8000000b
    beq   r4, r6, .timer
    li    r6, 2
    bne   r4, r6, .failed
    csrr  r7, trap_value
    li    r6, SWITCH
    bne   r7, r6, .failed
    bne   r3, r8, .failed
    addi  r3, r3, 4
    bne   r10, r0, .swap
    increment A_CALLS
    jal   r0, .swap

.timer:
    sw    r3, LAST_PC(r9)
    li    r6, IRQ_TIMER_BASE
    lw    r7, IRQ_TIMER_PENDING(r6)
    andi  r7, r7, IRQ_TIMER
    beq   r7, r0, .failed
    li    r7, -1
    sw    r7, IRQ_TIMER_COMPARE_LO(r6)
    sw    r7, IRQ_TIMER_COMPARE_HI(r6)
    increment IRQS
    bne   r3, r8, 1f
    increment AT_SITE
1:  addi  r8, r8, 4
    bne   r3, r8, 2f
    increment AFTER_SITE
2:  lw    r7, OFFSET(r9)
    andi  r7, r7, 1
    bne   r7, r0, .swap
    sw    r3, SAVED_PC(r2)
    jal   r0, .restore
.swap:
    sw    r3, SAVED_PC(r2)
    slli  r7, r10, 2
    add   r7, r7, r9
    sw    r2, 0(r7)
    xori  r10, r10, 1
    sw    r10, CURRENT(r9)
    xori  r7, r7, 4
    lw    r2, 0(r7)
.restore:
    lw    r3, SAVED_PC(r2)
    csrw  trap_pc, r3
    lw    r3, SAVED_IE(r2)
    csrw  interrupt_enable, r3
    registers lw
    lw    r2, 8(r2)
    tret
