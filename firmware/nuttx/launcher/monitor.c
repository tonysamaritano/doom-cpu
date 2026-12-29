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
    MINT,
    TRACE_BG,
    TRACE_WARM
};
static const uint32_t palette[] = {0x03080c, 0x0a151b, 0x152d36, 0x335864,
                                   0x648f9c, 0x91cbd8, 0xe1f7f7, 0xffb443,
                                   0x89ecae, 0x103436, 0x3a2815};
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
    static const uint8_t lower_m[7] = {0, 0, 26, 21, 21, 21, 21};
    static const uint8_t lower_s[7] = {0, 0, 15, 16, 14, 1, 30};
    static const uint8_t percent[7] = {25, 25, 2, 4, 8, 19, 19};
    for (; *s && x + 5 * scale <= FRAME_WIDTH; ++s, x += 6 * scale)
    {
        unsigned ch = (unsigned char)*s;
        const uint8_t *bits = ch == 'm'                             ? lower_m
                              : ch == 's'                           ? lower_s
                              : ch == '%'                           ? percent
                              : ch < sizeof(small) / sizeof(*small) ? small[ch]
                                                                    : NULL;
        if (!bits)
            continue;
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

// A sensor page only enters the rotation after a real sample. The run
// report remains useful even on the original FPGA with no sensor link.
bool monitor_available(const struct readings *r, enum instrument page)
{
    const struct sensors *s = &r->power.sample;
    if (page == RAILS)
        return s->input || s->core || s->external;
    if (page == SILICON)
        return s->internal;
    if (page == PROFILE)
        return r->home.metered || r->paused.metered || r->game.play.metered ||
               r->game.hangar.metered;
    return true;
}

enum instrument monitor_step(const struct readings *r, enum instrument page,
                             bool forward)
{
    do
        page = (page + (forward ? 1 : INSTRUMENTS - 1)) % INSTRUMENTS;
    while (!monitor_available(r, page));
    return page;
}

static void header(const struct readings *r, enum instrument page, bool hold)
{
    static const char *const title[] = {
        "CORE TRACE", "KERNEL",  "I/O STATUS",  "POWER",
        "RAIL LOAD",  "SILICON", "LOAD PROFILE"};
    static const char *const sub[] = {("RD32IMD / " TBT_MHZ " MHZ"),
                                      ("NUTTX " TBT_OS),
                                      "ARTY A7-100T",
                                      "LAST RUN / DOOM",
                                      "POWER DISTRIBUTION",
                                      "ARTIX-7 / XADC",
                                      "5V / ACTIVE INTERVALS"};
    static const enum ink shades[] = {GLASS, EDGE, DIM, WHITE};
    bar(0, 0, 320, 34, GLASS);
    for (unsigned x = 0; x < 54; x++)
        for (unsigned y = 0; y < 27; y++)
            pixels[(y + 4) * FRAME_WIDTH + 10 + x] = shades[mark[x][y]];
    bar(75, 6, 1, 23, EDGE);
    label(88, 6, title[page], WHITE, 2);
    label(88, 21, sub[page], ICE, 1);
    bar(274, 6, 36, 12, hold ? AMBER : MINT);
    label(281, 9,
          hold                                 ? "HELD"
          : (page == POWER || page == PROFILE) ? "LAST"
                                               : "LIVE",
          VOID, 1);
    unsigned index = 0, count = 0;
    for (unsigned i = 0; i < INSTRUMENTS; ++i)
        if (monitor_available(r, i))
        {
            ++count;
            if (i == (unsigned)page)
                index = count;
        }
    char pages[] = "00 / 00";
    pages[1] += index;
    pages[6] += count;
    right(310, 22, pages, ICE);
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

// Fixed point throughout. Distinguish absent sources and valid zeroes.
static void decimal(unsigned x, unsigned y, uint64_t milli, bool valid,
                    enum ink ink)
{
    char text[16] = "--";
    if (valid)
    {
        if (milli >= 1000000000)
            strcpy(text, ">999999");
        else
            snprintf(text, sizeof(text), "%u.%03u", (unsigned)(milli / 1000),
                     (unsigned)(milli % 1000));
    }
    right(x, y, text, valid ? ink : DIM);
}

// A narrow decimal point leaves room for six full-size digits.
static void headline(const char *name, const char *value, const char *unit,
                     enum ink color)
{
    label(12, 43, name, ICE, 1);
    unsigned x = 12;
    for (; *value && x <= 117; ++value)
    {
        if (*value == '.')
        {
            bar(x, 78, 3, 3, color);
            x += 7;
            continue;
        }
        const uint8_t *bits = small[(unsigned char)*value];
        for (unsigned y = 0; y < 7; ++y)
            for (unsigned j = 0; j < 5; ++j)
                if (bits[y] & (16 >> j))
                    bar(x + j * 3, 55 + y * 4, 3, 4, color);
        x += 18;
    }
    label(12, 89, unit, ICE, 1);
}

static void tenths(char *buf, int t)
{
    unsigned magnitude = t < 0 ? -(unsigned)t : (unsigned)t;
    snprintf(buf, 16, "%s%u.%u", t < 0 ? "-" : "", magnitude / 10,
             magnitude % 10);
}

// Samples run oldest to newest. Show the plotted range even if the
// signal is flat. No connecting line before the first valid sample.
static void chart(const char *title, const int16_t *values, unsigned count,
                  enum ink ink, bool scaled)
{
    const unsigned x = 162, y = 55, height = 40;
    unsigned n = count < TRACE ? count : TRACE;
    int low = 0, high = 0;
    for (unsigned i = 0; i < n; ++i)
    {
        int v = values[(count - n + i) % TRACE];
        if (!i || v < low)
            low = v;
        if (!i || v > high)
            high = v;
    }
    // Keep a small fluctuation from spanning the entire height.
    int span = scaled ? 20 : 100;
    if (high - low < span)
    {
        low = (high + low - span) / 2;
        if (ink != MINT && low < 0)
            low = 0;
        high = low + span;
    }
    label(x, 43, title, ICE, 1);
    bar(x - 2, y - 2, 148, height + 5, GLASS);
    for (unsigned i = 0; i <= height; i += 10)
        for (unsigned j = 0; j < TRACE * 3; j += 3)
            bar(x + j, y + i, 1, 1, EDGE);
    for (unsigned j = 0; j < TRACE; j += 8)
        bar(x + j * 3, y, 1, height + 1, BAND);
    if (!n)
    {
        bar(177, 69, 96, 13, GLASS);
        label(181, 72, ink == ICE ? "AWAITING RENDER" : "INPUT OFFLINE", ICE,
              1);
        return;
    }
    char buf[16];
    if (scaled)
        tenths(buf, high);
    else
        snprintf(buf, sizeof(buf), "%d", high);
    right(x - 7, y, buf, DIM);
    if (scaled)
        tenths(buf, low);
    else
        snprintf(buf, sizeof(buf), "%d", low);
    right(x - 7, y + height - 6, buf, DIM);
    int last = 0;
    for (unsigned i = 0; i < n; ++i)
    {
        int value = values[(count - n + i) % TRACE];
        int h = (value - low) * height / (high - low);
        unsigned px = x + (TRACE - n + i) * 3;
        unsigned py = y + height - h;
        if (h)
            bar(px, py + 1, 2, h, ink == AMBER ? TRACE_WARM : TRACE_BG);
        if (i && last != h)
            bar(px, y + height - (last > h ? last : h), 1,
                1 + (last > h ? last - h : h - last), ink);
        bar(px, py, 3, 1, ink);
        if (i + 1 == n)
            bar(px, py - 1, 3, 3, WHITE);
        last = h;
    }
}

static uint64_t elapsed_ms(const struct interval *span)
{
    return span->ticks / (1000 * TBT_CLOCK_MHZ);
}

static unsigned mean_mw(const struct interval *span)
{
    uint64_t us = span->ticks / TBT_CLOCK_MHZ;
    return us ? span->microjoules * 1000 / us : 0;
}

static void report(const struct run *r, bool input)
{
    bool energy = r->frames && r->play.metered;
    char text[16] = "--";
    if (r->frames)
    {
        uint64_t total =
            energy ? r->play.microjoules : r->play.ticks / TBT_CLOCK_MHZ;
        uint64_t tenths = (total / r->frames + 50) / 100;
        if (tenths >= 1000000)
            strcpy(text, ">99999");
        else
            snprintf(text, sizeof(text), "%u.%u", (unsigned)(tenths / 10),
                     (unsigned)(tenths % 10));
    }
    if (energy)
    {
        headline("5V / mJ PER FRAME", text, "", AMBER);
        uint64_t core = (r->play.core_uj / r->frames + 50) / 100;
        if (core < 1000000)
            snprintf(text, sizeof(text), "%u.%u", (unsigned)(core / 10),
                     (unsigned)(core % 10));
        else
            strcpy(text, ">99999");
        label(12, 89, "CORE+RAM", ICE, 1);
        label(67, 89, text, MINT, 1);
    }
    else if (!r->frames)
        headline("BOARD ENERGY", text, "mJ / FRAME", DIM);
    else
        headline("MEAN TIME", text, "ms / FRAME", AMBER);
    chart("FRAME TIME / ms", r->tenths_ms, r->frames, ICE, true);
    columns(109, "RENDER", "FRAMES", "ACTIVE s", "FPS");
    uint64_t us = r->play.ticks / TBT_CLOCK_MHZ;
    uint64_t ms = us / 1000;
    label(12, 125, "DOOM", WHITE, 1);
    if (r->frames)
        number(138, 125, r->frames, WHITE);
    else
        right(138, 125, "--", DIM);
    decimal(222, 125, ms, r->frames, WHITE);
    decimal(307, 125, us ? 1000000000ULL * r->frames / us : 0, us, MINT);
    if (!r->frames)
    {
        bar(12, 141, 296, 1, EDGE);
        label(12, 150, "PLAY DOOM THEN QUIT TO SEE YOUR RUN", ICE, 1);
        if (!input)
            label(12, 164, "5V METER OFFLINE", AMBER, 1);
        return;
    }
    if (!energy)
    {
        columns(146, "5V METER", "mJ / FR", "CYC / FR", "INS / FR");
        label(12, 162, "OFFLINE", AMBER, 1);
        right(138, 162, "--", DIM);
        if (r->play.ticks / r->frames <= UINT32_MAX)
            number(222, 162, r->play.ticks / r->frames, WHITE);
        else
            right(222, 162, "--", DIM);
        if (r->counted)
            number(307, 162, r->retired / r->frames, WHITE);
        else
            right(307, 162, "--", DIM);
        return;
    }
    columns(146, "5V BUS", "TOTAL J", "MEAN W", "M INS / J");
    label(12, 162, "PLAY", ICE, 1);
    decimal(138, 162, r->play.microjoules / 1000, true, AMBER);
    decimal(222, 162, mean_mw(&r->play), us, WHITE);
    decimal(307, 162,
            r->play.microjoules ? r->retired * 1000 / r->play.microjoules : 0,
            r->counted && r->play.microjoules, WHITE);
}

static void rails(const struct power *p)
{
    const struct sensors *s = &p->sample;
    char text[16] = "--";
    if (s->input)
        snprintf(text, sizeof(text), "%u.%03u", (unsigned)p->load.now / 1000,
                 (unsigned)p->load.now % 1000);
    headline("5V BUS", text, "WATTS", AMBER);
    chart("INPUT / mW", p->milliwatts, p->power_count, AMBER, false);
    columns(109, "SUPPLY", "VOLTS", "AMPS", "WATTS");
    label(12, 125, "5V BUS", ICE, 1);
    decimal(138, 125, s->input_mv, s->input, WHITE);
    decimal(222, 125, s->input_ma, s->input, WHITE);
    decimal(307, 125, p->load.now, s->input, AMBER);
    label(12, 139, "CORE+BRAM", ICE, 1);
    decimal(138, 139, s->core_mv, s->internal, WHITE);
    decimal(222, 139, s->core_ma, s->core, WHITE);
    decimal(307, 139, (s->core_mv * s->core_ma + 500) / 1000,
            s->core && s->internal, WHITE);
    label(12, 153, "JACK / BAT", ICE, 1);
    decimal(138, 153, s->external_mv, s->external, WHITE);
    label(164, 153, "PEAK W", ICE, 1);
    decimal(307, 153, p->load.high, s->input, WHITE);
    label(12, 167, "5V MIN", ICE, 1);
    decimal(138, 167, p->supply.low, s->input, WHITE);
    label(164, 167, "SWING mV", ICE, 1);
    if (s->input)
        number(307, 167, p->supply.high - p->supply.low, AMBER);
    else
        right(307, 167, "--", DIM);
}

static void volts(unsigned y, const char *name, struct range r)
{
    label(12, y, name, ICE, 1);
    decimal(138, y, r.low, true, WHITE);
    decimal(222, y, r.now, true, MINT);
    decimal(307, y, r.high, true, WHITE);
}

static void silicon(const struct power *p)
{
    char text[16];
    tenths(text, p->die.now);
    headline("DIE / CELSIUS", text, "", MINT);
    tenths(text, p->die.high - p->die.low);
    label(12, 89, "SWING", ICE, 1);
    label(52, 89, text, MINT, 1);
    chart("TEMP HISTORY / C", p->temperature, p->thermal_count, MINT, true);
    columns(109, "SENSOR", "MIN", "NOW", "MAX");
    label(12, 124, "DIE C", ICE, 1);
    tenths(text, p->die.low);
    right(138, 124, text, WHITE);
    tenths(text, p->die.now);
    right(222, 124, text, MINT);
    tenths(text, p->die.high);
    right(307, 124, text, AMBER);
    volts(138, "VCCINT V", p->vccint);
    volts(152, "VCCBRAM V", p->vccbram);
    volts(166, "VCCAUX V", p->vccaux);
}

static void profile(const struct readings *r)
{
    static const char *const names[] = {"HOME", "PLAY", "PAUSE", "E1M1"};
    static const enum ink colors[] = {ICE, AMBER, MINT};
    const struct interval *modes[] = {&r->home, &r->game.play, &r->paused,
                                      &r->game.hangar};
    label(12, 42, "MEAN LOAD / WATTS", ICE, 1);
    right(307, 42, "5V BUS", DIM);
    unsigned peak = 1;
    for (unsigned i = 0; i < 3; ++i)
        if (modes[i]->metered && mean_mw(modes[i]) > peak)
            peak = mean_mw(modes[i]);
    for (unsigned i = 0; i < 3; ++i)
    {
        const struct interval *span = modes[i];
        unsigned y = 56 + 15 * i;
        label(12, y, names[i], ICE, 1);
        bar(62, y, 186, 7, BAND);
        bool valid = span->metered && elapsed_ms(span);
        if (valid)
            bar(62, y, 186ULL * mean_mw(span) / peak, 7, colors[i]);
        for (unsigned x = 67; x < 248; x += 6)
            bar(x, y, 1, 7, VOID);
        decimal(307, y, mean_mw(span), valid, WHITE);
    }
    columns(105, "MODE", "TIME s", "ENERGY J", "MEAN W");
    for (unsigned i = 0; i < 4; ++i)
    {
        const struct interval *span = modes[i];
        unsigned y = 121 + i * 15;
        label(12, y, names[i], i == 3 ? AMBER : ICE, 1);
        decimal(138, y, elapsed_ms(span), span->ticks, WHITE);
        decimal(222, y, span->microjoules / 1000, span->metered,
                i == 3 ? AMBER : WHITE);
        decimal(307, y, mean_mw(span), span->metered && elapsed_ms(span),
                WHITE);
    }
}

void monitor_draw(uint8_t *frame, const struct readings *r,
                  enum instrument page, bool hold)
{
    pixels = frame;
    memset(frame, VOID, FRAME_SIZE);
    header(r, page, hold);
    if (!r->delta[CYCLES])
        label(106, 104, "SAMPLING COUNTERS", ICE, 1);
    else if (page == CORE)
        core(r->delta);
    else if (page == KERNEL)
        kernel(r);
    else if (page == IO)
        io(r);
    else if (page == POWER)
        report(&r->game, r->power.sample.input);
    else if (page == RAILS)
        rails(&r->power);
    else if (page == SILICON)
        silicon(&r->power);
    else
        profile(r);
    pixels = NULL;
}
