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

/* STACK aliases SRAM unless the profile supplies a separate stack. */
__stack_top = ORIGIN(STACK) + LENGTH(STACK);
PROVIDE(__stack_reserve = 2048);
ASSERT((__stack_top % 16) == 0, "stack top must be 16-byte aligned")
ASSERT(__stack_reserve > 0 && (__stack_reserve % 16) == 0,
       "stack reservation must be positive and 16-byte aligned")
ASSERT(__stack_reserve <= LENGTH(STACK), "stack reservation exceeds stack region")
__data_limit = ORIGIN(SRAM) + LENGTH(SRAM)
               - (ORIGIN(STACK) == ORIGIN(SRAM) ? __stack_reserve : 0);
ASSERT(__bss_end <= __data_limit,
       "static SRAM overlaps the reserved stack")

/* RD32I LLVM libc needs 8-byte alignment and at least 24 bytes: the first
   block header, two free-list links, and the final block header. */
PROVIDE(_end = ALIGN(__bss_end, 8));
PROVIDE(__llvm_libc_heap_limit = __data_limit);
ASSERT(!DEFINED(__llvm_libc_heap_limit) ||
       ALIGN(__bss_end, 8) + 24 <= __data_limit,
       "static SRAM leaves insufficient space for the libc heap")
