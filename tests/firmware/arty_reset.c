/* Keep DDR, scratch, queued TP1 draws and LCD capture live across resets.
 * The harness observes two words in a separate part of the DDR aperture.
 * They survive a CPU restart, unlike a register or the C runtime's BSS. */
#include "soc.h"
#include <stdint.h>

static volatile uint32_t *const ddr = (volatile uint32_t *)0x23000000u;
static volatile uint32_t *const scratch = (volatile uint32_t *)SCRATCH_BASE;
static volatile uint32_t *const gfx = (volatile uint32_t *)GRAPHICS_BASE;
static volatile uint32_t *const tp = (volatile uint32_t *)TP1_BASE;
static volatile uint32_t *const lcd = (volatile uint32_t *)LCD_BASE;

static void fail(unsigned code)
{
    ddr[1] = 0xbad00000u | code;
    for (;;)
        ;
}

void main(void)
{
    const unsigned texture = 0x8000, colormap = 0x8800;
    ddr[1] = 0;
    lcd[0] = 2 | (2 << 2); /* Small window, fast SPI. */
    for (unsigned i = 0; i < 256; ++i)
        lcd[1] = (i << 16) | (i * 257);
    for (uint32_t n = 1;; ++n)
    {
        for (unsigned i = 0; i < 1024; ++i)
            gfx[texture + i] = 0x03020100u + (i & 15) * 0x04040404u;
        for (unsigned i = 0; i < 64; ++i)
            gfx[colormap + i] = 0x13121110u + i * 0x04040404u;

        /* Queue 24 full-width spans while dirtying different DDR lines. */
        for (unsigned j = 0; j < 24; ++j)
        {
            tp[0] = GRAPHICS_BASE + 320 * j;
            tp[1] = 319;
            tp[2] = 0;
            tp[3] = 1u << 26;
            tp[4] = GRAPHICS_BASE + 4 * texture;
            tp[5] = GRAPHICS_BASE + 4 * colormap;
            ddr[64 * j + 2] = n + j;
            ddr[0x2000 + 16 * j] = n ^ j;
        }
        for (unsigned j = 0; j < 24; ++j)
        {
            if (ddr[64 * j + 2] != n + j)
                fail(1);
            if (ddr[0x2000 + 16 * j] != (n ^ j))
                fail(2);
        }
        while (tp[7] & 1)
            ;
        if (tp[7] & 256)
            fail(3);
        for (unsigned j = 0; j < 24; ++j)
            for (unsigned k = 0; k < 80; k += 13)
            {
                unsigned x = (4 * k) & 63;
                if (gfx[80 * j + k] != 0x13121110u + 0x01010101u * x)
                    fail(4);
            }
        scratch[5] = n;
        if (scratch[5] != n)
            fail(5);
        (void)lcd[2]; /* Blocking snapshot. SPI outlives this read. */
        gfx[4000] = n;
        if (gfx[4000] != n)
            fail(6);
        ddr[0] = n;
    }
}
