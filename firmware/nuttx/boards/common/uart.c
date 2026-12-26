#include <nuttx/arch.h>
#include <rd32_soc.h>

void up_lowputc(int ch)
{
    // The UART holds off acceptance while its transmit buffer is full.
    *(volatile uint8_t *)(uintptr_t)UART0_BASE = (uint8_t)ch;
}

void up_putc(int ch)
{
    up_lowputc(ch);
}

void up_nputs(const char *str, size_t len)
{
    while (len && *str)
    {
        up_putc(*str++);
        --len;
    }
}
