#include "monitor.h"
#include "indexed_frame.h"
#include "lettering.h"
#include "uac.inc"
#include <stdio.h>
#include <string.h>

// The caller lends the low palette entries and the indexed dashboard for
// one visit. Widgets are in 320x200 space, before the panel aspect stretch.
enum ink
{
    VOID,
    GLASS,
    BAND,
    EDGE,
    DIM,
    ICE,
    WHITE,
    AMBER,
    MINT
};
static const uint32_t palette[] = {0x03080c, 0x0a151b, 0x152d36,
                                   0x335864, 0x648f9c, 0x91cbd8,
                                   0xe1f7f7, 0xffb443, 0x89ecae};
unsigned monitor_colors(void)
{
    return sizeof(palette) / sizeof(palette[0]);
}

uint16_t monitor_color(unsigned index)
{
    uint32_t c = palette[index];
    return ((c >> 8) & 0xf800) | ((c >> 5) & 0x07e0) | ((c >> 3) & 31);
}

static uint8_t *pixels;
static void bar(unsigned x, unsigned y, unsigned w, unsigned h, enum ink c)
{
    for (unsigned i = 0; i < h; ++i)
        memset(pixels + (y + i) * FRAME_WIDTH + x, c, w);
}

static void label(unsigned x, unsigned y, const char *s, enum ink ink,
                  unsigned scale)
{
    static const uint8_t percent[7] = {25, 25, 2, 4, 8, 19, 19};
    for (; *s && x + 5 * scale <= FRAME_WIDTH; ++s, x += 6 * scale)
    {
        unsigned ch = (unsigned char)*s;
        if (ch >= sizeof(small) / sizeof(*small))
            continue;
        const uint8_t *bits = ch == '%' ? percent : small[ch];
        unsigned h = scale == 2 ? 10 : 7;
        for (unsigned i = 0; i < h; ++i)
            for (unsigned j = 0; j < 5; ++j)
                if (bits[i * 7 / h] & (16 >> j))
                    bar(x + j * scale, y + i, scale, 1, ink);
    }
}

static void right(unsigned end, unsigned y, const char *s, enum ink ink)
{
    label(end + 1 - 6 * strlen(s), y, s, ink, 1);
}

static void number(unsigned end, unsigned y, unsigned value, enum ink ink)
{
    char buf[12];
    snprintf(buf, sizeof(buf), "%u", value);
    right(end, y, buf, ink);
}

static void key(unsigned x, const char *button, const char *name)
{
    bar(x, 183, 14, 13, EDGE);
    bar(x + 1, 184, 12, 11, GLASS);
    label(x + 4, 186, button, WHITE, 1);
    label(x + 20, 186, name, ICE, 1);
}

static void header(enum instrument page, bool hold)
{
    static const char *const title[] = {"CORE TRACE", "KERNEL", "I/O STATUS"};
    static const char *const sub[] = {("RD32IMD / " TBT_MHZ " MHZ"),
                                      ("NUTTX " TBT_OS), "ARTY A7-100T"};
    static const enum ink shades[] = {GLASS, EDGE, DIM, WHITE};
    bar(0, 0, 320, 34, GLASS);
    for (unsigned x = 0; x < 54; x++)
        for (unsigned y = 0; y < 27; y++)
            pixels[(y + 4) * FRAME_WIDTH + 10 + x] = shades[mark[x][y]];
    bar(75, 6, 1, 23, EDGE);
    label(88, 6, title[page], WHITE, 2);
    label(88, 21, sub[page], ICE, 1);
    bar(274, 6, 36, 12, hold ? AMBER : MINT);
    label(281, 9, hold ? "HELD" : "LIVE", VOID, 1);
    right(310, 22,
          page == CORE     ? "01 / 03"
          : page == KERNEL ? "02 / 03"
                           : "03 / 03",
          ICE);
    bar(0, 34, 320, 1, DIM);
    bar(0, 179, 320, 1, EDGE);
    key(14, "2", "");
    key(32, "3", "PAGE");
    key(126, "0", hold ? "RUN" : "HOLD");
    key(247, "1", "BACK");
}

// Ratios are fixed point. Keep the arithmetic in 64 bits until the final
// division, and leave unavailable denominators visibly unmeasured.
static void ratio(unsigned x, const char *name, uint32_t n, uint32_t d,
                  unsigned scale)
{
    char buf[16] = "--";
    if (d)
    {
        uint64_t value = ((uint64_t)n * scale + d / 2) / d;
        if (value < 1000000)
            snprintf(buf, sizeof(buf), "%u.%03u", (unsigned)(value / 1000),
                     (unsigned)(value % 1000));
        else
            strcpy(buf, ">999");
    }
    label(x, 44, name, ICE, 1);
    label(x, 56, buf, AMBER, 2);
}

static void row(unsigned y, const char *name, unsigned a, unsigned b,
                unsigned c)
{
    label(12, y, name, ICE, 1);
    number(138, y, a, WHITE);
    number(222, y, b, WHITE);
    number(307, y, c, WHITE);
}

static void columns(unsigned y, const char *name, const char *a, const char *b,
                    const char *c)
{
    bar(0, y - 4, 320, 15, BAND);
    label(12, y, name, ICE, 1);
    right(138, y, a, ICE);
    right(222, y, b, ICE);
    right(307, y, c, ICE);
}

static void meter(unsigned y, const char *name, unsigned n, unsigned d,
                  enum ink color, bool precise)
{
    char buf[14] = "--";
    unsigned fill = 0;
    if (d && n <= d)
    {
        fill = (165ULL * n + d / 2) / d;
        if (precise)
        {
            // Truncate hit rates so a single miss never reads as 100%.
            unsigned rate = 100000ULL * n / d;
            snprintf(buf, sizeof(buf), "%u.%03u%%", rate / 1000, rate % 1000);
        }
        else
        {
            unsigned rate = (1000ULL * n + d / 2) / d;
            snprintf(buf, sizeof(buf), "%u.%u%%", rate / 10, rate % 10);
        }
    }
    label(12, y, name, ICE, 1);
    bar(86, y, 165, 7, BAND);
    bar(86, y, fill, 7, color);
    for (unsigned x = 90; x < 251; x += 5)
        bar(x, y, 1, 7, VOID);
    right(307, y, buf, WHITE);
}

static void core(const uint32_t *c)
{
    unsigned ms = c[CYCLES] / (1000 * TBT_CLOCK_MHZ);
    number(226, 21, ms, ICE);
    label(232, 21, "MS", ICE, 1);
    ratio(12, "IPC", c[RETIRED], c[CYCLES], 1000);
    ratio(116, "CPI", c[CYCLES], c[RETIRED], 1000);
    ratio(222, "MIPS", c[RETIRED], c[CYCLES], 1000 * TBT_CLOCK_MHZ);
    label(12, 76, "CYCLES", ICE, 1);
    number(139, 76, c[CYCLES], WHITE);
    label(165, 76, "RETIRED", ICE, 1);
    number(307, 76, c[RETIRED], WHITE);
    columns(95, "CACHE", "REQUESTS", "MISSES", "WAIT CYC");
    row(111, "I-CACHE", c[I_REQUESTS], c[I_MISSES], c[I_WAIT]);
    row(126, "D-CACHE", c[D_REQUESTS], c[D_MISSES], c[D_WAIT]);
    bar(12, 141, 296, 1, EDGE);
    meter(149, "I HIT", c[I_REQUESTS] - c[I_MISSES], c[I_REQUESTS], ICE, true);
    meter(163, "D HIT", c[D_REQUESTS] - c[D_MISSES], c[D_REQUESTS], AMBER,
          true);
}

static void pair(unsigned y, const char *a, unsigned left, const char *b,
                 unsigned value)
{
    label(12, y, a, ICE, 1);
    number(150, y, left, WHITE);
    label(168, y, b, ICE, 1);
    number(307, y, value, WHITE);
}

static void kernel(const struct readings *r)
{
    meter(45, "CPU BUSY", r->busy_tenths, 1000, AMBER, false);
    meter(61, "HEAP USED", r->used, r->arena, ICE, false);
    columns(82, "NUTTX", "UPTIME S", "TASKS", "STACK B");
    row(98, "SYSTEM", r->uptime, r->tasks, r->stack_bytes);
    columns(117, "HEAP", "ARENA B", "USED B", "FREE B");
    row(133, "BYTES", r->arena, r->used, r->free_bytes);
    pair(149, "ALLOCATED", r->allocations, "FREE BLOCKS", r->holes);
    label(12, 164, "LARGEST FREE BLOCK / BYTES", ICE, 1);
    number(307, 164, r->largest, AMBER);
}

static void io(const struct readings *r)
{
    label(12, 46, "INPUT 8-0", ICE, 1);
    for (unsigned i = 0; i < 9; i++)
    {
        bool high = (r->pins & (256u >> i)) != 0;
        bar(88 + 13 * i, 43, 10, 13, high ? AMBER : BAND);
        label(91 + 13 * i, 46, high ? "1" : "0", high ? VOID : ICE, 1);
    }
    right(307, 46, "RAW LEVELS", DIM);
    pair(64, "QUEUE PEAK", r->peak, "RESYNCS", r->resyncs);
    pair(79, "NET FRAMES", r->net_frames, "TCP RETRY", r->retransmits);
    columns(101, "PROTOCOL", "RX", "TX", "DROPPED");
    row(118, "IPV4", r->ipv4.rx, r->ipv4.tx, r->ipv4.dropped);
    row(133, "TCP", r->tcp.rx, r->tcp.tx, r->tcp.dropped);
    row(148, "UDP", r->udp.rx, r->udp.tx, r->udp.dropped);
    label(12, 165, "UART B / " TBT_BAUD " 8N1", DIM, 1);
}

void monitor_draw(uint8_t *frame, const struct readings *r,
                  enum instrument page, bool hold)
{
    pixels = frame;
    memset(frame, VOID, FRAME_SIZE);
    header(page, hold);
    if (!r->delta[CYCLES])
        label(106, 104, "SAMPLING COUNTERS", ICE, 1);
    else if (page == CORE)
        core(r->delta);
    else if (page == KERNEL)
        kernel(r);
    else
        io(r);
    pixels = NULL;
}
