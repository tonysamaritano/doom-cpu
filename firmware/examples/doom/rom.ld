INCLUDE memory.ld
ENTRY(_start)
SECTIONS
{
    .text : { *(.text.start) *(.text .text.*) } > ROM
    .rodata : { *(.rodata .rodata.*) } > ROM
    .data : {
        __data_start = .;
        *(.data .data.* .sdata .sdata.*)
        __data_end = .;
    } > SRAM AT> ROM
    __data_load = LOADADDR(.data);

    .doom_whx 0x200000 : { KEEP(*(.doom_whx)) } > ROM

    .bss (NOLOAD) : {
        __bss_start = .;
        . = ALIGN(4);
        __doom_shortptr_base = .;
        /* Encoded short pointer zero denotes NULL. */
        . += 4;
        *(.bss.doom_shortptr)
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
        __bss_end = .;
    } > SRAM
    .doom_zone (NOLOAD) : ALIGN(8) {
        __doom_zone_start = .;
        . += 160K;
        __doom_zone_end = .;
        __doom_shortptr_end = .;
    } > SRAM
    .doom_planes (NOLOAD) : { *(.doom_planes) } > SRAM

    /* LLVM libc owns [_end, __llvm_libc_heap_limit). */
    .doom_heap (NOLOAD) : ALIGN(16) {
        _end = .;
        . = MAX(., __doom_framebuffer_base - 16K);
        __llvm_libc_heap_limit = .;
    } > SRAM
    .doom_stack (NOLOAD) : {
        . += 16K;
        __stack_top = .;
    } > SRAM
    .doom_framebuffer __doom_framebuffer_base (NOLOAD) : {
        *(.doom_framebuffer)
    } > SRAM
}

ASSERT(_start == ORIGIN(ROM), "entry must be at the ROM reset address")
ASSERT(LOADADDR(.data) + SIZEOF(.data) <= ADDR(.doom_whx),
       "firmware overlaps the shareware WHX")
ASSERT(SIZEOF(.doom_whx) >= 36, "shareware WHX is missing its header")
ASSERT(__doom_shortptr_end - __doom_shortptr_base <= 256K,
       "Doom short pointer window exceeds 16 bits")
ASSERT(SIZEOF(.doom_planes) == 2 * 320 * 168,
       "Doom needs two 320 by 168 indexed video planes")
ASSERT(_end + 8K <= __llvm_libc_heap_limit,
       "Doom static RAM overlaps the reserved heap or stack")
ASSERT(__stack_top == ADDR(.doom_framebuffer) && (__stack_top % 16) == 0,
       "Doom needs a 16-byte aligned stack ending at the framebuffer")
ASSERT(SIZEOF(.doom_framebuffer) ==
       (DEFINED(__doom_framebuffer_bytes) ? __doom_framebuffer_bytes : 320 * 200 * 2),
       "Doom framebuffer size does not match the image format")
