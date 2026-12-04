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
    .bss (NOLOAD) : {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
        __bss_end = .;
    } > SRAM
}
ASSERT(_start == ORIGIN(ROM), "entry must be at the ROM reset address")

/* Minimum SRAM headroom for calls. Images may override it with --defsym. */
PROVIDE(__stack_reserve = 2048);
ASSERT(__stack_reserve > 0 && (__stack_reserve % 16) == 0,
       "stack reservation must be positive and 16-byte aligned")
ASSERT(__bss_end + __stack_reserve <= ORIGIN(SRAM) + LENGTH(SRAM),
       "static SRAM overlaps the reserved stack")
