// DOOM OS. The panel stretches 320 x 200 indexed pixels to a 4:3 picture.
#include "foundry.inc"
#include "lettering.h"
#include "menu.h"
#include <stdbool.h>
#include <string.h>

// The last bank belongs to the type, ironwork and indicator lamps.
enum
{
    BLACK = 223,
    PIT,
    SHADE,
    IRON,
    STEEL,
    SLATE,
    NICKEL,
    SILVER,
    WHITE,
    OXBLOOD,
    RUST,
    BRICK,
    RED,
    VERMILION,
    FLAME,
    APRICOT,
    BRONZE,
    COPPER,
    AMBER,
    GOLD,
    LEMON,
    IVORY,
    BROWN,
    TAN,
    BONE,
    LIGHT,
    DARK_GREEN,
    GREEN,
    MINT,
    LAVA,
    COAL,
    WINE,
    CLEAR
};
static const uint32_t inks[] = {
    0x030306, 0x090810, 0x10101b, 0x1b1c2c, 0x292b40, 0x3c405a, 0x5c6178,
    0x898995, 0xcfc6b5, 0x380b0b, 0x681110, 0x9e1a0a, 0xc9260f, 0xef4117,
    0xff7024, 0xffaa68, 0x733914, 0xb1610e, 0xf09614, 0xffc934, 0xffe684,
    0xfff3c8, 0x54301d, 0x956038, 0xd8a46d, 0xffdfac, 0x1f5710, 0x6cd623,
    0xc6ff6b, 0xff8400, 0x27111b, 0x671623, 0};
_Static_assert(sizeof(inks) / sizeof(inks[0]) + BLACK == 256 && CLEAR == 255,
               "palette overflow");

uint16_t menu_color(unsigned index)
{
    const uint8_t *rgb = colors + (index < BLACK ? index * 3 : 0);
    uint32_t c = index < BLACK ? ((uint32_t)rgb[0] << 16 | rgb[1] << 8 | rgb[2])
                               : inks[index - BLACK];
    return ((c >> 8) & 0xf800) | ((c >> 5) & 0x7e0) | ((c >> 3) & 31);
}

static uint8_t *pixels;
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

static void rect(int x, int y, int w, int h, unsigned color)
{
    for (int r = 0; r < h; ++r)
        memset(at(x, y + r), color, w);
}

// Only the scenery moves. Clip before forming pointers into either row.
static void sprite(int x, int y, int w, int h, const uint8_t *src, int left)
{
    int first = x < left ? left - x : 0;
    int end = x + w > FRAME_WIDTH ? FRAME_WIDTH - x : w;
    if (end <= first)
        return;
    for (int r = 0; r < h; ++r, src += w)
    {
        uint8_t *dst = at(x + first, y + r);
        for (int i = first; i < end; ++i)
            if (src[i] != CLEAR)
                dst[i - first] = src[i];
    }
}

static void text(int x, int y, const char *s, unsigned color)
{
    for (; *s; ++s, x += 8)
    {
        unsigned c = (unsigned char)*s;
        if (c >= sizeof(small) / sizeof(small[0]))
            continue;
        for (int r = 0; r < 7; ++r)
            for (int i = 0; i < 5; ++i)
                if (small[c][r] & (16 >> i))
                {
                    uint8_t *p = at(x + i, y + r);
                    p[0] = p[1] = color;
                }
    }
}

static void heading(int x, int y, const char *s, bool selected)
{
    static const uint8_t ramp[][10] = {
        {FLAME, VERMILION, VERMILION, RED, RED, BRICK, RED, RED, BRICK, RUST},
        {IVORY, LEMON, GOLD, GOLD, AMBER, COPPER, AMBER, GOLD, LEMON, GOLD}};
    for (; *s; ++s, x += 20)
    {
        const uint16_t *rows = capitals[(unsigned char)*s];
        for (int r = 0; r < 10; ++r)
        {
            for (int i = 0; i < 9; ++i)
            {
                int bit = 256 >> i;
                if (!(rows[r] & bit))
                    continue;
                uint8_t *p = at(x + i * 2, y + r * 2);
                unsigned face = ramp[selected][r];
                unsigned edge = selected ? BRONZE : OXBLOOD;
                p[0] = p[1] = !r || !(rows[r - 1] & bit)
                                  ? (selected ? IVORY : APRICOT)
                                  : face;
                p[320] =
                    rows[r] & (bit << 1) ? face : (selected ? LEMON : FLAME);
                p[321] = rows[r] & (bit >> 1) ? face : edge;
                if (r == 9 || !(rows[r + 1] & bit))
                {
                    p[320] = p[321] = edge;
                    p[640] = p[641] = p[961] = p[962] = BLACK;
                }
            }
        }
    }
}

static void skull(int y)
{
    // A little profile with a broken jaw and one lit socket.
    static const char mask[][23] = {
        "     1122222221       ", "   12334444444321     ",
        "  2344444443344431    ", " 234443334443334431   ",
        " 3443322333333333321  ", "14433233233322223331  ",
        "13432233332000002331  ", "13321223320555000221  ",
        "1232223232056500021   ", " 1222332332000003201  ",
        "  112222334322233101  ", "    1121233333332341  ",
        "      10222121212121  ", "       101010101010   ",
        "        12323232321   ", "         112222211    "};
    static const uint8_t color[] = {BLACK, BROWN, TAN, BONE, LIGHT, RED, LEMON};
    for (int j = 0; j < 16; ++j)
        for (int i = 0; i < 22; ++i)
            if (mask[j][i] != ' ')
                *at(6 + i, y + j) = color[mask[j][i] - '0'];
}

static void bolt(int x, int y)
{
    rect(x - 1, y - 2, 4, 7, BLACK);
    rect(x - 2, y - 1, 6, 5, BLACK);
    rect(x - 1, y - 2, 4, 1, NICKEL);
    rect(x - 2, y - 1, 5, 3, SLATE);
    rect(x - 1, y + 2, 4, 1, STEEL);
    rect(x - 1, y - 1, 3, 1, SILVER);
    rect(x, y, 2, 2, PIT);
}

static void panel(int width)
{
    static const uint8_t rim[] = {BLACK, SLATE, STEEL,  IRON, STEEL,
                                  STEEL, SLATE, NICKEL, PIT,  BLACK};
    for (int y = 0; y < 180; ++y)
    {
        int x = width + (y < 48 ? 0 : (y - 48) / 9);
        uint8_t *row = at(0, y);
        memset(row, y < 6 ? STEEL : y == 6 ? SLATE : y == 7 ? BLACK : PIT, x);
        if (y >= 8)
        {
            memset(row, IRON, 4);
            row[4] = BLACK;
            row[5] = SHADE;
            // Distressed paint on the stepped edge, away from the type.
            for (int j = 0; j < 13; ++j)
                if (((j * 53 + y * 1597) ^ (y >> 1)) % 23 < j)
                    row[x - 13 + j] = SHADE;
        }
        memcpy(row + x, rim, sizeof(rim));
        if ((y & 7) == 6)
            row[x + 4] = PIT;
    }
    for (int x = 15; x < width - 6; x += 6)
    {
        rect(x, 2, 3, 3, IRON);
        rect(x + 1, 2, 2, 2, SHADE);
    }
    bolt(8, 3);
    bolt(width + 4, 4);
    bolt(width + 5, 60);
    bolt(width + 11, 114);
    bolt(width + 17, 169);
    sprite(3, 9, 136, 58, &badge[0][0], 0);
}

static void key(int x, const char *number)
{
    rect(x - 2, 183, 20, 15, BLACK);
    rect(x, 182, 16, 17, BLACK);
    rect(x, 183, 16, 14, NICKEL);
    rect(x - 1, 185, 18, 10, SLATE);
    rect(x + 1, 184, 14, 11, STEEL);
    rect(x + 2, 184, 12, 1, SILVER);
    rect(x + 1, 195, 14, 1, IRON);
    text(x + 5, 186, number, IVORY);
}

static void footer(enum page page)
{
    rect(0, 180, 320, 20, IRON);
    rect(0, 180, 320, 1, SILVER);
    rect(0, 181, 320, 1, SLATE);
    rect(0, 198, 320, 2, SHADE);
    for (int x = 5; x < 320; x += 292)
        for (int y = 184; y < 197; y += 5)
        {
            rect(x - 1, y - 1, 20, 5, BLACK);
            rect(x, y, 18, 1, RED);
            rect(x, y + 1, 18, 1, RUST);
            rect(x, y + 3, 18, 1, SLATE);
        }
    if (page == RESET_NEEDED)
        text(73, 186, "PRESS RESET TO RESTART", IVORY);
    else if (page == DETAILS || page == TERMINAL)
    {
        key(44, "1");
        text(69, 186, page == DETAILS ? "BACK" : "HOME", IVORY);
        if (page == DETAILS)
        {
            key(151, "0");
            text(177, 186, "LIVE STATS", IVORY);
        }
        else
            text(141, 186, "TONY BUILDS THINGS", SILVER);
    }
    else
    {
        key(39, "2");
        key(60, "3");
        text(84, 186, "MOVE", IVORY);
        if (page == RESUME || page == QUIT_GAME)
        {
            key(133, "1");
            text(156, 186, "BACK", IVORY);
        }
        key(208, "0");
        text(232, 186, "SELECT", IVORY);
    }
}

// Offsets follow the same camera along the ridge at three depths.
static void landscape(int left, int far, int middle)
{
    int rise = left ? 15 : 20;
    for (int y = 0; y < 140 - rise; ++y)
        memcpy(at(left, y), sky[y + rise] + far + left, 320 - left);
    rect(left, 140 - rise, 320 - left, 40 + rise, PIT);
    sprite(-middle, 41, 512, 112, &towers[0][0], left);
    // Lava pools taper between the spurs of the near bank. Keep the
    // broken highlights horizontal and anchored to the middle layer.
    for (int x = left; x < 320; ++x)
    {
        unsigned i = x + middle;
        int crest = 147 + ((i / 5 * 13 ^ i / 17 * 31) & 3);
        int bank =
            crest + 3 + ((i / 13 * 71 ^ i / 6 * 53) & 7) + ((i / 27 * 5) & 7);
        for (int y = crest; y < bank; ++y)
        {
            unsigned n = (i / 4 * 53 ^ (i / 11 + y) * 17 ^ y * 11) & 15;
            int d = bank - y;
            *at(x, y) = d < 2    ? RUST
                        : d < 4  ? BRICK
                        : n < 4  ? GOLD
                        : n < 8  ? LAVA
                        : n < 13 ? FLAME
                                 : RED;
        }
        if ((i * 1337u & 15) < 7)
            rect(x, bank, 1, (i * 37u & 7) + 1, COAL);
    }
}

// One foreshortened iron link. Mirror the lit edge across the causeway.
static void link_at(int x, int y, int side, int left)
{
    static const char shape[][10] = {"   0000  ", "  022130 ", " 02100130",
                                     "021000010", "010000110", "01000110 ",
                                     "0110110  ", " 01110   ", "  000    "};
    static const uint8_t iron[] = {BLACK, STEEL, NICKEL, FLAME};
    for (int j = 0; j < 9; ++j)
        for (int i = 0; i < 9; ++i)
        {
            int col = x + i * side, row = y + j;
            if (col >= left && col < 320 && row >= 0 && row < 180 &&
                shape[j][i] != ' ')
                *at(col, row) = iron[shape[j][i] - '0'];
        }
}

static void station(enum page choice, int x)
{
    const uint8_t *src = choice == PLAY   ? &gate[0][0]
                         : choice == INFO ? &chip[0][0]
                                          : &terminal[0][0];
    sprite(x - 84, 37, 168, 136, src, 128);
    if (choice != PLAY)
        return;
    for (int side = -1; side <= 1; side += 2)
        for (int i = 0; i < 10; ++i)
            link_at(x + side * (37 + 6 * i), 173 - 5 * i - i * i / 4, side,
                    128);
    // Slabs and steel kerbs widen towards the near edge of the causeway.
    for (int j = 0; j < 21; ++j)
    {
        int half = 14 + 2 * j, y = 159 + j;
        for (int dx = -half; dx <= half; ++dx)
        {
            if (x + dx < 128 || x + dx >= 320)
                continue;
            int d = half - (dx < 0 ? -dx : dx);
            int line = j == 0 || j == 3 || j == 7 || j == 13 || j == 20;
            int fleck = (dx * 53 + j * 17) & 15;
            unsigned c = line ? BLACK : fleck < 3 ? SLATE : STEEL;
            if (d < 2)
                c = d ? RUST : FLAME;
            else if (d < 8)
                c = d == 7 ? NICKEL : IRON;
            else if (d < 10)
                c = BLACK;
            else if (!line && (j == 1 || j == 4 || j == 8 || j == 14))
                c = SLATE;
            *at(x + dx, y) = c;
        }
    }
}

static void choices(enum page selected)
{
    static const char *const label[] = {"PLAY", "INFO", "SHELL"};
    panel(136);
    for (int i = 0; i < CHOICE_COUNT; i++)
    {
        int y = 74 + i * 33;
        if ((int)selected == i)
            skull(y + 2);
        heading(32, y, label[i], (int)selected == i);
    }
    footer(selected);
}

void menu_pan(enum page from, enum page to, unsigned step)
{
    static const int travel[PAN_STEPS + 1] = {0, 20, 68, 124, 172, 192};
    int distance = travel[step];
    int direction = (from + 1) % CHOICE_COUNT == to ? 1 : -1;
    int offset = from * (192 - distance) + to * distance;
    landscape(128, offset / 10, offset / 2);
    station(from, 232 - direction * distance);
    station(to, 232 + direction * (192 - distance));
    choices(to);
}

void menu_draw(enum page page)
{
    enum page item = page == DETAILS    ? INFO
                     : page == TERMINAL ? SHELL
                     : page < DETAILS   ? page
                                        : PLAY;
    landscape(128, item * 192 / 10, item * 96);
    station(item, 232);
    if (page < DETAILS)
    {
        choices(page);
        return;
    }
    panel(144);
    if (page == RESUME || page == QUIT_GAME)
    {
        text(43, 73, "- PAUSED -", IVORY);
        skull(page == RESUME ? 96 : 130);
        heading(30, 94, "RESUME", page == RESUME);
        heading(30, 128, "QUIT", page == QUIT_GAME);
        text(33, 160, page == RESUME ? "BACK TO GAME" : "QUIT TO HOME", SILVER);
    }
    else if (page == DETAILS)
    {
        heading(17, 72, "INFO", true);
        text(17, 104, "ARTY A7-100T", IVORY);
        text(17, 119, "RD32IMD " TBT_MHZ " MHZ", IVORY);
        text(17, 134, "NUTTX " TBT_OS, IVORY);
        text(17, 149, "320 X 200", SILVER);
        text(17, 162, "INDEXED", SILVER);
    }
    else if (page == TERMINAL)
    {
        heading(17, 72, "SHELL", true);
        text(17, 105, "NUTTX / UART B", IVORY);
        text(17, 120, TBT_BAUD " 8N1", IVORY);
        text(17, 145, "> DOOM", MINT);
        text(17, 160, "TYPE TO PLAY", SILVER);
    }
    else
    {
        text(17, 97, "CONSOLE STOPPED", IVORY);
        text(17, 116, "STACK FAULT", VERMILION);
    }
    footer(page);
}

void menu_splash(unsigned cells)
{
    landscape(0, 48, 52);
    rect(0, 180, 320, 20, PIT);
    for (int side = -1; side <= 1; side += 2)
    {
        int edge = side < 0 ? 319 : 0;
        for (int j = 0; j < 10; ++j)
            link_at(edge + side * (18 - j + j * j / 3), j * 6 - 4, side, 0);
        for (int y = 98; y < 200; ++y)
        {
            int w = 5 + (y - 98) / 2;
            int x = edge + side * (w - 1);
            rect(side < 0 ? x : 0, y, w, 1, IRON);
            *at(x, y) = BLACK;
            *at(x - side, y) = SLATE;
            *at(x - 2 * side, y) = NICKEL;
            *at(x - 3 * side, y) = STEEL;
            *at(x - 4 * side, y) = SLATE;
            if (w > 13)
                *at(x - 12 * side, y) = PIT;
        }
        for (int j = 0; j < 3; ++j)
            bolt(edge + side * (12 + 15 * j), 129 + j * 30);
    }
    sprite(34, 40, 252, 108, &title[0][0], 0);
    text(133, 172, "LOADING", IVORY);
    rect(78, 183, 164, 10, BLACK);
    rect(79, 184, 162, 8, SLATE);
    rect(80, 185, 160, 6, BLACK);
    for (unsigned i = 0; i < LOAD_CELLS; ++i)
    {
        int x = 80 + i * 8;
        rect(x, 185, 7, 6, i < cells ? BRICK : STEEL);
        rect(x, 185, 7, 1, i < cells ? GOLD : NICKEL);
        rect(x, 186, 7, 3, i < cells ? FLAME : SLATE);
    }
}

void menu_launch(unsigned step)
{
    (void)step;
    memcpy(pixels, hangar, sizeof(hangar));
}

// A failed data check must not leave a nearly full bar on an offline TFT.
void menu_bad_data(void)
{
    menu_splash(0);
    rect(60, 168, 200, 32, PIT);
    text(101, 172, "GAME DATA ERROR", FLAME);
    text(105, 185, "SW3 ON / RESET", IVORY);
}
