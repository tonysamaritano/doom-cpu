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
    /* Discard writes and report the byte count to libc. */
    addi  r3, r5, 0
    ret
