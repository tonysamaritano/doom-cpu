#include <nuttx/arch.h>

void up_initialize(void)
{
    // nx_start has already initialized the heap, IRQs and clock. The boot
    // console is registered by drivers_initialize immediately after this hook.
}
