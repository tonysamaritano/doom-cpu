#include <nuttx/clock.h>
#include <nuttx/irq.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"
#include "nuttx_timing.h"
#include "texel_pipeline_v1.h"

enum
{
    WIDTH = TEXEL_PIPELINE_V1_WIDTH,
    HEIGHT = TEXEL_PIPELINE_V1_HEIGHT,
    TEXELS = 1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS,
    COLUMNS = 32,
    BATCH = 8,
    HOT = 256,
    STREAM = 2048,
    SWEEP = 64
};
static _Alignas(LINE_BYTES) volatile uint32_t memory[STREAM][LINE_BYTES / 4];
static uint8_t *const pixels = (uint8_t *)(uintptr_t)GRAPHICS_BASE;
static uint8_t *const colors = (uint8_t *)(uintptr_t)(GRAPHICS_BASE + 65536);
static uint8_t *const texture =
    (uint8_t *)(uintptr_t)(GRAPHICS_BASE + 65536 + 256);

static clock_t next_tick(void)
{
    clock_t now = clock_systime_ticks();
    while (clock_systime_ticks() == now)
    {
    }
    return clock_systime_ticks();
}

static void traffic(unsigned index)
{
    unsigned line = index % STREAM;
    memory[line][0] = index + 1;
    CHECK(memory[line][0] == index + 1);
}

// Identify the first STATUS read unambiguously in the interrupt trace.
extern uint32_t bench_status(volatile uint32_t *reg);
extern void bench_done(void);
__asm__(".text\n.globl bench_status\nbench_status:\nlw r3,0(r3)\nret\n"
        ".globl bench_done\nbench_done:\nret\n");

static __attribute__((noinline)) void burst(unsigned interval, unsigned index)
{
    for (unsigned x = 0; x < COLUMNS; ++x)
    {
        // COUNT is inclusive. Keep checked DDR traffic in flight between GOs.
        tp_column(pixels + x, HEIGHT - 1, 0, 1u << 16, texture, colors);
        for (unsigned j = 0; j < 5; ++j)
            traffic(index++);
        if ((x + 1) % interval == 0)
        {
            uint32_t status =
                bench_status(&tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4]);
            if (status & TEXEL_PIPELINE_V1_STATUS_BUSY)
                status = tp1_wait_idle();
            CHECK(!(status & TEXEL_PIPELINE_V1_STATUS_ERROR));
            MARK(bench_fence);
        }
    }
}

static __attribute__((noinline)) void sweep(bool paced)
{
    const uint32_t period =
        (uint64_t)IRQ_TIMER_HZ * USEC_PER_TICK / USEC_PER_SEC;
    for (unsigned i = 0; i < SWEEP; ++i)
    {
        next_tick();
        // Vary the start relative to the next real periodic tick. The host
        // checks the actual offsets against the committed compare value.
        uint32_t start =
            timer_word(IRQ_TIMER_COUNT_LO) + period - 1536 - i * 480;
        while ((int32_t)(timer_word(IRQ_TIMER_COUNT_LO) - start) < 0)
        {
        }
        if (paced)
            MARK(bench_paced);
        else
            MARK(bench_control);
        burst(paced ? BATCH : COLUMNS, i * COLUMNS * 5);
        bench_done();
    }
}

void test_load(void)
{
    clock_t start = next_tick();
    MARK(bench_hot_begin);
    do
    {
        for (unsigned i = 0; i < HOT; ++i)
            CHECK(memory[i][0] == 0);
    } while (clock_systime_ticks() - start < 12);
    MARK(bench_hot_end);

    unsigned index = 0;
    start = next_tick();
    MARK(bench_stream_begin);
    do
    {
        for (unsigned i = 0; i < HOT; ++i)
            traffic(index++);
    } while (clock_systime_ticks() - start < 12);
    MARK(bench_stream_end);

    for (unsigned i = 0; i < 256; ++i)
        colors[i] = i ^ 255;
    for (unsigned i = 0; i < TEXELS; ++i)
        texture[i] = i;
    for (unsigned x = 0; x < COLUMNS; ++x)
        pixels[WIDTH * HEIGHT + x] = 0x37;
    burst(BATCH, 0);
    sweep(true);
    sweep(false); // Negative control only. A driver must fence every eight GOs.
    for (unsigned x = 0; x < COLUMNS; ++x)
    {
        for (unsigned y = 0; y < HEIGHT; ++y)
            CHECK(pixels[WIDTH * y + x] == ((y % TEXELS) ^ 255));
        CHECK(pixels[WIDTH * HEIGHT + x] == 0x37);
    }
    up_puts("Load verified");
}
