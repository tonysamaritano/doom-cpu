    .include "soc.inc"

    /* LLVM libc uses the addresses of these objects as stream identities. */
    .bss
    .globl __llvm_libc_stdin_cookie
__llvm_libc_stdin_cookie:
    .space 1
    .globl __llvm_libc_stdout_cookie
__llvm_libc_stdout_cookie:
    .space 1
    .globl __llvm_libc_stderr_cookie
__llvm_libc_stderr_cookie:
    .space 1

    .text
    .globl __llvm_libc_stdio_write
__llvm_libc_stdio_write:
    /* stdout and stderr share uart0. r4 is the buffer, r5 is its size. */
    addi  r6, r4, 0
    addi  r7, r5, 0
    addi  r8, r5, 0
    li    r5, UART0_BASE
    addi  sp, sp, -16
    sw    r1, 12(sp)
.Lnext:
    beq   r7, r0, .Ldone
    lbu   r3, 0(r6)
    jal   r1, uart_tx_byte
    addi  r6, r6, 1
    addi  r7, r7, -1
    jal   r0, .Lnext
.Ldone:
    addi  r3, r8, 0
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret
