#include "texel_pipeline_v1.h"

enum
{
    WIDTH = TEXEL_PIPELINE_V1_WIDTH,
    HEIGHT = TEXEL_PIPELINE_V1_HEIGHT
};

static void put(uint8_t byte)
{
    volatile uint8_t *uart = (volatile uint8_t *)(uintptr_t)UART0_BASE;
    while (!(uart[IRQ_UART_STATUS] & IRQ_UART_TX_READY))
        ;
    uart[0] = byte;
}

/* Observe a retirement inside each job. The ordered STATUS read makes
 * the job visible even if its doorbell write was posted. */
#define MARK(name) __asm__ volatile(".globl " #name "\n" #name ":" ::: "memory")

void main(void)
{
    uint8_t *ram = (uint8_t *)(uintptr_t)GRAPHICS_BASE;
    uint8_t *top = ram + WIDTH * HEIGHT;
    uint8_t *bottom = top + WIDTH;
    struct tp1_plane *plane = (struct tp1_plane *)(bottom + WIDTH);
    for (unsigned x = 0; x < WIDTH; ++x)
    {
        top[x] = 255;
        bottom[x] = 0;
    }
    /* Empty columns keep setup busy without launching any pixel jobs.
     * The unused lookup tables may all point at the same SRAM. */
    plane->framebuffer = plane->source = GRAPHICS_BASE;
    plane->top = (uintptr_t)top;
    plane->bottom = (uintptr_t)bottom;
    plane->range = (WIDTH - 1) << TEXEL_PIPELINE_V1_PLANE_MAXX_SHIFT;
    plane->yslope = plane->distscale = plane->xtoviewangle = GRAPHICS_BASE;
    plane->finesine = GRAPHICS_BASE;
    plane->light = GRAPHICS_BASE | TEXEL_PIPELINE_V1_PLANE_FIXED_LIGHT;
    tp1_notify(TEXEL_PIPELINE_V1_REG_PLANE_GO, (uintptr_t)plane);
    uint32_t busy = tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4];
    MARK(frame_setup);
    if (!(busy & TEXEL_PIPELINE_V1_STATUS_BUSY) ||
        (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR))
        return;

    /* A single span bypasses setup. Check all four lanes and both
     * ends of the framebuffer in the completed picture. */
    uint8_t *source = ram + 65536;
    uint8_t *cmap = source + 4096;
    source[0] = 9;
    cmap[9] = 0x5a;
    ram[0] = 0x8f;
    ram[WIDTH * HEIGHT - 1] = 0xc3;
    tp_span(ram + WIDTH, WIDTH - 1, 0, 0, source, cmap);
    busy = tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4];
    MARK(frame_pixel);
    if (!(busy & TEXEL_PIPELINE_V1_STATUS_BUSY) ||
        (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR))
        return;
    MARK(frame_done);
    put('O');
    put('K');
    put('\n');
}
