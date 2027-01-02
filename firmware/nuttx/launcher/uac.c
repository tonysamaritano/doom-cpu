// Phobos operations console. The renderer borrows one indexed framebuffer.
// All motion is finite and triggered by a launch or a change of destination.
#include "indexed_draw.h"
#include "menu.h"
#include "phobos.inc"
#include <stdbool.h>
#ifdef TBT_STORAGE
#include "catalog.h"
#include "session.h"
#include <nuttx/config.h>
#include <stdio.h>
#endif
#include <string.h>

enum
{
    BLACK,
    WHITE,
    ICE,
    RAIL,
    AMBER,
    MINT,
    GLASS,
    WARNING
};
static uint8_t *pixels;

uint16_t menu_color(unsigned index)
{
    return palette[index];
}

void menu_open(uint8_t *frame)
{
    pixels = frame;
}

void menu_close(void)
{
    pixels = NULL;
}

static uint8_t *at(int x, int y)
{
    return pixels + y * FRAME_WIDTH + x;
}

static void box(int x, int y, int w, int h, int ink)
{
    fill_rect(pixels, x, y, w, h, ink);
}

static void corners(int x, int y, int w, int h, int n, int ink)
{
    for (int i = 0; i < 2; i++)
    {
        int left = x + i * (w - n);
        box(left, y, n, 1, ink);
        box(left, y + h - 1, n, 1, ink);
        box(x + i * (w - 1), y, 1, n, ink);
        box(x + i * (w - 1), y + h - n, 1, n, ink);
    }
}

static void rim(int x, int y, int w, int h, int ink)
{
    box(x, y, w, 1, ink);
    box(x, y + h - 1, w, 1, ink);
    box(x, y, 1, h, ink);
    box(x + w - 1, y, 1, h, ink);
}

static void beam(int x, int y, int n, int ink)
{
    for (int i = 0; i < n; i++)
        *at(x + i, y - i) = ink;
}

static void type(int x, int y, const char *s, int ink, int scale)
{
    draw_text(pixels, x, y, s, ink, scale, CONSOLE_TEXT);
}

static void center(int x, int y, const char *s, int ink, int scale)
{
    int width = (int)strlen(s) * (5 * scale + 2) - 2;
    type(x - width / 2, y, s, ink, scale);
}

static void right(int x, int y, const char *s, int ink)
{
    type(x - ((int)strlen(s) * 7 - 2), y, s, ink, 1);
}

static void key(int x, const char *s)
{
    rim(x, 183, 14, 13, RAIL);
    type(x + 5, 186, s, WHITE, 1);
}

static void controls(void)
{
    key(48, "2");
    key(65, "3");
    type(86, 186, "MOVE", ICE, 1);
    key(190, "0");
    type(212, 186, "SELECT", ICE, 1);
}

static void button(int x, int w, const char *s, bool selected)
{
    for (int y = 0; y < 23; y++)
        box(x, 156 + y, w, 1, selected ? active[y] : rest[y]);
    box(x, 156, w, 1, selected ? WHITE : RAIL);
    center(x + w / 2, 162, s, selected ? BLACK : WHITE, 2);
}

static void masthead(void)
{
    memcpy(pixels, header, sizeof(header));
    box(0, 0, 320, 1, RAIL);
    box(75, 6, 1, 23, RAIL);
    box(76, 6, 1, 23, BLACK);
    type(88, 6, "PHOBOS BASE", WHITE, 2);
    type(88, 21, "OPERATIONS", ICE, 1);
    right(309, 8, "UAC OS", WHITE);
    right(309, 21, "RD32IMD", ICE);
    box(0, 34, 320, 1, ICE);
    box(0, 35, 320, 1, BLACK);
}

enum
{
    TOP = 36,
    END = 154
};
static void chart(int crop, int phase)
{
    masthead();
    memcpy(at(0, TOP), phobos + crop * 320, (END - TOP) * 320);
    for (unsigned i = 0; i < sizeof(lamps) / 4; i++)
    {
        const uint8_t *p = lamps + 4 * i;
        const uint8_t *tile = phases[3 * i + (i + phase) % 3];
        for (int j = 0; j < p[3]; j++)
        {
            int y = TOP + p[1] + j - crop;
            if (y >= TOP && y < END)
                memcpy(at(p[0], y), tile + j * p[2], p[2]);
        }
    }
    // The survey grid tracks the terrain at half speed. The range marks
    // and the surrounding instrument housing stay fixed to the panel.
    for (int y = TOP; y < END; y++)
    {
        uint8_t *row = at(0, y);
        if (y < TOP + 4 || y >= END - 4)
            for (int x = 0; x < 320; x++)
                row[x] = shadow[row[x]];
        if ((y + crop / 2) % 26 == 6)
            for (int x = 0; x < 320; x++)
                row[x] = grid[row[x]];
        else
            for (int x = 25; x < 320; x += 32)
                row[x] = grid[row[x]];
    }
    for (int i = 0; i < 31; i++)
    {
        int h = i % 5 ? 2 : 5;
        box(10 + i * 10, 39, 1, h, RAIL);
        box(10 + i * 10, 151 - h, 1, h, RAIL);
    }
    corners(5, 38, 310, 114, 6, ICE);
    box(0, 154, 320, 1, ICE);
    box(0, 155, 320, 45, BLACK);
}

static void reticle(int x, int y, const char *code, const char *name)
{
    for (int k = 1; k >= 0; --k)
    {
        int c = k ? BLACK : AMBER;
        box(x - 17, y + k, 8, 1, c);
        box(x + 10, y + k, 8, 1, c);
        box(x, y - 16 + k, 1, 7, c);
        box(x, y + 10 + k, 1, 7, c);
        corners(x - 8, y - 8 + k, 17, 17, 5, c);
        beam(x + 9, y - 9 + k, 25, c);
        box(x + 33, y - 33 + k, 10, 1, c);
    }
    box(x - 2, y - 2, 5, 5, AMBER);
    box(x - 1, y - 1, 3, 3, WHITE);
    box(x + 42, y - 47, 82, 29, BLACK);
    rim(x + 42, y - 47, 82, 29, RAIL);
    box(x + 42, y - 47, 3, 29, AMBER);
    type(x + 51, y - 42, code, AMBER, 1);
    type(x + 51, y - 30, name, WHITE, 1);
}

struct station
{
    int crop, x, y;
    const char *tab, *code, *name;
};

// Positions are in map coordinates. E1M1 is the original Hangar node.
static const struct station destinations[] = {
    {75, 185, 164, "PLAY", "E1M1", "HANGAR"},
    {40, 69, 122, "INFO", "SYSTEM", "LIVE STATS"},
    {0, 166, 55, "SHELL", "COMMS", "UART B"},
};

static int glide(int a, int b, unsigned step)
{
    static const int ease[PAN_STEPS + 1] = {0, 5, 17, 31, 43, 48};
    return a + (b - a) * ease[step] / 48;
}

void menu_pan(enum page from, enum page to, unsigned step)
{
    const struct station *a = &destinations[from], *b = &destinations[to];
    int crop = glide(a->crop, b->crop, step);
    chart(crop, step);
    reticle(glide(a->x, b->x, step), TOP + glide(a->y, b->y, step) - crop,
            b->code, b->name);
    for (enum page i = PLAY; i < CHOICE_COUNT; i++)
        button(i * 107, 106, destinations[i].tab, i == to);
#ifdef TBT_STORAGE
    if (to == PLAY)
    {
        key(18, "2");
        key(35, "3");
        type(55, 186, "MOVE", ICE, 1);
        key(121, "1");
        type(142, 186, "APPS", MINT, 1);
        key(234, "0");
        type(255, 186, "PLAY", ICE, 1);
        return;
    }
#endif
    controls();
}

static void panel(const char *title, int ink)
{
    box(38, 48, 244, 94, GLASS);
    rim(38, 48, 244, 94, RAIL);
    corners(38, 48, 244, 94, 6, ICE);
    box(50, 74, 220, 1, RAIL);
    type(52, 57, title, ink, 2);
}

static void field(int y, const char *name, const char *value)
{
    type(52, y, name, ICE, 1);
    right(268, y, value, WHITE);
}

#ifdef TBT_STORAGE
// Only the short display label is normalized. The file system always
// receives the original spelling, including spaces and the extension.
static void display_name(char *out, const char *name, unsigned n)
{
    for (unsigned i = 0; i < n; ++i)
    {
        char c = name[i];
        if (c >= 'a' && c <= 'z')
            c -= 'a' - 'A';
        out[i] = (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' ||
                         c == '.'
                     ? c
                     : ' ';
    }
    out[n] = 0;
}

static const char *app_title(const struct wad_entry *entry, char *buf)
{
    if (entry->kind == CATALOG_GAME)
        return entry->game == SHAREWARE ? "DOOM SHAREWARE"
                                        : catalog_status(entry);
    unsigned n = strlen(entry->name) - 4;
    display_name(buf, entry->name, n > 19 ? 19 : n);
    return buf;
}

void menu_installed(const struct catalog *apps)
{
    if (!apps->count)
        return;
    unsigned rows = apps->count > 4 ? 4 : apps->count;
    char buf[24];
    int h = 26 + 13 * rows;
    box(14, 53, 136, h, GLASS);
    rim(14, 53, 136, h, RAIL);
    box(14, 53, 3, 17, MINT);
    type(23, 58, "SD LIBRARY", ICE, 1);
    snprintf(buf, sizeof(buf), "%02u%s", apps->count, apps->partial ? "+" : "");
    right(142, 58, buf, MINT);
    box(21, 70, 121, 1, RAIL);
    for (unsigned i = 0; i < rows; ++i)
    {
        const struct wad_entry *e = &apps->entries[i];
        int y = 76 + 13 * i;
        box(23, y + 1, 4, 5, e->kind == CATALOG_GAME ? MINT : AMBER);
        const char *title = app_title(e, buf);
        if (title == buf)
            buf[16] = 0;
        type(32, y, title, WHITE, 1);
    }
}

void menu_apps(const struct catalog *apps, unsigned selected)
{
    unsigned count = apps->count + 3;
    unsigned first = selected > 2 ? selected - 2 : 0;
    if (first + 5 > count)
        first = count > 5 ? count - 5 : 0;
    chart(destinations[PLAY].crop, 0);
    box(11, 44, 298, 103, GLASS);
    rim(11, 44, 298, 103, RAIL);
    corners(11, 44, 298, 103, 5, ICE);
    char buf[32];
    type(21, 50, "APPLICATIONS", ICE, 1);
    snprintf(buf, sizeof(buf), "%02u / %02u", selected + 1, count);
    right(299, 50, buf, WHITE);
    box(20, 61, 280, 1, RAIL);
    const char *action = "PLAY";
    const char *detail = "DOOM SHAREWARE / BUILT IN";
    for (unsigned row = first; row < count && row < first + 5; ++row)
    {
        bool chosen = selected == row;
        int y = 64 + 16 * (row - first);
        const char *title = "DOOM SHAREWARE", *tag = "BUILT IN";
        int ink = MINT;
        if (row && row <= apps->count)
        {
            const struct wad_entry *e = &apps->entries[row - 1];
            title = app_title(e, buf);
            tag = e->kind == CATALOG_GAME ? "SD CARD" : catalog_status(e);
            if (e->kind != CATALOG_GAME)
            {
                ink = AMBER;
                if (chosen)
                    action = NULL;
            }
        }
        else if (row == count - 2)
        {
            title = "FTP TRANSFER";
            tag = apps->mounted ? "RECEIVE" : "NO CARD";
            ink = ICE;
            if (chosen)
            {
                action = apps->mounted ? "START" : NULL;
                detail = apps->mounted ? "INSTALL IWAD OVER DIRECT ETHERNET"
                                       : "INSERT CARD AND RESCAN";
            }
        }
        else if (row == count - 1)
        {
            title = "RESCAN CARD";
            tag = !apps->mounted  ? "OFFLINE"
                  : apps->partial ? "PARTIAL INDEX"
                  : apps->count   ? "REFRESH"
                                  : "NO WADS";
            ink = ICE;
            if (chosen)
            {
                action = "SCAN";
                detail = "INDEX /MNT/SD/DOOMOS";
            }
        }
        if (chosen)
        {
            box(17, y, 286, 15, BLACK);
            box(17, y, 3, 15, ink);
        }
        rim(25, y + 4, 8, 7, ink);
        if (chosen)
            box(27, y + 6, 4, 3, ink);
        type(40, y + 4, title, chosen ? WHITE : ICE, 1);
        right(296, y + 4, tag, ink);
    }
    box(0, 156, 320, 23, GLASS);
    if (selected && selected <= apps->count)
    {
        const struct wad_entry *e = &apps->entries[selected - 1];
        unsigned n = strlen(e->name);
        display_name(buf, e->name, n > 26 ? 26 : n);
        type(13, 164, buf, WHITE, 1);
        snprintf(buf, sizeof(buf), "%lu KIB", (unsigned long)(e->bytes / 1024));
        right(307, 164, buf, MINT);
    }
    else
        center(160, 164, detail, WHITE, 1);
    key(18, "2");
    key(35, "3");
    type(55, 186, "MOVE", ICE, 1);
    key(121, "1");
    type(142, 186, "HOME", ICE, 1);
    if (action)
    {
        key(222, "0");
        type(243, 186, action, ICE, 1);
    }
    else
        right(302, 186, "UNAVAILABLE", AMBER);
}

void menu_library(enum library_item item, const char *title, const char *space,
                  const char *status, const char *activity, unsigned cells)
{
    chart(destinations[PLAY].crop, 0);
    panel(activity ? activity : "GAME LIBRARY", activity ? AMBER : WHITE);
    if (item == RECEIVE)
    {
        uint32_t ip = CONFIG_NETINIT_IPADDR;
        char address[16];
        snprintf(address, sizeof(address), "%u.%u.%u.%u", ip >> 24,
                 (ip >> 16) & 255, (ip >> 8) & 255, ip & 255);
        field(82, "DIRECT FTP", address);
    }
    else
        field(82, "GAME", title);
    field(97, "SD", space);
    center(160, 114, status, MINT, 1);
    if (activity)
    {
        for (unsigned i = 0; i < LOAD_CELLS; ++i)
            box(51 + 11 * i, 128, 9, 4, i < cells ? MINT : RAIL);
        button(0, 320, title, true);
        key(127, "1");
        type(150, 186, "CANCEL", ICE, 1);
    }
    else
    {
        button(0, 320, "RETURNING HOME", true);
    }
}
#endif

void menu_draw(enum page page)
{
    if (page < DETAILS)
    {
        menu_pan(page, page, 0);
        return;
    }
    enum page station = page == DETAILS    ? INFO
                        : page == TERMINAL ? SHELL
                                           : PLAY;
    chart(destinations[station].crop, 0);
    if (page == RESUME || page == QUIT_GAME)
    {
        panel("SESSION PAUSED", AMBER);
#ifdef TBT_STORAGE
        field(87, "PROGRAM", session_heretic() ? "HERETIC" : "DOOM");
#else
        field(87, "PROGRAM", "DOOM");
#endif
        field(105, "STATE", "SUSPENDED");
        field(123, "1 / BACK", "RESUME");
        button(0, 159, "RESUME", page == RESUME);
        button(160, 160, "QUIT", page == QUIT_GAME);
        controls();
    }
    else if (page == DETAILS)
    {
        panel("SYSTEM INFO", WHITE);
        field(87, "BOARD", "ARTY A7-100T");
        field(105, "RD32IMD", TBT_MHZ " MHZ");
        field(123, "NUTTX", TBT_OS);
        button(0, 320, "LIVE STATS", true);
        key(48, "1");
        type(70, 186, "BACK", ICE, 1);
        key(190, "0");
        type(212, 186, "SELECT", ICE, 1);
    }
    else if (page == TERMINAL)
    {
        panel("COMMS", WHITE);
        field(87, "NUTTX", "UART B");
        field(105, "SERIAL", TBT_BAUD " 8N1");
        type(52, 123, "> DOOM", MINT, 1);
        right(268, 123, "TYPE TO PLAY", ICE);
        key(127, "1");
        type(150, 186, "HOME", ICE, 1);
    }
    else
    {
        panel("CONSOLE STOPPED", WARNING);
        field(87, "FAULT", "STACK");
        center(160, 116, "RESET REQUIRED", WHITE, 1);
    }
}

void menu_splash(unsigned cells)
{
    memcpy(pixels, splash, sizeof(splash));
    center(160, 129, "UNION AEROSPACE CORPORATION", WHITE, 1);
    type(65, 151, "UAC OS", ICE, 1);
    char percent[] = "100%";
    unsigned value = cells * 100 / LOAD_CELLS;
    percent[1] = '0' + value / 10 % 10;
    percent[2] = '0' + value % 10;
    right(255, 151, percent + (value == 100 ? 0 : value >= 10 ? 1 : 2), ICE);
    rim(63, 161, 193, 9, RAIL);
    for (unsigned i = 0; i < LOAD_CELLS; i++)
        for (int j = 0; j < 5; j++)
            box(65 + i * 9 + i / 2, 163 + j, 8, 1,
                i < cells ? lit[j] : dark[j]);
}

void menu_bad_data(void)
{
    memcpy(pixels, splash, sizeof(splash));
    center(160, 139, "GAME DATA ERROR", WARNING, 2);
    center(160, 164, "SW3 ON / RESET", WHITE, 1);
}

void menu_launch(unsigned step)
{
    static const int lift[LAUNCH_FRAMES] = {0, 7, 23, 48, 79, 109, 133, 144};
    int rise = lift[step];
    box(0, 0, 320, 26, BLACK);
    center(160, 7, "HANGAR", WHITE, 2);
    for (int side = 0; side < 2; side++)
        for (int i = 0; i < 6; i++)
            for (int j = 0; j < 5; j++)
                beam(13 + side * 225 + i * 10 + j, 18, 12,
                     i == 5 ? RAIL : AMBER);
    box(0, 24, 320, 1, RAIL);
    // Machinery in the foreground is fixed. The door slides behind the
    // lintel as the distant SKY1 panorama drifts into view.
    for (int y = 0; y < 144; y++)
    {
        uint8_t *row = at(0, 26 + y);
        memcpy(row, gate + y * 320, 64);
        memcpy(row + 256, gate + y * 320 + 256, 64);
        if (y + rise < 144)
            memcpy(row + 64, gate + (y + rise) * 320 + 64, 192);
        else
            memcpy(row + 64, sky + y * 256 + 40 - rise / 9, 192);
    }
    if (rise && rise < 144)
    {
        box(64, 168 - rise, 192, 1, ICE);
        box(64, 169 - rise, 192, 3, BLACK);
    }
    box(0, 170, 320, 30, BLACK);
    box(0, 171, 320, 1, RAIL);
    center(160, 181, "ACCESS GRANTED", MINT, 2);
}
