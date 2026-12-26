#include <nuttx/arch.h>
#include <nuttx/board.h>

#include "../common/serial.h"

void rd32_board_preinit(void)
{
    rd32_serial_capture();
}

void board_early_initialize(void)
{
    // The RAM log is ready. The idle task will open stdio next.
    if (rd32_serial_register() < 0)
    {
        up_irq_save();
        up_puts("Console registration failed\n");
        for (;;)
        {
        }
    }
}
