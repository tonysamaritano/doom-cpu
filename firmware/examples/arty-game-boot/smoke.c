/* First DDR-resident program. Exercise the data cache and the CPU's
 * graphics aperture before transferring the larger game image. */
#include "readback.h"

static volatile uint32_t words[16384];
static volatile uint8_t *const frame =
    (volatile uint8_t *)(uintptr_t)GRAPHICS_BASE;

static int check_memory(void)
{
    for (unsigned pass = 0; pass < 2; ++pass)
    {
        uint32_t pattern = pass ? 0x5aa55aa5u : 0xa55aa55au;
        for (unsigned i = 0; i < sizeof(words) / sizeof(*words); ++i)
            words[i] = pattern ^ i;
        for (unsigned i = 0; i < sizeof(words) / sizeof(*words); ++i)
            if (words[i] != (pattern ^ i))
                return 0;
    }
    return 1;
}

void main(void)
{
    if (!check_memory())
    {
        send_line("FAIL");
        return;
    }
    for (unsigned y = 0; y < 200; ++y)
        for (unsigned x = 0; x < 320; ++x)
            frame[y * 320 + x] = x + 17 * y + (x >> 8);

    serve_frame("SMOK", frame);
}
