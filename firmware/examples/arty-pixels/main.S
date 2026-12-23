/* Standalone 320x200 indexed rendering benchmark. No stack or runtime.
   r5 is the UART, r6..r7 delimit the frame, r7 and r8 point at the two
   256-byte tables, r10 is the frame number and r11 is the frame count. */
    .include "soc.inc"
    .equ WIDTH, 320
    .equ HEIGHT, 200
    .equ PIXELS, WIDTH * HEIGHT
    .if PIXELS + 512 > SRAM0_SIZE
    .error "Frame and lookup tables do not fit in SRAM"
    .endif

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r6, SRAM0_BASE
    li    r7, SRAM0_BASE + PIXELS
    addi  r8, r7, 256

    /* Build a texture and a color translation table before timing. */
    addi  r13, r7, 0
    li    r14, 17
    li    r15, 23
tables:
    sb    r14, 0(r13)
    sb    r15, 256(r13)
    addi  r14, r14, 13
    addi  r15, r15, 7
    addi  r13, r13, 1
    bne   r13, r8, tables

command:
    lbu   r4, 4(r5)
    andi  r4, r4, 2
    beq   r4, r0, command
    lbu   r3, 0(r5)
    li    r4, '?'
    beq   r3, r4, identify
    li    r4, 'r'
    beq   r3, r4, readback

    /* Lowercase renders one frame. Uppercase runs a batch long enough
       to amortize USB buffering, including the much faster packed loop. */
    li    r10, 0
    li    r11, 1
    andi  r4, r3, 32
    bne   r4, r0, select
    li    r11, 512
    li    r4, 'W'
    bne   r3, r4, select
    li    r11, 16384
select:
    ori   r12, r3, 32
    li    r4, 'w'
    beq   r12, r4, packed
    li    r4, 'b'
    beq   r12, r4, bytes
    li    r4, 's'
    beq   r12, r4, spans
    li    r4, 'c'
    beq   r12, r4, columns
    li    r3, '!'
    jal   r1, uart_tx_byte
    jal   r0, command

identify:
    li    r3, 'P'
    jal   r1, uart_tx_byte
    li    r3, 'I'
    jal   r1, uart_tx_byte
    li    r3, 'X'
    jal   r1, uart_tx_byte
    li    r3, '1'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, command

/* Packed control. Eight stores per loop, four precomputed indices per word. */
packed:
    li    r14, 0x01010101
    li    r15, 0x03020100
    jal   r1, uart_tx_byte
packed_frame:
    addi  r13, r6, 0
    andi  r16, r10, 255
    mul   r16, r16, r14
    xor   r16, r16, r15
packed_loop:
    sw    r16, 0(r13)
    sw    r16, 4(r13)
    sw    r16, 8(r13)
    sw    r16, 12(r13)
    sw    r16, 16(r13)
    sw    r16, 20(r13)
    sw    r16, 24(r13)
    sw    r16, 28(r13)
    addi  r13, r13, 32
    bne   r13, r7, packed_loop
    addi  r10, r10, 1
    bne   r10, r11, packed_frame
    jal   r0, finish

/* Scalar control. Increment the index, store one byte and branch per pixel. */
bytes:
    jal   r1, uart_tx_byte
byte_frame:
    addi  r13, r6, 0
    addi  r14, r10, 0
byte_loop:
    sb    r14, 0(r13)
    addi  r14, r14, 1
    addi  r13, r13, 1
    bne   r13, r7, byte_loop
    addi  r10, r10, 1
    bne   r10, r11, byte_frame
    jal   r0, finish

/* Same shader in both directions. The texture coordinate is x + 3*y + frame.
   r14/r15 advance the texture, r16/r17 advance the destination, and
   r18/r19 count pixels per line and lines per frame, respectively. */
spans:
    li    r14, 1
    li    r15, 3
    li    r16, 1
    li    r17, WIDTH
    li    r18, WIDTH
    li    r19, HEIGHT
    jal   r0, textured
columns:
    li    r14, 3
    li    r15, 1
    li    r16, WIDTH
    li    r17, 1
    li    r18, HEIGHT
    li    r19, WIDTH
textured:
    li    r26, 32
    jal   r1, uart_tx_byte
texture_frame:
    addi  r13, r6, 0
    addi  r20, r10, 0
    addi  r21, r19, 0
line:
    addi  r22, r18, 0
    addi  r23, r13, 0
    addi  r24, r20, 0
pixel:
    andi  r25, r24, 255
    d.lbux r25, r7, r25
    add   r24, r24, r14
    li    r27, 0
    bltu  r25, r26, store_pixel
    d.lbux r27, r8, r25
store_pixel:
    addi  r22, r22, -1
    sb    r27, 0(r23)
    add   r23, r23, r16
    bne   r22, r0, pixel
    add   r13, r13, r17
    add   r20, r20, r15
    addi  r21, r21, -1
    bne   r21, r0, line
    addi  r10, r10, 1
    bne   r10, r11, texture_frame

/* End the interval, then send the actual loop count. The image alone
   repeats every 256 frames. Both count and checksum are little-endian. */
finish:
    li    r3, '.'
    jal   r1, uart_tx_byte
    addi  r3, r10, 0
    jal   r1, uart_tx_byte
    srli  r3, r10, 8
    jal   r1, uart_tx_byte
    addi  r13, r6, 0
    li    r14, 0x811c9dc5
    li    r15, 0x01000193
checksum:
    lw    r16, 0(r13)
    addi  r13, r13, 4
    xor   r14, r14, r16
    mul   r14, r14, r15
    bne   r13, r7, checksum
    li    r13, 4
send_checksum:
    addi  r3, r14, 0
    jal   r1, uart_tx_byte
    srli  r14, r14, 8
    addi  r13, r13, -1
    bne   r13, r0, send_checksum
    jal   r0, command

readback:
    addi  r13, r6, 0
send_pixel:
    lbu   r3, 0(r13)
    jal   r1, uart_tx_byte
    addi  r13, r13, 1
    bne   r13, r7, send_pixel
    jal   r0, command
