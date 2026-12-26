/* The loader accepts one word-aligned image at the start of ROM.
   SRAM holds initialized data, BSS and the flat kernel's heap. */
INCLUDE memory.ld
ENTRY(_start)
EXTERN(_start)
SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
        . = ALIGN(4);
    } > ROM
    .rodata : {
        *(.rodata .rodata.*)
        . = ALIGN(4);
    } > ROM
    .data : ALIGN(4) {
        __data_start = .;
        *(.data .data.* .sdata .sdata.*)
        . = ALIGN(4);
        __data_end = .;
    } > SRAM AT> ROM
    __data_load = LOADADDR(.data);
    .bss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
        . = ALIGN(16);
        __heap_start = .;
    } > SRAM
    __heap_end = ORIGIN(SRAM) + LENGTH(SRAM);
    __idle_top = ORIGIN(STACK) + LENGTH(STACK);
    __idle_base = __idle_top - __idle_size;
    /* Even a frame saved at the idle limit must clear the IRQ prologue. */
    __idle_guard = __idle_base - __frame_size;
    __irq_top = __idle_guard;
    __irq_base = __irq_top - __irq_size;
    __irq_guard = __irq_base - 16;

    .comment 0 : { *(.comment) }
    .symtab 0 : { *(.symtab) }
    .strtab 0 : { *(.strtab) }
    .shstrtab 0 : { *(.shstrtab) }
}
ASSERT(_start == ORIGIN(ROM), "entry must match the ROM loader")
ASSERT(__data_load % 4 == 0, "unaligned data load address")
ASSERT(__heap_start < __heap_end, "no writable memory left for the heap")
ASSERT(__idle_size > 0 && __irq_size > 0, "both stacks must be present")
/* A trap during teardown needs its frame plus space for live calls and panic. */
ASSERT(__irq_size >= __frame_size + 1536, "interrupt stack too small for trap handling")
ASSERT(__idle_top - __irq_guard <= LENGTH(STACK), "stacks and guards exceed scratch")
ASSERT((__idle_top | __idle_base | __irq_base) % 16 == 0, "stacks must be 16-byte aligned")
