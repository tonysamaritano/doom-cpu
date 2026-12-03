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
