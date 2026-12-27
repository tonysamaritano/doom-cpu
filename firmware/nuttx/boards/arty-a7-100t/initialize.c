#include <nuttx/arch.h>
#include <nuttx/board.h>

#include "../common/serial.h"
#ifdef CONFIG_RD32_ETHERNET
#include "../common/ethernet.h"
#include <nuttx/fs/fs.h>
#endif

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
#ifdef CONFIG_RD32_ETHERNET
    if (nx_mount(NULL, "/proc", "procfs", 0, NULL) < 0)
        up_puts("Mounting procfs failed\n");
    // Locally administered unicast address for one board on a private cable.
    static const uint8_t mac[] = {0x02, 0x52, 0x44, 0x33, 0x32, 0x01};
    if (rd32_ethernet_register(mac) < 0)
        up_puts("Ethernet registration failed\n");
#endif
}
