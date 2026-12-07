    .section .rodata.doom_wad,"a",@progbits
    .balign 4
    .globl __doom_wad_start, __doom_wad_end
__doom_wad_start:
    .incbin "doom1.wad"
__doom_wad_end:
