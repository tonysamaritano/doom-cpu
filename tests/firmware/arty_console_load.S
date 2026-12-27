    .include "soc.inc"
    .include "report_ok.inc"

    /* One image for the normal and shallow FIFOs. The first byte selects
       idle-before-PRESENT ('I') or the deliberately blocking owner ('B').
       The handler owns r16..r28. The foreground takes its snapshot masked. */
    .equ TICK, IRQ_TIMER_HZ / 100
    .equ LCD_PRESENT, 8
    .equ LCD_FAST, 8
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    la    r9, .handler
    csrw  trap_vector, r9
    li    r5, UART0_BASE
    li    r6, LCD_BASE
    li    r7, SRAM0_BASE
    li    r8, IRQ_TIMER_BASE
    li    r14, 0                      /* DDR byte offset */
    li    r15, 0                      /* snapshots */
    li    r16, 0                      /* payload bytes */
    li    r17, '!'                    /* next sequence value */
    li    r18, 0                      /* discontinuities */
    li    r19, 0                      /* overruns */
    li    r23, 0                      /* maximum bytes drained in one entry */
    li    r24, 0                      /* timer ticks */
    li    r25, 0                      /* mode, zero until the first byte */
    li    r28, 0                      /* longest interval between pops */
    li    r29, 0                      /* longest masked presentation */

    /* Finish panel initialization before inviting a continuous stream. */
    li    r9, LCD_FAST
    sw    r9, 0(r6)
    lw    r9, LCD_PRESENT(r6)
.initializing:
    lw    r9, 0(r6)
    andi  r9, r9, 1
    beq   r9, r0, .initializing
    lw    r10, IRQ_TIMER_COUNT_LO(r8)
    li    r9, TICK
    add   r26, r10, r9
    sw    r26, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
    li    r9, (IRQ_TIMER | IRQ_UART_RX | IRQ_UART_ERROR)
    sw    r9, IRQ_TIMER_ENABLE(r8)
    li    r9, 1
    csrw  interrupt_enable, r9
    li    r3, 'R'
    jal   r1, uart_tx_byte
    li    r3, 'X'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
.wait_mode:
    beq   r25, r0, .wait_mode
    li    r9, 'B'
    beq   r25, r9, .present
    li    r9, 'I'
    bne   r25, r9, .failed
.loop:
    li    r9, 'B'
    beq   r25, r9, .present
    lw    r9, 0(r6)
    andi  r9, r9, 1
    beq   r9, r0, .traffic
.present:
    /* Hold a critical section for another 20,000 clocks after snapshot.
       This exceeds a half-size FIFO's margin even with an idle panel. */
    csrw  interrupt_enable, r0
    lw    r30, IRQ_TIMER_COUNT_LO(r8)
    lw    r9, LCD_PRESENT(r6)
    lw    r31, IRQ_TIMER_COUNT_LO(r8)
    li    r11, 20000
.hold:
    lw    r9, IRQ_TIMER_COUNT_LO(r8)
    sub   r9, r9, r31
    bltu  r9, r11, .hold
    lw    r9, IRQ_TIMER_COUNT_LO(r8)
    sub   r9, r9, r30
    li    r11, 1
    csrw  interrupt_enable, r11
    addi  r15, r15, 1
    bltu  r9, r29, .traffic
    addi  r29, r9, 0
.traffic:
    /* Cross cache lines and check the loaded value after each store. */
    li    r9, 512
    li    r13, 0xfffc
.word:
    add   r11, r7, r14
    sw    r9, 0(r11)
    lw    r12, 0(r11)
    bne   r12, r9, .failed
    addi  r14, r14, 36
    and   r14, r14, r13
    addi  r9, r9, -1
    bne   r9, r0, .word

    /* End on sustained silence so even a lossy case can report normally. */
    csrw  interrupt_enable, r0
    lw    r9, IRQ_TIMER_COUNT_LO(r8)
    sub   r9, r9, r27
    li    r11, 2000000
    bgeu  r9, r11, .report
    li    r9, 1
    csrw  interrupt_enable, r9
    jal   r0, .loop

.handler:
    csrr  r20, trap_cause
    li    r21, 0x8000000b
    bne   r20, r21, .failed
    lw    r20, IRQ_TIMER_PENDING(r8)
    lw    r21, IRQ_TIMER_ENABLE(r8)
    and   r20, r20, r21
    beq   r20, r0, .failed            /* empty interrupt */
    andi  r21, r20, IRQ_TIMER
    beq   r21, r0, .errors
    li    r21, TICK                  /* advance from deadline, not entry */
    add   r26, r26, r21
    sw    r26, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
    addi  r24, r24, 1
.errors:
    andi  r21, r20, IRQ_UART_ERROR
    beq   r21, r0, .receive
    lbu   r21, IRQ_UART_STATUS(r5)
    andi  r21, r21, (IRQ_UART_OVERRUN | IRQ_UART_FRAMING)
    li    r22, IRQ_UART_OVERRUN      /* only FIFO overrun is expected */
    bne   r21, r22, .failed
    sb    r22, IRQ_UART_STATUS(r5)
    addi  r19, r19, 1
.receive:
    li    r20, 0
.drain:
    lbu   r21, IRQ_UART_STATUS(r5)
    andi  r21, r21, IRQ_UART_RX_VALID
    beq   r21, r0, .drained
    lbu   r21, 0(r5)
    addi  r20, r20, 1
    bne   r25, r0, .payload
    addi  r25, r21, 0
    lw    r27, IRQ_TIMER_COUNT_LO(r8)
    jal   r0, .drain
.payload:
    lw    r22, IRQ_TIMER_COUNT_LO(r8)
    sub   r27, r22, r27
    bltu  r27, r28, .gap
    addi  r28, r27, 0
.gap:
    addi  r27, r22, 0
    addi  r16, r16, 1
    beq   r21, r17, .next
    addi  r18, r18, 1
.next:
    addi  r17, r21, 1
    li    r22, 'z'
    bne   r17, r22, .drain
    li    r17, '!'
    jal   r0, .drain
.drained:
    bltu  r20, r23, .return
    addi  r23, r20, 0
.return:
    tret

    .macro counter reg
    addi  r13, \reg, 0
    jal   r1, .hex
    .endm
.report:
    lw    r9, IRQ_TIMER_COUNT_LO(r8)
    sub   r10, r9, r10
    li    r11, PERF_BASE
    lw    r12, 0(r11)                /* latch the performance counters */
    lw    r12, 24(r11)               /* data cache misses */
    counter r16
    counter r18
    counter r19
    counter r23
    counter r24
    counter r15
    counter r28
    counter r29
    counter r10
    counter r12
    report_ok
.stop:
    jal   r0, .stop
.failed:
    csrw  interrupt_enable, r0
    li    r3, 'F'
    jal   r1, uart_tx_byte
    jal   r0, .stop
.hex:
    addi  r11, r1, 0
    li    r9, 32
.digit:
    addi  r9, r9, -4
    srl   r3, r13, r9
    andi  r3, r3, 15
    addi  r3, r3, '0'
    li    r4, 58
    bltu  r3, r4, .send
    addi  r3, r3, 39
.send:
    jal   r1, uart_tx_byte
    bne   r9, r0, .digit
    addi  r1, r11, 0
    li    r3, 10
    jal   r0, uart_tx_byte
