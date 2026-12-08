#include "texel_pipeline.h"
#include "soc.h"
#include "texel_pipeline_regs.h"
#include <stdio.h>

static uint8_t texture[4096];
_Alignas(256) static uint8_t colormap[256];
static uint8_t framebuffer[320 * 12];

static volatile uint32_t *const status =
    (volatile uint32_t *)(uintptr_t)(TP0_BASE + TEXEL_PIPELINE_REG_STATUS);

static uint32_t framebuffer_checksum(void)
{
    uint32_t hash = 2166136261u;
    for (unsigned i = 0; i < sizeof(framebuffer); ++i)
        hash = (hash ^ framebuffer[i]) * 16777619u;
    return hash;
}

void main(void)
{
    for (unsigned i = 0; i < sizeof(texture); ++i)
        texture[i] = (uint8_t)(37u * i + (i >> 5) + 0x51u);
    for (unsigned i = 0; i < sizeof(colormap); ++i)
        colormap[i] = (uint8_t)((13u * i) ^ (i >> 2) ^ 0xb6u);
    for (unsigned i = 0; i < sizeof(framebuffer); ++i)
        framebuffer[i] = 0x7e;

    // The first column overwrites a pixel from the preceding span.
    tp_span(framebuffer + 3, 36, 0xffe4fc16, 0x01500a00, texture, colormap);
    tp_column(framebuffer + 11, 8, 0xfffca000, 0x0002f003, texture, colormap);
    tp_span(framebuffer + 650, 0, 0, 0, texture, colormap);
    tp_fence();
    const unsigned initial = *status;

    const unsigned shade = texture[0];
    colormap[shade] ^= 0xa5;
    tp_span(framebuffer + 651, 0, 0, 0, texture, colormap);
    tp_column(framebuffer + 19, 4, 0x007f0000, 0x00010000, texture, colormap);

    // The invalid destination must leave the edited colormap byte untouched.
    tp_span(colormap + shade, 0, 1u << 26, 0, texture, colormap);
    tp_fence();
    const unsigned rejected = *status;

    tp_span(framebuffer + 3010, 1, 0, 1, texture, colormap);
    tp_fence();
    const unsigned sticky = *status;
    *status = TEXEL_PIPELINE_STATUS_ERROR;
    const unsigned cleared = *status;

    printf("Texel %08x STATUS %03x %03x %03x %03x map %02x\n",
           framebuffer_checksum(), initial, rejected, sticky, cleared,
           (unsigned)colormap[shade]);
}
