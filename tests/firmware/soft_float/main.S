    .include "soc.inc"
    .include "report_ok.inc"

    .macro expect_word reg, value
    li    r12, \value
    bne   \reg, r12, .Lfail
    .endm

    .text
    .globl main
main:
    addi  sp, sp, -16
    sw    r1, 12(sp)

    /* Check NaN payload arguments and distinct return patterns across C calls. */
    li    r3, 0x7fc12345
    jal   r1, call_f32
    expect_word r3, 0x80000000
    li    r3, 0x89abcdef
    li    r4, 0x7ff81234
    jal   r1, call_f64
    expect_word r3, 0x76543210
    expect_word r4, 0x80012345

    jal   r1, call_with_promoted_argument

    .irp reg,3,4,5,6,7,8,9
    addi  r\reg, r0, \reg - 2
    .endr
    /* The promoted double straddles r10 and 0(sp), before the stack-only tail. */
    li    r10, 0xa0000000
    li    r11, 0xc0323456
    sw    r11, 0(sp)
    li    r11, 0x13579bdf
    sw    r11, 4(sp)
    jal   r1, read_promoted_argument
    expect_word r3, 1

    report_ok
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret

    .globl check_f32_argument
check_f32_argument:
    expect_word r3, 0x7fc12345
    li    r3, 0x80000000
    ret

    .globl check_f64_argument
check_f64_argument:
    expect_word r3, 0x89abcdef
    expect_word r4, 0x7ff81234
    li    r3, 0x76543210
    li    r4, 0x80012345
    ret

    .globl check_promoted_argument
check_promoted_argument:
    expect_word r9, 7
    expect_word r10, 0xa0000000
    lw    r11, 0(sp)
    expect_word r11, 0xc0323456
    lw    r11, 4(sp)
    expect_word r11, 0x13579bdf
    ret

.Lfail:
    jal   r0, .Lfail
