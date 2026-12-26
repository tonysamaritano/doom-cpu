#include <nuttx/arch.h>

#include "trap.h"

// A panic can interrupt stdio or the allocator. Use the low console directly.
static void put_word(uintreg_t word)
{
    for (int shift = 28; shift >= 0; shift -= 4)
    {
        up_putc("0123456789abcdef"[(word >> shift) & 15]);
    }
}

void rd32_report_fault(uintreg_t cause, uintreg_t value, uintreg_t pc)
{
    up_puts("Trap cause=");
    put_word(cause);
    up_puts(" value=");
    put_word(value);
    up_puts(" PC=");
    put_word(pc);
    up_putc('\n');
}

void up_dump_register(void *context)
{
    const uintreg_t *regs = context;
    up_puts("PC=");
    put_word(regs[REG_PC]);
    up_puts(" SP=");
    put_word(up_getusrsp(context));
    up_puts(" IE=");
    put_word(regs[REG_IE]);
    up_putc('\n');
    for (unsigned i = 0; i < 32; ++i)
    {
        up_putc('r');
        up_putc('0' + i / 10);
        up_putc('0' + i % 10);
        up_putc('=');
        put_word(regs[i]);
        up_putc(i % 4 == 3 ? '\n' : ' ');
    }
}
